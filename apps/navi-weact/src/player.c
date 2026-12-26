/* SPDX-License-Identifier: Apache-2.0 */

#include "player.h"
#include "places.h"
#include <zephyr/sys/byteorder.h>

#include <errno.h>
#include <zephyr/audio/codec.h>
#include <zephyr/device.h>
#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>

LOG_MODULE_REGISTER(media_player, LOG_LEVEL_INF);

#define AMP_NODE DT_ALIAS(audio_amp)
#define PCM_CHANNELS 2
#define PCM_BLOCK_FRAMES 24000U
#define PCM_BLOCK_SIZE (PCM_BLOCK_FRAMES * PCM_CHANNELS * sizeof(int16_t))
#define TONE_RATE 48000U
#define TONE_FRAMES (TONE_RATE / 10U)
#define TONE_PERIOD (TONE_RATE / 1000U)

BUILD_ASSERT(PCM_BLOCK_SIZE <= 4092U * CONFIG_DMA_ESP32_MAX_DESCRIPTOR_NUM);
BUILD_ASSERT(TONE_FRAMES <= PCM_BLOCK_FRAMES);

static const struct device *const amplifier = DEVICE_DT_GET(AMP_NODE);
static const struct device *const audio_tx = DEVICE_DT_GET(DT_BUS(AMP_NODE));

K_MEM_SLAB_DEFINE_STATIC(pcm_slab, PCM_BLOCK_SIZE, 1, 4);

static int configure_output(uint32_t rate)
{
	if (!device_is_ready(amplifier)) {
		return -ENODEV;
	}

	struct audio_codec_cfg cfg = {
		.dai_type = AUDIO_DAI_TYPE_I2S,
		.dai_route = AUDIO_ROUTE_PLAYBACK,
		.dai_cfg.i2s = {
			.word_size = 16,
			.channels = PCM_CHANNELS,
			.format = I2S_FMT_DATA_FORMAT_I2S | I2S_FMT_CLK_NF_NB,
			.options = I2S_OPT_BIT_CLK_CONTROLLER | I2S_OPT_FRAME_CLK_CONTROLLER,
			.frame_clk_freq = rate,
			.mem_slab = &pcm_slab,
			.block_size = PCM_BLOCK_SIZE,
			.timeout = 200,
		},
	};

	return audio_codec_configure(amplifier, &cfg);
}

struct place_stream {
	const char *name;
	int64_t requested_at;
	struct fs_file_t file;
	uint32_t remaining;
};

/* Raise speech by ~10 dB before the volume control. A continuous soft knee
 * above 75% of full scale keeps the peaks of louder clips inside int16.
 * The 1 kHz test tone is intentionally unaffected.
 */
static int16_t speech_sample(int16_t input)
{
	int32_t mag = (input < 0 ? -(int32_t)input : input) * 16 / 5;

	if (mag > 24576) {
		int32_t excess = mag - 24576;

		mag = 24576 + 8191 * excess / (8191 + excess);
	}
	return input < 0 ? -mag : mag;
}

static int queue_pcm(struct place_stream *place, uint32_t *tone_frame,
		     const atomic_t *volume)
{
	void *block;
	int err = k_mem_slab_alloc(&pcm_slab, &block, K_MSEC(200));

	if (err < 0) {
		return err;
	}

	int16_t *samples = block;
	size_t frames = 0;

	if (place != NULL) {
		size_t count = MIN(place->remaining, PCM_BLOCK_FRAMES * sizeof(int16_t));

		if (count != 0) {
			ssize_t read = fs_read(&place->file, block, count);

			if (read != count) {
				err = read < 0 ? (int)read : -EIO;
			} else {
				place->remaining -= count;
				frames = count / sizeof(int16_t);
				for (size_t i = frames; i > 0; i--) {
					int16_t sample = (int16_t)sys_get_le16(
						(uint8_t *)block + (i - 1) * sizeof(int16_t));

					sample = speech_sample(sample);
					samples[2 * (i - 1)] = sample;
					samples[2 * (i - 1) + 1] = sample;
				}
			}
		}
	}
	for (; place == NULL && frames < PCM_BLOCK_FRAMES; frames++) {
		int16_t *frame = &samples[frames * PCM_CHANNELS];

		if (*tone_frame == TONE_FRAMES) {
			break;
		}
		int phase = ((*tone_frame)++ + TONE_PERIOD / 4) % TONE_PERIOD;
		int16_t value = (MIN(phase, (int)TONE_PERIOD - phase) -
				 (int)TONE_PERIOD / 4) * 256;

		frame[0] = value;
		frame[1] = value;
	}

	if (frames > 0 && err >= 0) {
		int32_t level = atomic_get(volume);

		for (size_t i = 0; i < frames * PCM_CHANNELS; i++) {
			samples[i] = (int32_t)samples[i] * level / 100;
		}

		err = i2s_write(audio_tx, block, frames * PCM_CHANNELS * sizeof(*samples));
		if (err == 0) {
			return 1;
		}
	}

	k_mem_slab_free(&pcm_slab, block);
	return err;
}

static int drain_output(const atomic_t *stop, uint32_t rate)
{
	int err = i2s_trigger(audio_tx, I2S_DIR_TX, I2S_TRIGGER_DRAIN);

	if (err != 0) {
		return err;
	}

	int64_t deadline = k_uptime_get() +
		PCM_BLOCK_FRAMES * MSEC_PER_SEC / rate + 200;

	while (k_mem_slab_num_used_get(&pcm_slab) != 0) {
		if (atomic_get(stop)) {
			return -ECANCELED;
		}
		if (k_uptime_get() >= deadline) {
			return -ETIMEDOUT;
		}
		k_msleep(2);
	}
	return 0;
}

static int stream_output(struct place_stream *place, uint32_t rate,
			 const atomic_t *stop, const atomic_t *volume)
{
	int err = configure_output(rate);

	if (err < 0) {
		return err;
	}

	uint32_t tone_frame = 0;
	err = queue_pcm(place, &tone_frame, volume);
	if (err <= 0 || atomic_get(stop)) {
		(void)i2s_trigger(audio_tx, I2S_DIR_TX, I2S_TRIGGER_DROP);
		return atomic_get(stop) ? -ECANCELED : err;
	}

	/* On this S3, linking a new block to running GDMA skips alternate
	 * blocks. Build the entire descriptor chain before starting I2S.
	 * For custom clips longer than the slab, drain before reusing it.
	 */
	audio_codec_start_output(amplifier);
	int64_t started = k_uptime_get();
	err = i2s_trigger(audio_tx, I2S_DIR_TX, I2S_TRIGGER_START);
	if (err == 0 && place != NULL) {
		LOG_INF("Place playback started: %s (%lld ms to I2S)", place->name,
			(long long)(k_uptime_get() - place->requested_at));
	}
	while (err == 0) {
		err = drain_output(stop, rate);
		if (err || place == NULL || !place->remaining) {
			break;
		}
		err = queue_pcm(place, &tone_frame, volume);
		if (err <= 0 || atomic_get(stop)) {
			err = atomic_get(stop) ? -ECANCELED : err;
			break;
		}
		err = i2s_trigger(audio_tx, I2S_DIR_TX, I2S_TRIGGER_START);
	}

	audio_codec_stop_output(amplifier);
	if (err < 0) {
		(void)i2s_trigger(audio_tx, I2S_DIR_TX, I2S_TRIGGER_DROP);
	} else if (place != NULL) {
		LOG_INF("Place playback finished: %s (%u ms)", place->name,
			(unsigned int)(k_uptime_get() - started));
	}
	return err;
}

int media_play_tone(const atomic_t *stop, const atomic_t *volume)
{
	return stream_output(NULL, TONE_RATE, stop, volume);
}

int media_play_place(const char *name, const atomic_t *stop, const atomic_t *volume)
{
	struct place_stream place = {
		.name = name,
		.requested_at = k_uptime_get(),
	};
	int err = places_open(&place.file, name, &place.remaining);

	if (err != 0) {
		return err;
	}
	err = stream_output(&place, PLACES_RATE, stop, volume);
	int close_err = places_close(&place.file);

	return err != 0 ? err : close_err;
}
