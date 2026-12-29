/* SPDX-License-Identifier: Apache-2.0 */
#include "motor.h"
#include "control.h"
#include <zephyr/logging/log.h>
LOG_MODULE_REGISTER(navi_motor, LOG_LEVEL_INF);
#include <zephyr/drivers/gpio.h>
#include <zephyr/drivers/pwm.h>
#include <string.h>
#include <zephyr/fs/fs.h>
#include "places.h"

#define CONFIG_FILE_PATH PLACES_MOUNT "/drive.bin"
#define TEMP_FILE_PATH PLACES_MOUNT "/drive.tmp"

static int store_drive(uint8_t value)
{
	struct fs_file_t file;
	uint8_t data[] = {value, (uint8_t)~value};
	fs_file_t_init(&file);
	int rc = fs_open(&file, TEMP_FILE_PATH, FS_O_CREATE | FS_O_WRITE | FS_O_TRUNC);
	if (rc) {
		return rc;
	}
	ssize_t n = fs_write(&file, data, sizeof(data));
	rc = fs_close(&file);
	return rc || n != sizeof(data) ? -EIO : fs_rename(TEMP_FILE_PATH, CONFIG_FILE_PATH);
}

static uint8_t load_drive(void)
{
	struct fs_file_t file;
	uint8_t data[3];
	fs_file_t_init(&file);
	if (fs_open(&file, CONFIG_FILE_PATH, FS_O_READ)) {
		return 0;
	}
	ssize_t n = fs_read(&file, data, sizeof(data));
	return !fs_close(&file) && n == 2 && (data[0] ^ data[1]) == 255 &&
	       (data[0] & 127) <= 100 ? data[0] : 0;
}

#define GUARD_FILE PLACES_MOUNT "/guard.bin"
#define GUARD_TEMP PLACES_MOUNT "/guard.tmp"

static int write_pair(const char *temp, const char *file_path, uint32_t value, uint32_t start)
{
	struct fs_file_t file;
	/* Mark the extended format so an incomplete record cannot be
	 * interpreted as an old single threshold. */
	uint32_t tagged = start ? value | 0x80000000U : value;
	uint32_t words[] = {tagged, ~tagged, start, ~start};
	size_t size = start ? sizeof(words) : 2 * sizeof(uint32_t);
	fs_file_t_init(&file);
	int rc = fs_open(&file, temp, FS_O_CREATE | FS_O_WRITE | FS_O_TRUNC);
	if (rc) {
		return rc;
	}
	ssize_t n = fs_write(&file, words, size);
	rc = fs_close(&file);
	return rc || n != size ? -EIO : fs_rename(temp, file_path);
}

static int read_pair(const char *file_path, int *start)
{
	struct fs_file_t file;
	uint32_t words[5];
	fs_file_t_init(&file);
	if (fs_open(&file, file_path, FS_O_READ)) {
		return 0;
	}
	ssize_t n = fs_read(&file, words, sizeof(words));
	if (fs_close(&file) || (n != 8 && n != 16) || words[0] != ~words[1]) {
		return 0;
	}
	if ((n == 16) != !!(words[0] & 0x80000000U)) {
		return 0;
	}
	if (n == 16) {
		if (!start || !words[2] || words[2] > 10800 || words[2] != ~words[3]) {
			return 0;
		}
		*start = words[2];
	}
	return (int)(words[0] & 0x7fffffffU);
}

static int write_guard(uint32_t value, uint32_t start)
{
	return write_pair(GUARD_TEMP, GUARD_FILE, value, start);
}

#define VOLT_FILE PLACES_MOUNT "/volts.bin"
static int write_voltage(uint32_t value)
{
	return write_pair(PLACES_MOUNT "/volts.tmp", VOLT_FILE, value, 0);
}

#define USER DT_PATH(zephyr_user)
static const struct pwm_dt_spec drive = PWM_DT_SPEC_GET(USER);
static const struct pwm_dt_spec back = PWM_DT_SPEC_GET_BY_IDX(USER, 1);
static const struct gpio_dt_spec run = GPIO_DT_SPEC_GET(USER, run_gpios);
static const struct gpio_dt_spec awake = GPIO_DT_SPEC_GET(USER, awake_gpios);
static const struct gpio_dt_spec fault = GPIO_DT_SPEC_GET(USER, fault_gpios);
static const struct gpio_dt_spec key = GPIO_DT_SPEC_GET(DT_ALIAS(sw1), gpios);
static K_MUTEX_DEFINE(lock);
static bool ready, reserved;
static int desired_mv;
static bool resume_enabled, boot_pending;
static bool reverse, physical, armed, pending;
static int saved_dir, saved_speed, released, pushed;
static int64_t coast_until, brake_until;
static bool debug_mode, jogging;

bool motor_debug(void)
{
	k_mutex_lock(&lock, K_FOREVER);
	bool enabled = debug_mode;
	k_mutex_unlock(&lock);
	return enabled;
}
atomic_t direction_flash;

static void disarm(void)
{
	boot_pending = false;
	pending = false;
	armed = false;
	released = pushed = 0;
}

static void restore_drive(uint8_t value)
{
	saved_dir = value >> 7;
	reverse = saved_dir != 0;
	saved_speed = value & 127;
}

int motor_settings(int *saved, int *speed, int *local)
{
	k_mutex_lock(&lock, K_FOREVER);
	*saved = saved_dir;
	*speed = saved_speed;
	*local = physical;
	int dir = reverse;
	k_mutex_unlock(&lock);
	return dir;
}
static int target, actual, failed;
static int64_t deadline, inhibit_until;
static int limit_mv, start_mv, stable_ms, last_mv;
static int64_t high_since = -1, last_sample = -1, next_step;
static bool limiting;
#define SAMPLE_TIMEOUT 40
#define RISE_STEP_MS 20
static atomic_t key_consumed;

void motor_image_guard(void)
{
	k_mutex_lock(&lock, K_FOREVER);
	disarm();
	inhibit_until = k_uptime_get() + 2500;
	atomic_set(&updating, 25);
	k_mutex_unlock(&lock);
}
atomic_t updating, feedback;

/* All trace access is serialized by lock. Absolute end offsets avoid
 * accumulating monitor jitter. A partial trace is never eligible. */
static struct segment {
	uint32_t end_ms;
	uint8_t setpoint, duty;
} trace[512];
static int count, cursor;
static int replay_session; /* Zero identifies the local USB shell. */
static bool recording, valid_trace, trace_dir, playing, prior_dir;
static int64_t origin;

static void capture(int64_t now)
{
	if (!recording) {
		return;
	}
	int64_t elapsed = now - origin;
	if (elapsed > UINT32_MAX) {
		recording = false;
		return;
	}
	uint32_t start = count ? trace[count - 1].end_ms : 0;
	if (elapsed == start) {
		return;
	}
	if (count && trace[count - 1].setpoint == target && trace[count - 1].duty == actual) {
		trace[count - 1].end_ms = elapsed;
	} else if (count < (int)ARRAY_SIZE(trace)) {
		trace[count++] = (struct segment){elapsed, target, actual};
	} else {
		recording = false;
	}
}

static void stop_locked(int error)
{
	disarm();
	physical = jogging = false;
	brake_until = 0;
	limiting = false;
	high_since = -1;
	if (target) {
		coast_until = k_uptime_get() + 800;
	}
	int sleep_error = gpio_pin_set_dt(&awake, 0);
	int64_t stopped = k_uptime_get();
	capture(stopped);
	int pwm_error = pwm_set_pulse_dt(&drive, 0);
	int back_error = pwm_set_pulse_dt(&back, 0);
	if (sleep_error || pwm_error || back_error) {
		ready = false;
		error = -EIO;
	}
	if (playing) {
		reverse = prior_dir;
		playing = false;
		LOG_INF("Replay stopped after %u ms, error=%d", (uint32_t)(stopped - origin), error);
	} else if (target) {
		valid_trace = false;
		for (int i = 0; recording && !error && i < count; i++) {
			if (trace[i].duty) {
				valid_trace = true;
				break;
			}
		}
		LOG_INF("Run dir=%d duration=%u ms segments=%d usable=%d", trace_dir,
			(uint32_t)(stopped - origin), count, valid_trace);
		recording = false;
	}
	target = actual = 0;
	if (error) {
		failed = error;
	}
}

bool motor_reserve_update(void)
{
	k_mutex_lock(&lock, K_FOREVER);
	bool ok = !reserved && !target && !debug_mode;
	if (ok) {
		disarm();
		reserved = true;
		atomic_set(&updating, 12);
	}
	k_mutex_unlock(&lock);
	return ok;
}

void motor_release_update(void)
{
	k_mutex_lock(&lock, K_FOREVER);
	reserved = false;
	k_mutex_unlock(&lock);
}

int motor_status(int *duty, int *err)
{
	k_mutex_lock(&lock, K_FOREVER);
	*duty = actual;
	*err = ready ? failed : -ENODEV;
	int result = target;
	k_mutex_unlock(&lock);
	return result;
}

/* Low seven bits are the physical button duty, bit 7 selects reverse. */
int motor_save(int packed)
{
	if (packed < 0 || packed > 228 || (packed & 127) > 100) {
		return -EINVAL;
	}
	k_mutex_lock(&lock, K_FOREVER);
	if (!ready || debug_mode || target || reserved || k_uptime_get() < inhibit_until ||
	    gpio_pin_get_dt(&run) != 0) {
		k_mutex_unlock(&lock);
		return -EBUSY;
	}
	reserved = true;
	disarm();
	k_mutex_unlock(&lock);
	int rc = store_drive(packed);
	k_mutex_lock(&lock, K_FOREVER);
	if (!rc) {
		restore_drive(packed);
		atomic_set(&direction_flash, 15);
	}
	reserved = false;
	k_mutex_unlock(&lock);
	return rc;
}

/* Packed as millivolts * 10 + resume flag. */
static bool voltage_valid(int packed)
{
	return packed == 0 || (packed / 10 >= 100 && packed / 10 <= 10800 &&
			       packed % 10 <= 1);
}

int voltage_setting(void)
{
	k_mutex_lock(&lock, K_FOREVER);
	int value = desired_mv * 10 + resume_enabled;
	k_mutex_unlock(&lock);
	return value;
}

int voltage_save(int packed)
{
	if (!voltage_valid(packed)) {
		return -EINVAL;
	}
	k_mutex_lock(&lock, K_FOREVER);
	if (!ready || debug_mode || target || reserved || brake_until ||
	    gpio_pin_get_dt(&run) != 0 || k_uptime_get() < inhibit_until ||
	    (packed && !limit_mv)) {
		k_mutex_unlock(&lock);
		return -EBUSY;
	}
	disarm();
	reserved = true;
	k_mutex_unlock(&lock);
	int rc = write_voltage(packed);
	k_mutex_lock(&lock, K_FOREVER);
	if (!rc) {
		desired_mv = packed / 10;
		resume_enabled = packed % 10;
	}
	reserved = false;
	k_mutex_unlock(&lock);
	return rc;
}

static int voltage_duty(int mv)
{
	return mv <= desired_mv ? 100 : (desired_mv * 100 + mv / 2) / mv;
}

static bool guard_valid(int packed)
{
	return packed / 1000 >= 2700 && packed / 1000 <= 10800 &&
	       packed % 1000 >= 1 && packed % 1000 <= 600;
}

/* Older settings used a strict > comparison in whole millivolts. */
static bool valid_start(int packed, int start)
{
	return guard_valid(packed) && start > packed / 1000 && start <= 10800;
}

static void configure_guard(int packed, int start)
{
	limit_mv = packed / 1000;
	start_mv = start ? start : limit_mv + 1;
	stable_ms = (packed % 1000) * 100;
	high_since = -1;
}

int guard_save(int packed, int start)
{
	if (!guard_valid(packed) || (start && !valid_start(packed, start))) {
		return -EINVAL;
	}
	k_mutex_lock(&lock, K_FOREVER);
	if (!ready || debug_mode || target || reserved || k_uptime_get() < inhibit_until ||
	    gpio_pin_get_dt(&run) != 0) {
		k_mutex_unlock(&lock);
		return -EBUSY;
	}
	/* Legacy clients may not silently collapse an independent start level. */
	if (!start && start_mv > limit_mv + 1) {
		k_mutex_unlock(&lock);
		return -EINVAL;
	}
	reserved = true;
	disarm();
	k_mutex_unlock(&lock);
	int rc = write_guard(packed, start);
	k_mutex_lock(&lock, K_FOREVER);
	if (!rc) {
		configure_guard(packed, start);
	}
	reserved = false;
	k_mutex_unlock(&lock);
	return rc;
}

static bool fresh(int64_t now)
{
	return last_sample >= 0 && now - last_sample <= SAMPLE_TIMEOUT;
}

static bool qualified(int64_t now)
{
	return limit_mv && fresh(now) && high_since >= 0 &&
	       last_sample - high_since >= stable_ms;
}

/* Voltage indication is independent of the normal start delay.
 * -1: unavailable, 0: solid green, positive: period in 100 ms ticks. */
int motor_green_period(void)
{
	k_mutex_lock(&lock, K_FOREVER);
	int period = -1;
	if (ready && !target && !brake_until && !debug_mode && !reserved &&
	    start_mv && fresh(k_uptime_get()) && gpio_pin_get_dt(&fault) == 0) {
		int gap = start_mv - last_mv;
		period = gap <= 0 ? 0 : 4 + gap * 20 / start_mv;
	}
	k_mutex_unlock(&lock);
	return period;
}

int guard_status(int *mv, int *start, int *ms, int *elapsed, bool *resuming)
{
	k_mutex_lock(&lock, K_FOREVER);
	int64_t now = k_uptime_get();
	*resuming = boot_pending;
	*mv = limit_mv;
	*start = start_mv;
	*ms = stable_ms;
	*elapsed = high_since < 0 || !fresh(now) ? 0 :
		   (int)MIN(last_sample - high_since, stable_ms);
	/* Unset, sensor unavailable, low, timing, ready, regulating, waiting switch held. */
	int state = !limit_mv ? 0 : !fresh(now) ? 1 :
		    target ? (limiting ? 5 : 4) : last_mv < start_mv ? 2 :
		    !qualified(now) ? (pending ? 6 : 3) : 4;
	k_mutex_unlock(&lock);
	return state;
}

static void output_locked(int next)
{
	if (next != actual && pwm_set_pulse_dt(reverse ? &back : &drive,
					       drive.period * next / 100)) {
		stop_locked(-EIO);
	} else {
		if (actual != next) {
			capture(k_uptime_get());
			actual = next;
		}
	}
}

/* DRV8833 slow decay: both inputs high and nSLEEP high. Disable
 * the bridge while changing both PWM legs to avoid a reverse pulse. */
static void brake_locked(int64_t now)
{
	stop_locked(0);
	if (!ready || gpio_pin_get_dt(&fault) ||
	    pwm_set_pulse_dt(&drive, drive.period) ||
	    pwm_set_pulse_dt(&back, back.period) ||
	    gpio_pin_set_dt(&awake, 1)) {
		stop_locked(-EIO);
		return;
	}
	brake_until = now + 300;
}

static void replay_tick(int64_t now)
{
	uint32_t total = trace[count - 1].end_ms;
	int64_t elapsed = now - origin;
	while (cursor && elapsed >= total - trace[cursor - 1].end_ms) {
		cursor--;
	}
	if (elapsed >= total) {
		stop_locked(0);
		return;
	}
	target = trace[cursor].setpoint;
	output_locked(trace[cursor].duty);
}

static void tick(int64_t now)
{
	if (brake_until) {
		if (gpio_pin_get_dt(&fault) || !fresh(now)) {
			stop_locked(-EIO);
		} else if (now >= brake_until) {
			stop_locked(0);
		}
		return;
	}
	if (!target) {
		return;
	}
	int pressed = gpio_pin_get_dt(&key);
	if (pressed && !jogging) {
		atomic_set(&key_consumed, 1);
	}
	if (gpio_pin_get_dt(&fault) != 0 || pressed < 0) {
		stop_locked(-EIO);
	} else if (jogging && (!pressed || gpio_pin_get_dt(&run) != 0)) {
		brake_locked(now);
	} else if (playing && (pressed || now >= deadline)) {
		stop_locked(pressed ? -ECANCELED : -ETIMEDOUT);
	} else if (!jogging && (pressed || (physical ? gpio_pin_get_dt(&run) != 1 : now >= deadline))) {
		stop_locked(0);
	} else if (!fresh(now)) {
		stop_locked(-ETIMEDOUT);
		last_sample = -1;
	} else if (playing) {
		if (gpio_pin_get_dt(&run) != 0) {
			stop_locked(-ECANCELED);
		} else {
			replay_tick(now);
		}
	} else if (actual > target) {
		output_locked(target);
	}
}

/* Process every acquired conversion, including dips between monitor ticks.
 * Rise slowly, hold a small reserve and shed load faster than it is added. */
void motor_sample(int mv, int error)
{
	k_mutex_lock(&lock, K_FOREVER);
	int64_t now = k_uptime_get();
	bool gap = !fresh(now);
	int drop = gap ? 0 : last_mv - mv;
	if (gap || error || !limit_mv || mv < start_mv) {
		high_since = -1;
	}
	if ((target || brake_until) && (gap || error || !limit_mv || mv <= limit_mv)) {
		stop_locked(error || gap ? -ETIMEDOUT : -ERANGE);
	}
	last_sample = error ? -1 : now;
	last_mv = mv;
	if (!error && limit_mv && mv >= start_mv && high_since < 0) {
		high_since = now;
	}
	tick(now);
	if (target && physical && desired_mv) {
		/* Limit increases even on a falling supply. Never catch up missed
		 * steps in a burst, and apply a lower calculated duty immediately. */
		int goal = voltage_duty(mv);
		int next = actual;
		if (goal < actual) {
			next = goal;
			next_step = now + RISE_STEP_MS;
		} else if (goal > actual && now >= next_step) {
			next++;
			next_step = now + RISE_STEP_MS;
		}
		limiting = false;
		output_locked(next);
	} else if (target) {
		int reserve = mv - limit_mv;
		int next = actual;
		if (reserve < 80 || (drop > 25 && reserve < 2 * drop + 80)) {
			/* Never compensate or boost a replay after a protective cut. */
			if (playing) {
				stop_locked(-ERANGE);
				k_mutex_unlock(&lock);
				return;
			}
			int cut = reserve < 40 || drop > 100 ? 5 : 1;
			next = actual > cut ? actual - cut : 0;
			next_step = now + 120;
		} else if (!playing && reserve > 120 && now >= next_step && actual < target) {
			next++;
			next_step = now + (reserve > 250 ? RISE_STEP_MS : 100);
		}
		limiting = next < target && (reserve <= 120 || next < actual);
		output_locked(next);
	}
	k_mutex_unlock(&lock);
}

static int start_locked(int value, int64_t now, bool local)
{
	disarm();
	if (gpio_pin_get_dt(&fault) || gpio_pin_set_dt(&awake, 1)) {
		stop_locked(-EIO);
		return -EIO;
	}
	if (!playing) {
		count = 0;
		valid_trace = false;
		trace_dir = reverse;
		recording = true;
	}
	origin = k_uptime_get();
	physical = local;
	failed = 0;
	/* The first fresh sample after this interval starts the ramp at 1%. */
	next_step = origin + RISE_STEP_MS;
	target = value;
	deadline = now + 1500;
	return 0;
}

static void poll_run(int down)
{
	int pressed = gpio_pin_get_dt(&run);
	int64_t now = k_uptime_get();
	if (debug_mode || !ready || reserved || target || down || now < inhibit_until ||
	    (!saved_speed && !desired_mv) || pressed < 0 || gpio_pin_get_dt(&fault)) {
		disarm();
	} else if (boot_pending && pressed) {
		/* Remain asleep through low or missing samples while RUN stays
		 * asserted. Saturate the debounce counter for indefinite waits. */
		if (pushed < 4) {
			pushed++;
		}
		if (pushed == 4 && fresh(now) && limit_mv && last_mv >= start_mv) {
			start_locked(100, now, true);
		}
	} else if (!pressed) {
		boot_pending = false;
		pending = false;
		pushed = 0;
		if (released < 4 && ++released == 4) {
			armed = true;
		}
	} else {
		released = 0;
		if (armed && ++pushed == 4) {
			armed = false;
			pending = limit_mv && now >= coast_until;
		}
		if (pending && qualified(now)) {
			start_locked(desired_mv ? 100 : saved_speed, now, true);
		}
	}
}

int motor_cmd(const char *op, int value)
{
	int rc = 0;
	k_mutex_lock(&lock, K_FOREVER);
	int64_t now = k_uptime_get();
	if (strcmp(op, "stop")) {
		tick(now);
	}
	if (!strcmp(op, "stop")) {
		if (jogging) {
			brake_locked(now);
		} else if (ready && !brake_until) {
			stop_locked(0);
		}
		atomic_set(&key_consumed, 1);
	} else if (debug_mode || !ready || reserved || now < inhibit_until || gpio_pin_get_dt(&key) != 0) {
		rc = -EBUSY;
	} else if (!strcmp(op, "replay")) {
		if (target || brake_until || now < coast_until || gpio_pin_get_dt(&run) != 0) {
			rc = -EBUSY;
		} else if (!valid_trace) {
			rc = -ENODATA;
		} else if (!qualified(now) || last_mv - limit_mv <= 120) {
			rc = -EAGAIN;
		} else {
			prior_dir = reverse;
			reverse = !trace_dir;
			replay_session = value;
			playing = true;
			cursor = count - 1;
			rc = start_locked(trace[cursor].setpoint, now, false);
			if (!rc) {
				replay_tick(origin);
				rc = failed;
				LOG_INF("Replay dir=%d duration=%u ms segments=%d rc=%d",
					reverse, trace[count - 1].end_ms, count, rc);
			}
		}
	} else if (!strcmp(op, "renew")) {
		if (playing && replay_session == value) {
			deadline = now + 1500;
		} else {
			rc = -EACCES;
		}
	} else if (!strcmp(op, "dir")) {
		if (target || gpio_pin_get_dt(&run) != 0 || value < 0 || value > 2) {
			rc = -EBUSY;
		} else {
			reverse = value == 2 ? !reverse : value;
			atomic_set(&direction_flash, 15);
		}
	} else if (value < 1 || value > 100) {
		rc = -EINVAL;
	} else if (!strcmp(op, "start") && !target) {
		rc = gpio_pin_get_dt(&run) || now < coast_until ? -EBUSY :
		     !qualified(now) ? -EAGAIN :
		     start_locked(value, now, false);
	} else if (!strcmp(op, "keep") && target && !physical && !playing) {
		capture(now);
		target = value;
		deadline = now + 1500;
	} else {
		rc = -EACCES;
	}
	k_mutex_unlock(&lock);
	return rc;
}

/* KEY gestures are local only. Each hold can start at most once. */
static void debug_action(int clicks)
{
	k_mutex_lock(&lock, K_FOREVER);
	int64_t now = k_uptime_get();
	if (!reserved && !target && now >= inhibit_until) {
		if (clicks == 3 && debug_mode) {
			stop_locked(0);
			debug_mode = false;
		} else if (ready && gpio_pin_get_dt(&run) == 0) {
			if (clicks == 3) {
				disarm();
				debug_mode = true;
			} else if (debug_mode && clicks == 2) {
				reverse = !reverse;
			} else if (debug_mode && clicks == 0 && !brake_until &&
				   now >= coast_until && qualified(now) &&
				   gpio_pin_get_dt(&key) == 1) {
				jogging = start_locked(50, now, false) == 0;
			}
		}
	}
	k_mutex_unlock(&lock);
}

static void monitor(void *a, void *b, void *c)
{
	k_mutex_lock(&lock, K_FOREVER);
	bool button_ok = gpio_is_ready_dt(&key) && !gpio_pin_configure_dt(&key, GPIO_INPUT);
	ready = gpio_is_ready_dt(&awake) && !gpio_pin_configure_dt(&awake, GPIO_OUTPUT_INACTIVE)
		&& gpio_is_ready_dt(&run) && !gpio_pin_configure_dt(&run, GPIO_INPUT)
		&& pwm_is_ready_dt(&back) && !pwm_set_pulse_dt(&back, 0)
		&& gpio_is_ready_dt(&fault) && !gpio_pin_configure_dt(&fault, GPIO_INPUT)
		&& pwm_is_ready_dt(&drive) && !pwm_set_pulse_dt(&drive, 0) && button_ok;
	bool boot_run = ready && gpio_pin_get_dt(&run) == 1 && gpio_pin_get_dt(&key) == 0;
	restore_drive(load_drive());
	int start = 0;
	int config = read_pair(GUARD_FILE, &start);
	if (guard_valid(config) && (!start || valid_start(config, start))) {
		configure_guard(config, start);
	}
	int voltage = read_pair(VOLT_FILE, NULL);
	if (voltage_valid(voltage)) {
		desired_mv = voltage / 10;
		resume_enabled = voltage % 10;
	}
	boot_pending = boot_run && resume_enabled && desired_mv && limit_mv;
	k_mutex_unlock(&lock);
	int held = 0, gap = 0, clicks = 0;
	bool consumed = true;
	for (;;) {
		int down = button_ok ? gpio_pin_get_dt(&key) : 0;
		k_mutex_lock(&lock, K_FOREVER);
		if (down < 0 || (down && target)) {
			consumed = true;
			gap = 0;
		}
		tick(k_uptime_get());
		poll_run(down);
		bool debug = debug_mode;
		bool busy = reserved || target || k_uptime_get() < inhibit_until;
		if (atomic_clear(&key_consumed)) {
			consumed = true;
			gap = 0;
		}
		k_mutex_unlock(&lock);
		if (busy) {
			if (down) {
				consumed = true;
			}
			gap = 0;
		}
		if (!gap) {
			clicks = 0;
		}
		if (down > 0) {
			if (held < 201) {
				held++;
			}
			if (held == (debug ? 60 : 200) && !consumed && !busy) {
				consumed = true;
				gap = 0;
				if (debug) {
					/* A held second/third click must never turn a
					 * direction or exit gesture into a motor start. */
					if (!clicks) {
						debug_action(0);
					}
				} else {
					radio_toggle();
				}
			}
		} else if (held) {
			if (!consumed && !busy && held >= 4) {
				if (++clicks == 3) {
					gap = 0;
					debug_action(3);
				} else {
					gap = 35;
				}
			}
			held = 0;
			consumed = false;
		} else {
			consumed = false;
			if (gap && !--gap) {
				if (debug) {
					debug_action(clicks);
				} else if (clicks == 2) {
					debug_audio(-1);
				} else {
					atomic_set(&feedback, 18);
				}
			}
		}
		k_msleep(10);
	}
}
K_THREAD_DEFINE(drv_monitor, 2560, monitor, NULL, NULL, NULL, 2, 0, 0);
