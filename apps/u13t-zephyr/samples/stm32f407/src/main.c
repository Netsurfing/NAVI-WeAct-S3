#include <errno.h>
#include <inttypes.h>
#include <stdlib.h>
#include <string.h>
#include <zephyr/devicetree.h>
#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>
#include <zephyr/shell/shell.h>
#include <zephyr/sys/util.h>

#include <u13t.h>
#include <u13t_text.h>

#ifdef NAVI_PLACE_AUDIO
#include "places.h"
#include "place_led.h"
#define NAVI_NFC_TEXT_BLOCK 4U
#define NFC_REPEAT_WINDOW_MS 500U
#define NFC_TEXT_HELP "Read and verify GBK text from physical block 4."
#define NFC_LOG_PREFIX "Block 4: "
#else
#define NFC_TEXT_HELP "Read and verify GBK text from blocks 0-8."
#define NFC_LOG_PREFIX ""
#endif

LOG_MODULE_REGISTER(u13t_sample, LOG_LEVEL_INF);

static const struct device *const reader = DEVICE_DT_GET(DT_ALIAS(u13t));
static struct u13t_scan_result shell_scan;

static void print_scan(const struct shell *shell, uint32_t uid, int err,
		       const struct u13t_scan_result *result)
{
	shell_print(shell, "UID %08" PRIX32 ": %u/%u blocks, result %d",
		    uid, result->successful_blocks, U13T_S50_BLOCKS, err);

	for (unsigned int i = 0; i < U13T_S50_BLOCKS; i++) {
		const struct u13t_block_result *block = &result->blocks[i];

		if (block->status == 0) {
			char text[2 * U13T_BLOCK_SIZE + 1];

			bin2hex(block->data, sizeof(block->data), text, sizeof(text));
			shell_print(shell, "%02u %s", i, text);
		} else if (block->status != -ECANCELED) {
			shell_warn(shell, "%02u error %d", i, block->status);
		}
	}
}

static int parse_number(const char *text, int base, uint32_t maximum, uint32_t *value)
{
	char *end;

	if (text[0] == '-') {
		return -EINVAL;
	}
	errno = 0;
	unsigned long number = strtoul(text, &end, base);

	if (errno != 0 || end == text || *end != '\0' || number > maximum) {
		return -EINVAL;
	}
	*value = (uint32_t)number;
	return 0;
}

static int cmd_uid(const struct shell *shell, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	struct u13t_card card;
	int err = u13t_read_card(reader, &card);

	if (err == 0) {
		shell_print(shell, "UID %08" PRIX32 ", type %04x", card.uid, card.type);
	} else {
		shell_error(shell, "UID read failed (%d)", err);
	}
	return err;
}

static int cmd_read(const struct shell *shell, size_t argc, char **argv)
{
	ARG_UNUSED(argc);

	uint32_t block;
	uint8_t data[U13T_BLOCK_SIZE];
	struct u13t_card card;

	if (parse_number(argv[1], 10, U13T_S50_BLOCKS - 1, &block) != 0) {
		shell_error(shell, "Block must be 0 through 63");
		return -EINVAL;
	}

	int err = u13t_read_block(reader, (uint8_t)block, data, &card);

	if (err != 0) {
		shell_error(shell, "Block read failed (%d)", err);
		return err;
	}

	char text[2 * U13T_BLOCK_SIZE + 1];

	bin2hex(data, sizeof(data), text, sizeof(text));
	shell_print(shell, "UID %08" PRIX32 ", block %" PRIu32 ": %s", card.uid, block, text);
	return 0;
}

static int cmd_dump(const struct shell *shell, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	struct u13t_card card;
	int err = u13t_read_card(reader, &card);

	if (err != 0) {
		shell_error(shell, "UID read failed (%d)", err);
		return err;
	}
	err = u13t_read_all(reader, card.uid, &shell_scan);
	print_scan(shell, card.uid, err, &shell_scan);
	return err;
}

static int print_card_text(const struct shell *shell, uint32_t uid)
{
#ifdef NAVI_PLACE_AUDIO
	uint8_t data[U13T_BLOCK_SIZE];
	char text[U13T_BLOCK_UTF8_CAPACITY];
	int64_t started = k_uptime_get();
	int err = u13t_read_block_verified(reader, uid, NAVI_NFC_TEXT_BLOCK, data);

	if (err == 0) {
		err = u13t_text_decode_block(data, text);
	}
	uint32_t elapsed = (uint32_t)(k_uptime_get() - started);
#else
	struct u13t_block_result first[U13T_TEXT_SCAN_BLOCKS];
	struct u13t_block_result second[U13T_TEXT_SCAN_BLOCKS];
	char text[U13T_TEXT_UTF8_CAPACITY];
	int err = u13t_read_blocks(reader, uid, 0, first, ARRAY_SIZE(first), NULL);

	if (err == 0) {
		err = u13t_read_blocks(reader, uid, 0, second, ARRAY_SIZE(second), NULL);
	}
	if (err == 0) {
		err = u13t_text_decode(first, second, text);
	}
#endif

	if (err < 0) {
		if (shell != NULL) {
			shell_error(shell, NFC_LOG_PREFIX "UID %08" PRIX32 ": GBK read or validation failed (%d)",
				    uid, err);
		} else {
			LOG_WRN(NFC_LOG_PREFIX "UID %08" PRIX32 ": GBK read or validation failed (%d)", uid, err);
		}
		return err;
	}

	char *value = err == 0 ? "(empty)" : text;
#ifdef NAVI_PLACE_AUDIO
	if (err > 0 && places_has(value)) {
		place_led_hit();
		if (shell == NULL) {
			(void)request_place(value);
		}
	}
#endif

	if (shell != NULL) {
		shell_print(shell, NFC_LOG_PREFIX "UID %08" PRIX32 " GBK: %s", uid, value);
	} else {
		#ifdef NAVI_PLACE_AUDIO
		LOG_INF("Block 4 (%u ms): UID %08" PRIX32 " GBK: %s", elapsed, uid, value);
#else
		LOG_INF("UID %08" PRIX32 " GBK: %s", uid, value);
#endif
	}
	return 0;
}

static int cmd_text(const struct shell *shell, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	struct u13t_card card;
	int err = u13t_read_card(reader, &card);

	if (err != 0) {
		shell_error(shell, "UID read failed (%d)", err);
		return err;
	}
	if (card.type != U13T_CARD_S50) {
		shell_error(shell, "GBK text scanning requires an S50 card");
		return -ENOTSUP;
	}
	return print_card_text(shell, card.uid);
}

static int cmd_write(const struct shell *shell, size_t argc, char **argv)
{
	ARG_UNUSED(argc);

	uint32_t uid;
	uint32_t block;
	uint8_t data[U13T_BLOCK_SIZE] = {0};
	size_t length = strlen(argv[3]);

	if (parse_number(argv[1], 16, UINT32_MAX, &uid) != 0 ||
	    parse_number(argv[2], 10, U13T_S50_BLOCKS - 1, &block) != 0 ||
	    length == 0 || length > 2 * sizeof(data) || length % 2 != 0 ||
	    hex2bin(argv[3], length, data, sizeof(data)) != length / 2) {
		shell_error(shell, "Usage: u13t write <hex UID> <block> <2-32 hex digits>");
		return -EINVAL;
	}

	int err = u13t_write_block(reader, uid, (uint8_t)block, data);

	if (err == 0) {
		shell_print(shell, "Block %" PRIu32 " written and verified", block);
	} else {
		shell_error(shell, "Write or verification failed (%d)", err);
	}
	return err;
}

static int cmd_keys_default(const struct shell *shell, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	static const uint8_t key[U13T_KEY_SIZE] = {0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF};
	int err = u13t_load_keys(reader, key, key);

	if (err == 0) {
		shell_print(shell, "Default A and B keys stored in the reader");
	} else {
		shell_error(shell, "Loading keys failed (%d)", err);
	}
	return err;
}

SHELL_STATIC_SUBCMD_SET_CREATE(u13t_commands,
	SHELL_CMD_ARG(uid, NULL, "Read the current card UID.", cmd_uid, 1, 0),
	SHELL_CMD_ARG(read, NULL, "Read a block: <block>.", cmd_read, 2, 0),
	SHELL_CMD_ARG(dump, NULL, "Read all 64 S50 blocks.", cmd_dump, 1, 0),
	SHELL_CMD_ARG(text, NULL, NFC_TEXT_HELP, cmd_text, 1, 0),
	SHELL_CMD_ARG(write, NULL, "Write and verify: <hex UID> <block> <hex bytes>.", cmd_write, 4, 0),
	SHELL_CMD_ARG(keys_default, NULL, "Store FFFFFFFFFFFF as the reader's A/B keys.",
		      cmd_keys_default, 1, 0),
	SHELL_SUBCMD_SET_END
);
SHELL_CMD_REGISTER(u13t, &u13t_commands, "U13T RFID reader", NULL);

int main(void)
{
	if (!device_is_ready(reader)) {
		LOG_ERR("U13T device is not ready");
		return -ENODEV;
	}

#ifdef NAVI_PLACE_AUDIO
	struct u13t_card_event previous = {0};
	bool have_previous = false;

	LOG_INF("U13T ready. Waiting for automatic UID reports.");
	for (;;) {
		struct u13t_card_event event;
		int err = u13t_wait_card_event(reader, &event);

		if (err != 0) {
			return err;
		}

		bool repeat = have_previous && event.card.uid == previous.card.uid &&
			      event.card.type == previous.card.type &&
			      event.received_ms - previous.received_ms < NFC_REPEAT_WINDOW_MS;

		have_previous = true;
		previous = event;
		if (repeat) {
			continue;
		}

		if (event.card.type == U13T_CARD_S50) {
			err = print_card_text(NULL, event.card.uid);
			if (err == -ENODATA || err == -EAGAIN || err == -ETIMEDOUT) {
				have_previous = false;
			}
		} else {
			LOG_INF("UID %08" PRIX32 ", type %04x", event.card.uid, event.card.type);
		}
	}
#else
	bool present = false;
	unsigned int missed_polls = 0;
	struct u13t_card previous = {0};

	LOG_INF("U13T ready. " NFC_TEXT_HELP);
	for (;;) {
		struct u13t_card card;
		int err = u13t_read_card(reader, &card);

		if (err == -ENODATA || err == -EIO) {
			if (missed_polls < 2U && ++missed_polls == 2U) {
				present = false;
			}
		} else if (err == 0) {
			missed_polls = 0;
			if (!present || card.uid != previous.uid || card.type != previous.type) {
				present = true;
				previous = card;
				if (card.type == U13T_CARD_S50) {
					err = print_card_text(NULL, card.uid);
					if (err == -ENODATA || err == -EAGAIN || err == -ETIMEDOUT) {
						present = false;
					}
				} else {
					LOG_INF("UID %08" PRIX32 ", type %04x", card.uid, card.type);
				}
			}
		}
		k_msleep(700);
	}
#endif
}

