/* SPDX-License-Identifier: Apache-2.0 */
#include <zephyr/drivers/led_strip.h>
#include <zephyr/drivers/i2s.h>
#include <zephyr/shell/shell.h>
#include "control.h"

static atomic_t rgb, errors, frames, last_rc;

static int rgbstat(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);
	shell_print(sh, "RGB #%06x frames=%d errors=%d rc=%d",
		    (unsigned)atomic_get(&rgb), (int)atomic_get(&frames),
		    (int)atomic_get(&errors), (int)atomic_get(&last_rc));
	return 0;
}
SHELL_CMD_ARG_REGISTER(rgbstat, NULL, "Last accepted RGB frame and driver health.", rgbstat, 1, 0);

static void heartbeat(void *a, void *b, void *c)
{
	const struct device *led = DEVICE_DT_GET(DT_ALIAS(rgb0));
	const struct device *tx = DEVICE_DT_GET(DT_PARENT(DT_ALIAS(rgb0)));
	unsigned phase = 0, green_phase = 0;
	int previous = -1;
	while (device_is_ready(led)) {
		int duty, fault;
		int running = motor_status(&duty, &fault);
		struct reading r = ina_reading();
		struct led_rgb pixel = {0};
		bool show = atomic_get(&feedback) > 0;
		bool transfer = atomic_get(&updating) > 0;
		if (show) {
			atomic_dec(&feedback);
		}
		if (transfer) {
			atomic_dec(&updating);
		}
		bool radio_hint = atomic_get(&radio_flash) > 0;
		if (radio_hint) {
			atomic_dec(&radio_flash);
		}
		bool preview = atomic_get(&direction_flash) > 0;
		if (preview) {
			atomic_dec(&direction_flash);
		}
		bool debug = motor_debug();
		if (debug && (fault || r.error)) {
			pixel.r = phase % 4 < 2 ? 20 : 0;
		} else if (debug && phase % 6 >= 3) {
			/* Dark half of the direction blink, even with BLE active. */
		} else if (debug || running || (preview && !fault && !transfer && !atomic_get(&radio_error))) {
			int saved, speed, local;
			if (motor_settings(&saved, &speed, &local)) {
				pixel.r = pixel.g = pixel.b = 13;
			} else {
				pixel.r = 18;
				pixel.g = 6;
			}
		} else if (radio_hint) {
			if (radio_active()) {
				pixel.b = 18;
			} else {
				pixel.r = 18;
			}
		} else if (transfer) {
			pixel.r = pixel.b = phase % 4 < 2 ? 14 : 0;
		} else if (show) {
			if (r.error || r.alert) {
				pixel.r = 20;
			} else {
				pixel.g = pixel.b = 14;
			}
		} else if (atomic_get(&radio_error)) {
			pixel.r = phase % 6 < 3 ? 16 : 0;
		} else {
			int period = motor_green_period();
			if (period > 0) {
				/* Accumulate phase so changing voltage cannot skip a pulse. */
				pixel.g = green_phase < 500 ? 10 : 0;
				green_phase = (green_phase + (1000 + period / 2) / period) % 1000;
			} else {
				green_phase = 0;
				if (!period) {
					pixel.g = 10;
				} else if (fault || r.error) {
					pixel.r = phase % 6 < 3 ? 16 : 0;
				}
			}
		}
		/* Dim the onboard RGB only, including errors and KEY feedback. */
		pixel.r /= 2;
		pixel.g /= 2;
		pixel.b /= 2;
		int color = (pixel.r << 16) | (pixel.g << 8) | pixel.b;

		if (color != previous || phase % 20 == 0) {
			int rc = led_strip_update_rgb(led, &pixel, 1);

			if (rc < 0) {
				/* A short frame can finish before DRAIN under load.
				 * Reset only the LED TX queue, never the I2S1 audio bus.
				 */
				atomic_inc(&errors);
				if (i2s_trigger(tx, I2S_DIR_TX, I2S_TRIGGER_DROP) == 0) {
					k_msleep(2);
					rc = led_strip_update_rgb(led, &pixel, 1);
				}
			}
			atomic_set(&last_rc, rc);
			if (rc == 0) {
				atomic_set(&rgb, color);
				atomic_inc(&frames);
				previous = color;
			} else {
				previous = -1;
			}
		}
		phase++;
		k_msleep(100);
	}
}
K_THREAD_DEFINE(navi_heartbeat, 2048, heartbeat, NULL, NULL, NULL, 10, 0, 0);
