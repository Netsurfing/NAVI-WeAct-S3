#define DT_DRV_COMPAT qiaoyouling_u13t

#include <errno.h>
#include <string.h>
#include <zephyr/devicetree.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/atomic.h>
#include <zephyr/sys/byteorder.h>
#include <zephyr/sys/util.h>

#include <u13t.h>
#include "u13t_protocol.h"

enum {
	READ_CARD = 0x10,
	READ_BLOCK = 0x11,
	WRITE_BLOCK = 0x12,
	LOAD_KEYS = 0x2B,
	CARD_PARAMETERS = 7,
	MAX_TX_PARAMETERS = 2 * U13T_KEY_SIZE + 6,
};

struct u13t_config {
	const struct device *uart;
	uint32_t timeout_ms;
	uint8_t address;
};

struct u13t_data {
	struct k_mutex lock;
	struct u13t_decoder decoder;
	struct k_msgq replies;
	struct k_msgq events;
	struct u13t_frame reply_storage;
	struct u13t_card_event event_storage[8];
	atomic_t expected_reply;
	int64_t recover_at;
};

static void decode_card(const struct u13t_frame *frame, struct u13t_card *card)
{
	card->type = sys_get_le16(&frame->parameters[1]);
	card->uid = sys_get_le32(&frame->parameters[3]);
}

static void receive_frame(struct u13t_data *data, const struct u13t_frame *frame)
{
	if (frame->command == atomic_get(&data->expected_reply)) {
		(void)k_msgq_put(&data->replies, frame, K_NO_WAIT);
		return;
	}

	if (frame->command == (READ_CARD | 0x80U) &&
	    frame->parameter_count == CARD_PARAMETERS && frame->parameters[0] == 0) {
		struct u13t_card_event event = {.received_ms = k_uptime_get_32()};

		decode_card(frame, &event.card);
		(void)k_msgq_put(&data->events, &event, K_NO_WAIT);
	}
}

static void uart_rx(const struct device *uart, void *user_data)
{
	const struct device *dev = user_data;
	const struct u13t_config *config = dev->config;
	struct u13t_data *data = dev->data;
	struct u13t_frame frame = {0};
	uint8_t bytes[16];
	int count;

	uart_irq_update(uart);
	if (!uart_irq_rx_ready(uart)) {
		return;
	}

	do {
		count = uart_fifo_read(uart, bytes, sizeof(bytes));
		for (int i = 0; i < count; i++) {
			if (u13t_decoder_push(&data->decoder, bytes[i], &frame) &&
			    frame.address == config->address) {
				receive_frame(data, &frame);
			}
		}
	} while (count == (int)sizeof(bytes));
}

static int u13t_init(const struct device *dev)
{
	const struct u13t_config *config = dev->config;
	struct u13t_data *data = dev->data;

	if (!device_is_ready(config->uart)) {
		return -ENODEV;
	}

	k_mutex_init(&data->lock);
	u13t_decoder_reset(&data->decoder);
	k_msgq_init(&data->replies, (char *)&data->reply_storage, sizeof(data->reply_storage), 1);
	k_msgq_init(&data->events, (char *)data->event_storage, sizeof(data->event_storage[0]),
		    ARRAY_SIZE(data->event_storage));

	int err = uart_irq_callback_user_data_set(config->uart, uart_rx, (void *)dev);
	if (err == 0) {
		uart_irq_rx_enable(config->uart);
	}
	return err;
}

static int exchange(const struct device *dev, uint8_t command, const uint8_t *parameters,
		    size_t parameter_count, struct u13t_frame *reply)
{
	const struct u13t_config *config = dev->config;
	struct u13t_data *data = dev->data;
	uint8_t packet[5 + 2 * MAX_TX_PARAMETERS];
	size_t size = u13t_encode(config->address, command, parameters, parameter_count,
				   packet, sizeof(packet));
	if (size == 0) {
		return -EINVAL;
	}

	/* A read reply carries no block index. Let a delayed reply expire after a timeout. */
	int64_t wait_ms = data->recover_at - k_uptime_get();
	if (wait_ms > 0) {
		k_sleep(K_MSEC(wait_ms));
	}
	k_msgq_purge(&data->replies);
	atomic_set(&data->expected_reply, command | 0x80U);

	for (size_t i = 0; i < size; i++) {
		uart_poll_out(config->uart, packet[i]);
	}

	int err = k_msgq_get(&data->replies, reply, K_MSEC(config->timeout_ms));

	atomic_clear(&data->expected_reply);
	if (err != 0) {
		data->recover_at = k_uptime_get() + config->timeout_ms;
		return -ETIMEDOUT;
	}
	return 0;
}

static int request(const struct device *dev, uint8_t command, const uint8_t *parameters,
		   size_t parameter_count, uint8_t success_count, struct u13t_frame *reply)
{
	int err = exchange(dev, command, parameters, parameter_count, reply);

	if (err != 0) {
		return err;
	}
	if (reply->parameter_count == 0) {
		return -EPROTO;
	}

	switch (reply->parameters[0]) {
	case 0x00:
		return reply->parameter_count == success_count ? 0 : -EPROTO;
	case 0xFF:
		return -ENODATA;
	case 0xFB:
		return -EBADMSG;
	default:
		return -EIO;
	}
}

static int read_card_locked(const struct device *dev, struct u13t_card *card)
{
	struct u13t_frame reply;
	int err = request(dev, READ_CARD, NULL, 0, CARD_PARAMETERS, &reply);

	if (err == 0) {
		decode_card(&reply, card);
	}
	return err;
}

static int read_block_locked(const struct device *dev, uint8_t block,
			     uint8_t data[U13T_BLOCK_SIZE], struct u13t_card *card)
{
	struct u13t_frame reply;
	int err = request(dev, READ_BLOCK, &block, 1, CARD_PARAMETERS + U13T_BLOCK_SIZE, &reply);

	if (err == 0) {
		memcpy(data, &reply.parameters[CARD_PARAMETERS], U13T_BLOCK_SIZE);
		if (card != NULL) {
			decode_card(&reply, card);
		}
	}
	return err;
}

static int identify_s50(const struct device *dev, uint32_t expected_uid, struct u13t_card *card)
{
	int err = read_card_locked(dev, card);

	if (err != 0) {
		return err;
	}
	if (card->uid != expected_uid) {
		return -EAGAIN;
	}
	return card->type == U13T_CARD_S50 ? 0 : -ENOTSUP;
}

int u13t_read_card(const struct device *dev, struct u13t_card *card)
{
	if (card == NULL) {
		return -EINVAL;
	}
	if (!device_is_ready(dev)) {
		return -ENODEV;
	}

	struct u13t_data *state = dev->data;

	k_mutex_lock(&state->lock, K_FOREVER);
	int err = read_card_locked(dev, card);

	k_mutex_unlock(&state->lock);
	return err;
}

int u13t_read_block(const struct device *dev, uint8_t block,
		    uint8_t data[U13T_BLOCK_SIZE], struct u13t_card *card)
{
	if (data == NULL || block >= U13T_S50_BLOCKS) {
		return -EINVAL;
	}
	if (!device_is_ready(dev)) {
		return -ENODEV;
	}

	struct u13t_data *state = dev->data;

	k_mutex_lock(&state->lock, K_FOREVER);
	int err = read_block_locked(dev, block, data, card);

	k_mutex_unlock(&state->lock);
	return err;
}

int u13t_read_block_verified(const struct device *dev, uint32_t expected_uid, uint8_t block,
			     uint8_t data[U13T_BLOCK_SIZE])
{
	if (data == NULL || block >= U13T_S50_BLOCKS) {
		return -EINVAL;
	}
	if (!device_is_ready(dev)) {
		return -ENODEV;
	}

	struct u13t_data *state = dev->data;
	uint8_t verification[U13T_BLOCK_SIZE];
	uint8_t *samples[] = {data, verification};
	int err = 0;

	k_mutex_lock(&state->lock, K_FOREVER);
	for (size_t i = 0; i < ARRAY_SIZE(samples); i++) {
		struct u13t_card card;

		err = read_block_locked(dev, block, samples[i], &card);
		if (err != 0) {
			break;
		}
		if (card.uid != expected_uid || card.type != U13T_CARD_S50) {
			err = -EAGAIN;
			break;
		}
	}
	if (err == 0 && memcmp(data, verification, U13T_BLOCK_SIZE) != 0) {
		err = -EAGAIN;
	}
	k_mutex_unlock(&state->lock);
	return err;
}

int u13t_read_blocks(const struct device *dev, uint32_t expected_uid, uint8_t first_block,
		      struct u13t_block_result *blocks, size_t count, struct u13t_card *card)
{
	if (blocks == NULL || first_block >= U13T_S50_BLOCKS ||
	    count == 0 || count > U13T_S50_BLOCKS - (size_t)first_block) {
		return -EINVAL;
	}

	for (size_t i = 0; i < count; i++) {
		blocks[i] = (struct u13t_block_result){.status = -ECANCELED};
	}
	if (!device_is_ready(dev)) {
		return -ENODEV;
	}

	struct u13t_data *state = dev->data;
	struct u13t_card detected = {0};

	k_mutex_lock(&state->lock, K_FOREVER);
	int err = identify_s50(dev, expected_uid, &detected);

	if (card != NULL) {
		*card = detected;
	}
	if (err != 0) {
		goto done;
	}

	for (size_t i = 0; i < count; i++) {
		struct u13t_block_result *row = &blocks[i];
		struct u13t_card block_card;
		uint8_t bytes[U13T_BLOCK_SIZE];
		uint8_t block = (uint8_t)(first_block + i);
		int status = read_block_locked(dev, block, bytes, &block_card);

		if (status == 0 &&
		    (block_card.uid != expected_uid || block_card.type != U13T_CARD_S50)) {
			status = -EAGAIN;
		}
		row->status = status;
		if (status == 0) {
			memcpy(row->data, bytes, sizeof(bytes));
		} else if (status != -EIO && status != -EBADMSG) {
			err = status;
			break;
		}
	}

done:
	k_mutex_unlock(&state->lock);
	return err;
}

int u13t_read_all(const struct device *dev, uint32_t expected_uid,
		   struct u13t_scan_result *result)
{
	if (result == NULL) {
		return -EINVAL;
	}

	*result = (struct u13t_scan_result){0};
	int err = u13t_read_blocks(dev, expected_uid, 0, result->blocks,
				   U13T_S50_BLOCKS, &result->card);

	for (size_t i = 0; i < U13T_S50_BLOCKS; i++) {
		if (result->blocks[i].status == 0) {
			result->successful_blocks++;
		}
	}
	return err;
}

int u13t_write_block(const struct device *dev, uint32_t expected_uid, uint8_t block,
		     const uint8_t data[U13T_BLOCK_SIZE])
{
	if (data == NULL || block == 0 || block >= U13T_S50_BLOCKS || block % 4U == 3U) {
		return -EINVAL;
	}
	if (!device_is_ready(dev)) {
		return -ENODEV;
	}

	struct u13t_data *state = dev->data;
	uint8_t parameters[1 + U13T_BLOCK_SIZE] = {block};
	uint8_t readback[U13T_BLOCK_SIZE];
	struct u13t_card card;
	struct u13t_frame reply;

	memcpy(&parameters[1], data, U13T_BLOCK_SIZE);
	k_mutex_lock(&state->lock, K_FOREVER);
	int err = identify_s50(dev, expected_uid, &card);

	if (err != 0) {
		goto done;
	}
	err = request(dev, WRITE_BLOCK, parameters, sizeof(parameters), CARD_PARAMETERS, &reply);
	if (err != 0) {
		goto done;
	}
	decode_card(&reply, &card);
	if (card.uid != expected_uid || card.type != U13T_CARD_S50) {
		err = -EAGAIN;
		goto done;
	}

	err = read_block_locked(dev, block, readback, &card);
	if (err == 0 && (card.uid != expected_uid || card.type != U13T_CARD_S50)) {
		err = -EAGAIN;
	}
	if (err == 0 && memcmp(&parameters[1], readback, sizeof(readback)) != 0) {
		err = -EILSEQ;
	}

done:
	k_mutex_unlock(&state->lock);
	return err;
}

int u13t_load_keys(const struct device *dev, const uint8_t key_a[U13T_KEY_SIZE],
		   const uint8_t key_b[U13T_KEY_SIZE])
{
	if (key_a == NULL || key_b == NULL) {
		return -EINVAL;
	}
	if (!device_is_ready(dev)) {
		return -ENODEV;
	}

	struct u13t_data *state = dev->data;
	struct u13t_frame reply;
	static const uint8_t confirmation[] = {0x00, 0x03, 0x08, 0x05, 0x02, 0x07};
	uint8_t parameters[MAX_TX_PARAMETERS];

	memcpy(parameters, key_a, U13T_KEY_SIZE);
	memcpy(&parameters[U13T_KEY_SIZE], key_b, U13T_KEY_SIZE);
	memcpy(&parameters[2 * U13T_KEY_SIZE], confirmation, sizeof(confirmation));
	k_mutex_lock(&state->lock, K_FOREVER);
	int err = request(dev, LOAD_KEYS, parameters, sizeof(parameters), 1, &reply);

	k_mutex_unlock(&state->lock);
	return err;
}

int u13t_wait_card_event(const struct device *dev, struct u13t_card_event *event)
{
	if (event == NULL) {
		return -EINVAL;
	}
	if (!device_is_ready(dev)) {
		return -ENODEV;
	}

	struct u13t_data *data = dev->data;

	return k_msgq_get(&data->events, event, K_FOREVER);
}

#define U13T_DEFINE(inst)									\
	BUILD_ASSERT(DT_INST_PROP(inst, module_address) <= UINT8_MAX, "U13T address is one byte");	\
	BUILD_ASSERT(DT_INST_PROP(inst, response_timeout_ms) > 0, "U13T timeout must be positive");	\
	static const struct u13t_config u13t_config_##inst = {					\
		.uart = DEVICE_DT_GET(DT_INST_BUS(inst)),							\
		.timeout_ms = DT_INST_PROP(inst, response_timeout_ms),					\
		.address = DT_INST_PROP(inst, module_address),						\
	};											\
	static struct u13t_data u13t_data_##inst;							\
	DEVICE_DT_INST_DEFINE(inst, u13t_init, NULL, &u13t_data_##inst, &u13t_config_##inst,		\
			      POST_KERNEL, CONFIG_U13T_INIT_PRIORITY, NULL);

DT_INST_FOREACH_STATUS_OKAY(U13T_DEFINE)
