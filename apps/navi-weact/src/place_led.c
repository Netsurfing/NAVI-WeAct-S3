/* SPDX-License-Identifier: Apache-2.0 */
#include "place_led.h"
#include "places.h"
#include "motor.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <zephyr/drivers/pwm.h>
#include <zephyr/init.h>
#include <zephyr/kernel.h>

#define LED_FILE PLACES_MOUNT "/led.bin"
#define LED_TMP PLACES_MOUNT "/led.tmp"

static const struct pwm_dt_spec indicator = PWM_DT_SPEC_GET_BY_IDX(DT_PATH(zephyr_user), 2);
static K_MUTEX_DEFINE(led_lock);

static int save_led(uint32_t value)
{
	struct fs_file_t file;
	uint32_t record[] = {value, ~value};

	fs_file_t_init(&file);
	int rc = fs_open(&file, LED_TMP, FS_O_CREATE | FS_O_WRITE | FS_O_TRUNC);
	if (rc) {
		return rc;
	}
	ssize_t n = fs_write(&file, record, sizeof(record));
	rc = fs_close(&file);
	if (n != sizeof(record)) {
		return n < 0 ? n : -EIO;
	}
	return rc ? rc : fs_rename(LED_TMP, LED_FILE);
}

/* Time is in tenths of a second. Zero disables, 36001 latches until off. */
#define LED_LATCH 36001
static int ticks = 10, percent = 50;
static int64_t led_deadline;
static int led_error;
static bool lit;

static void expire_led(struct k_work *work);
static K_WORK_DELAYABLE_DEFINE(timeout_work, expire_led);

static bool valid_led(long time, long brightness)
{
	return time >= 0 && time <= LED_LATCH && brightness >= 0 && brightness <= 100;
}

static void restore_led(uint32_t value, uint32_t check)
{
	if (check == ~value && valid_led(value / 1000, value % 1000)) {
		ticks = value / 1000;
		percent = value % 1000;
	}
}

/* All runtime access, including the delayed callback, holds led_lock. */
static int drive_led(bool enable)
{
	enable = enable && ticks && percent;
	uint32_t pulse = enable ? indicator.period * percent / 100U : 0;

	led_error = pwm_is_ready_dt(&indicator) ? pwm_set_pulse_dt(&indicator, pulse) : -ENODEV;
	if (!led_error) {
		lit = enable;
	}
	led_deadline = 0;
	if (led_error && lit) {
		/* Retry a failed switch-off instead of leaving an unattended light on. */
		led_deadline = k_uptime_get() + 500;
	} else if (lit && ticks != LED_LATCH) {
		led_deadline = k_uptime_get() + ticks * 100;
	}
	if (led_deadline) {
		k_work_reschedule(&timeout_work, K_MSEC(MAX(1, led_deadline - k_uptime_get())));
	} else {
		k_work_cancel_delayable(&timeout_work);
	}
	return led_error;
}

static void expire_led(struct k_work *work)
{
	ARG_UNUSED(work);
	k_mutex_lock(&led_lock, K_FOREVER);
	/* A new card may have reset the deadline while this callback was queued. */
	if (led_deadline && k_uptime_get() >= led_deadline) {
		drive_led(false);
	}
	k_mutex_unlock(&led_lock);
}

void place_led_hit(void)
{
	k_mutex_lock(&led_lock, K_FOREVER);
	drive_led(true);
	k_mutex_unlock(&led_lock);
}

int place_led_status(int *time, int *brightness, int *on)
{
	k_mutex_lock(&led_lock, K_FOREVER);
	*time = ticks;
	*brightness = percent;
	*on = lit;
	int rc = led_error;
	k_mutex_unlock(&led_lock);
	return rc;
}

int place_led_command(const char *arg)
{
	bool test = !strcmp(arg, "test");
	bool off = !strcmp(arg, "off");
	long time = 0, brightness = 0;

	if (!test && !off) {
		char *end;
		time = strtol(arg, &end, 10);
		if (arg == end || *end != ',') {
			return -EINVAL;
		}
		arg = end + 1;
		brightness = strtol(arg, &end, 10);
		if (arg == end || *end || !valid_led(time, brightness)) {
			return -EINVAL;
		}
	}
	if (!off && !motor_reserve_update()) {
		return -EBUSY;
	}
	k_mutex_lock(&led_lock, K_FOREVER);
	int rc = 0;
	if (test || off) {
		rc = drive_led(test);
	} else if (time != ticks || brightness != percent) {
		rc = save_led(time * 1000 + brightness);
		if (!rc) {
			ticks = time;
			percent = brightness;
			rc = drive_led(false);
		}
	}
	k_mutex_unlock(&led_lock);
	if (!off) {
		motor_release_update();
	}
	return rc;
}

static int init_led(void)
{
	struct fs_file_t file;
	uint32_t record[2];

	fs_file_t_init(&file);
	if (!fs_open(&file, LED_FILE, FS_O_READ)) {
		if (fs_read(&file, record, sizeof(record)) == sizeof(record)) {
			restore_led(record[0], record[1]);
		}
		fs_close(&file);
	}
	drive_led(false);
	return 0;
}

SYS_INIT(init_led, APPLICATION, UTIL_INC(CONFIG_APPLICATION_INIT_PRIORITY));
