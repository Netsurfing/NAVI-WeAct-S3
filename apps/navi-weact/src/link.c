/* SPDX-License-Identifier: Apache-2.0 */
#include "control.h"
#include "places.h"
#include "place_led.h"
#include "motor.h"
#include <zephyr/app_version.h>
#include <zephyr/settings/settings.h>
#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/gatt.h>
#include <zephyr/bluetooth/hci.h>
#include <zephyr/shell/shell.h>
#include <zephyr/random/random.h>
#include <zephyr/logging/log.h>
#include <stdlib.h>
#include <string.h>

LOG_MODULE_REGISTER(navi_link, LOG_LEVEL_INF);

#define FILE_PSK PLACES_MOUNT "/ble.pin"
#define TMP_PSK PLACES_MOUNT "/ble.tmp"

enum radio_action {
	RADIO_OFF,
	RADIO_ON,
	RADIO_TOGGLE,
	RADIO_RESTART,
	RADIO_FINISH_OFF,
};

struct radio_request {
	uint8_t action;
	bool reply;
};

K_MSGQ_DEFINE(radio_jobs, sizeof(struct radio_request), 4, 4);
K_SEM_DEFINE(radio_reply_sem, 0, 1);
K_MUTEX_DEFINE(radio_command_lock);
static atomic_t active;
static atomic_t persist_off;
#define OFF_MARKER PLACES_MOUNT "/ble.off"

static int load_radio_policy(void)
{
	struct fs_dirent entry;
	int rc = places_mounted() ? fs_stat(OFF_MARKER, &entry) : -EIO;
	atomic_set(&persist_off, rc != -ENOENT);
	return rc == -ENOENT ? 0 : rc;
}

static int save_radio_policy(bool off)
{
	int rc;
	if (!places_mounted()) {
		return -EIO;
	}
	if (off) {
		struct fs_file_t file;
		fs_file_t_init(&file);
		rc = fs_open(&file, OFF_MARKER, FS_O_CREATE | FS_O_WRITE);
		if (!rc) {
			rc = fs_close(&file);
		}
	} else {
		rc = fs_unlink(OFF_MARKER);
		if (rc == -ENOENT) {
			rc = 0;
		}
	}
	if (!rc) {
		atomic_set(&persist_off, off);
	}
	return rc;
}
static atomic_t booting = ATOMIC_INIT(1);
static atomic_t reply_result;
atomic_t radio_error, radio_flash;

bool radio_active(void) { return atomic_get(&active); }

void radio_toggle(void)
{
	struct radio_request request = {
		.action = RADIO_TOGGLE,
		.reply = false,
	};

	if (k_msgq_put(&radio_jobs, &request, K_NO_WAIT)) {
		LOG_WRN("Radio request queue full; KEY ignored");
	}
}

#define PSK_MIN_LEN 6
#define PSK_MAX_LEN 6

static int passphrase_valid(const uint8_t *key, size_t length)
{
	if (length < PSK_MIN_LEN || length > PSK_MAX_LEN) {
		return -EINVAL;
	}
	for (size_t i = 0; i < length; i++) {
		if (key[i] < 0x30 || key[i] > 0x39) {
			return -EINVAL;
		}
	}
	return 0;
}

/* Only a missing PIN on a mounted volume selects the factory code.
 * Never silently replace a damaged or unreadable custom PIN. */
static int pin_open_result(int rc, bool mounted, char *key)
{
	if (rc == -ENOENT && mounted) {
		memcpy(key, "000000", 7);
		return 6;
	}
	return rc;
}

static int password_read(char *key, size_t size)
{
	if (size <= PSK_MAX_LEN) {
		return -ENOSPC;
	}
	struct fs_file_t f;
	fs_file_t_init(&f);
	int rc = pin_open_result(fs_open(&f, FILE_PSK, FS_O_READ), places_mounted(), key);
	if (rc) {
		return rc;
	}
	ssize_t n = fs_read(&f, key, PSK_MAX_LEN + 1);
	rc = fs_close(&f);
	if (rc) {
		return rc;
	}
	if (n < 0) {
		return n;
	}
	rc = passphrase_valid((const uint8_t *)key, (size_t)n);
	if (rc) {
		return rc;
	}
	key[n] = 0;
	return (int)n;
}

static int password_write(const char *key, size_t length)
{
	int rc = passphrase_valid((const uint8_t *)key, length);
	if (rc) {
		return rc;
	}
	struct fs_file_t f;
	fs_file_t_init(&f);
	rc = fs_open(&f, TMP_PSK, FS_O_CREATE | FS_O_TRUNC | FS_O_WRITE);
	if (rc) {
		return rc;
	}
	ssize_t n = fs_write(&f, key, length);
	int close_rc = fs_close(&f);
	if (n < 0) {
		return n;
	}
	if (close_rc) {
		return close_rc;
	}
	if (n != (ssize_t)length) {
		return -EIO;
	}
	return fs_rename(TMP_PSK, FILE_PSK);
}

static uint32_t passkey;
static atomic_t connected;
static atomic_t generation;
static bool initialized;
static struct bt_conn *current;
static K_MUTEX_DEFINE(conn_lock);
static char answer[256];
static uint32_t challenge, challenge_peer, replay_peer;
static int64_t expires;
static int dispatch(char *op, char *arg, uint32_t peer, char *out, size_t size);

static uint32_t pairing_code(struct bt_conn *conn)
{
	return passkey;
}

static enum bt_security_err pairing_allowed(struct bt_conn *conn,
					    const struct bt_conn_pairing_feat *const feat)
{
	int duty, fault;
	return radio_active() && !motor_status(&duty, &fault) ?
		BT_SECURITY_ERR_SUCCESS : BT_SECURITY_ERR_PAIR_NOT_ALLOWED;
}

static struct bt_conn_auth_cb auth = {
	.pairing_accept = pairing_allowed,
	.app_passkey = pairing_code,
};

static ssize_t ble_write(struct bt_conn *conn, const struct bt_gatt_attr *attr,
			 const void *data, uint16_t len, uint16_t offset, uint8_t flags)
{
	char buf[48];
	if (!radio_active() || !atomic_get(&connected) || offset || !len ||
	    len >= sizeof(buf) || memchr(data, 0, len)) {
		return BT_GATT_ERR(BT_ATT_ERR_VALUE_NOT_ALLOWED);
	}
	memcpy(buf, data, len);
	buf[len] = 0;
	char *arg = strchr(buf, ' ');
	if (arg) {
		*arg++ = 0;
	}
	dispatch(buf, arg ? arg : "", atomic_get(&generation), answer, sizeof(answer));
	return len;
}

static ssize_t ble_read(struct bt_conn *conn, const struct bt_gatt_attr *attr,
			void *buf, uint16_t len, uint16_t offset)
{
	return bt_gatt_attr_read(conn, attr, buf, len, offset, answer, strlen(answer));
}

#define NAVI_UUID(id) BT_UUID_DECLARE_128(BT_UUID_128_ENCODE(id, 0xc367, 0x4aba, 0x9241, 0x12777ab9d301))
BT_GATT_SERVICE_DEFINE(navi_service,
	BT_GATT_PRIMARY_SERVICE(NAVI_UUID(0x60ef0001)),
	BT_GATT_CHARACTERISTIC(NAVI_UUID(0x60ef0002),
		BT_GATT_CHRC_READ | BT_GATT_CHRC_WRITE,
		BT_GATT_PERM_READ_AUTHEN | BT_GATT_PERM_WRITE_AUTHEN,
		ble_read, ble_write, NULL)
);

static const struct bt_data ad[] = {
	BT_DATA_BYTES(BT_DATA_FLAGS, BT_LE_AD_GENERAL | BT_LE_AD_NO_BREDR),
	BT_DATA_BYTES(BT_DATA_UUID128_ALL,
		BT_UUID_128_ENCODE(0x60ef0001, 0xc367, 0x4aba, 0x9241, 0x12777ab9d301)),
	BT_DATA(BT_DATA_NAME_COMPLETE, CONFIG_BT_DEVICE_NAME, sizeof(CONFIG_BT_DEVICE_NAME)-1),
};

static int advertise(void)
{
	return bt_le_adv_start(BT_LE_ADV_PARAM(BT_LE_ADV_OPT_CONN, 320, 480, NULL),
			       ad, ARRAY_SIZE(ad), NULL, 0);
}

static void on_connect(struct bt_conn *conn, uint8_t err)
{
	if (err) {
		return;
	}
	k_mutex_lock(&conn_lock, K_FOREVER);
	if (!radio_active()) {
		k_mutex_unlock(&conn_lock);
		bt_conn_disconnect(conn, BT_HCI_ERR_REMOTE_USER_TERM_CONN);
		return;
	}
	current = bt_conn_ref(conn);
	strcpy(answer, "NAVI-S3");
	atomic_inc(&generation);
	atomic_set(&connected, 1);
	k_mutex_unlock(&conn_lock);
	/* The central starts pairing, avoiding two simultaneous requests.
	 * Control and SMP still require an authenticated SC connection. */
	LOG_INF("BLE connected");
}

static void security_changed(struct bt_conn *conn, bt_security_t level, enum bt_security_err err)
{
	LOG_INF("BLE security level=%d error=%d", level, err);
}

static void on_disconnect(struct bt_conn *conn, uint8_t reason)
{
	LOG_INF("BLE disconnected reason=0x%02x", reason);
	k_mutex_lock(&conn_lock, K_FOREVER);
	if (current == conn) {
		atomic_clear(&connected);
		bt_conn_unref(current);
		current = NULL;
	}
	k_mutex_unlock(&conn_lock);
}

static void recycled(void)
{
	struct radio_request request = {.action = RADIO_RESTART};
	k_msgq_put(&radio_jobs, &request, K_NO_WAIT);
}

BT_CONN_CB_DEFINE(navi_connections) = {
	.connected = on_connect,
	.security_changed = security_changed,
	.disconnected = on_disconnect,
	.recycled = recycled,
};

static int init_ble(void)
{
	static bool enabled, registered;
	int rc;
	if (!enabled) {
		rc = bt_enable(NULL);
		if (rc) {
			return rc;
		}
		enabled = true;
	}
	if (!registered) {
		rc = bt_conn_auth_cb_register(&auth);
		if (rc) {
			return rc;
		}
		registered = true;
	}
	if (!initialized) {
		rc = settings_load_subtree("bt");
		if (rc) {
			return rc;
		}
		initialized = true;
	}
	return 0;
}

static int replace_pin(const char *arg)
{
	size_t len = strlen(arg);
	int rc = passphrase_valid((const uint8_t *)arg, len);
	if (rc || atomic_get(&connected)) {
		return rc ? rc : -EBUSY;
	}
	rc = init_ble();
	if (!rc) {
		rc = bt_unpair(BT_ID_DEFAULT, BT_ADDR_LE_ANY);
	}
	return rc ? rc : password_write(arg, len);
}

static int setup_ble(bool enable)
{
	if (!enable) {
		atomic_clear(&active);
		k_mutex_lock(&conn_lock, K_FOREVER);
		struct bt_conn *conn = current ? bt_conn_ref(current) : NULL;
		k_mutex_unlock(&conn_lock);
		if (conn) {
			bt_conn_disconnect(conn, BT_HCI_ERR_REMOTE_USER_TERM_CONN);
			bt_conn_unref(conn);
		}
		return bt_le_adv_stop();
	}
	char pin[7];
	int rc = password_read(pin, sizeof(pin));
	if (rc < 0) {
		return rc;
	}
	passkey = strtoul(pin, NULL, 10);
	rc = init_ble();
	if (rc) {
		return rc;
	}
	atomic_set(&active, 1);
	rc = advertise();
	if (rc) {
		atomic_clear(&active);
	}
	return rc;
}

static int apply_radio(enum radio_action action)
{
	bool enable = action == RADIO_TOGGLE ? !radio_active() : action == RADIO_ON;

	if (enable == radio_active()) {
		return 0;
	}
	if (!motor_reserve_update()) {
		LOG_WRN("Radio %s rejected: motor active or update in progress",
			enable ? "on" : "off");
		return -EBUSY;
	}
	int rc = setup_ble(enable);
	atomic_set(&radio_error, rc);
	motor_release_update();
	LOG_INF("Radio %s result %d", enable ? "on" : "off", rc);
	return rc;
}

/* Keep the motor reserved until the response has been read and the
 * radio thread disconnects the central. Never wait for BT from GATT. */
static int radio_policy(const char *arg)
{
	bool disable = !strcmp(arg, "disable");
	bool restore = !strcmp(arg, "auto");
	if (!disable && !restore && strcmp(arg, "off")) {
		return -EINVAL;
	}
	if (atomic_get(&booting) || !motor_reserve_update()) {
		return -EBUSY;
	}
	int rc = (disable || restore) ? save_radio_policy(disable) : 0;
	if (!rc && !restore && radio_active()) {
		struct radio_request request = {.action = RADIO_FINISH_OFF};
		rc = k_msgq_put(&radio_jobs, &request, K_NO_WAIT);
		if (!rc) {
			return 0;
		}
	}
	motor_release_update();
	return rc;
}

/* USB/USB-shell entry. The BLE control thread owns all radio transitions. */
static int radio_command(enum radio_action action)
{
	struct radio_request request = {
		.action = action,
		.reply = true,
	};
	int rc;

	k_mutex_lock(&radio_command_lock, K_FOREVER);
	k_sem_reset(&radio_reply_sem);
	rc = k_msgq_put(&radio_jobs, &request, K_MSEC(100));
	if (!rc) {
		rc = k_sem_take(&radio_reply_sem, K_MSEC(5000));
		if (!rc) {
			rc = (int)atomic_get(&reply_result);
		} else {
			rc = -ETIMEDOUT;
		}
	}
	k_mutex_unlock(&radio_command_lock);
	return rc;
}

static int dispatch(char *op, char *arg, uint32_t peer, char *out, size_t size)
{
	bool wireless = peer != 0;
	int rc = -EINVAL;
	char *end;
	long value = strtol(arg, &end, 10);
	bool valid = end != arg && !*end && value >= 0 && value <= 1000;
	if (!strcmp(op, "status")) {
		rc = 0;
		if (wireless) {
			challenge_peer = peer;
			challenge = sys_rand32_get();
			expires = k_uptime_get() + 1000;
		}
	} else if (!strcmp(op, "stop")) {
		if (wireless) {
			challenge = 0;
		}
		rc = motor_cmd(op, 0);
	} else if (!strcmp(op, "replay") || !strcmp(op, "renew")) {
		if (!wireless && !*arg) {
			rc = motor_cmd(op, 0);
		} else if (wireless && radio_active() && *arg && strlen(arg) <= 8 &&
			   strspn(arg, "0123456789abcdefABCDEF") == strlen(arg)) {
			uint32_t token = strtoul(arg, NULL, 16);
			rc = -EACCES;
			if (!strcmp(op, "replay")) {
				if (token && token == challenge && peer == challenge_peer &&
				    k_uptime_get() < expires) {
					challenge = 0;
					rc = motor_cmd(op, (int)token);
					if (!rc) {
						replay_peer = peer;
					}
				}
			} else if (token && peer == replay_peer) {
				rc = motor_cmd(op, (int)token);
			}
		}
	} else if (!strcmp(op, "tone")) {
		rc = debug_audio(-1);
	} else if (!strcmp(op, "radio") &&
		   (wireless || !strcmp(arg, "auto") || !strcmp(arg, "disable"))) {
		rc = radio_policy(arg);
	} else if (!wireless && !strcmp(op, "radio")) {
		if (!strcmp(arg, "on")) {
			rc = radio_command(RADIO_ON);
		} else if (!strcmp(arg, "off")) {
			rc = radio_command(RADIO_OFF);
		}
	} else if (!wireless && !strcmp(op, "pin")) {
		if (atomic_get(&booting) || radio_active() || !motor_reserve_update()) {
			rc = -EBUSY;
		} else {
			rc = replace_pin(arg);
			motor_release_update();
			if (!rc) {
				atomic_clear(&radio_error);
			}
		}
	} else if (!strcmp(op, "volts") && end != arg && !*end && value >= 0 && value <= 108001) {
		rc = voltage_save(value);
	} else if (valid && !strcmp(op, "volume")) {
		rc = debug_audio(value);
	} else if (valid && !strcmp(op, "shunt")) {
		rc = ina_shunt(value);
	} else if (valid && value <= 1 && !strcmp(op, "dir")) {
		rc = motor_cmd(op, value);
	} else if (!strcmp(op, "led")) {
		rc = place_led_command(arg);
	} else if (!strcmp(op, "levels") && strlen(arg) == 13 &&
		   strspn(arg, "0123456789") == 13) {
		/* Five digits per voltage (mV), three for tenths of a second. */
		int ticks = atoi(arg + 10);
		char field[6] = {0};
		memcpy(field, arg + 5, 5);
		int start = atoi(field);
		memcpy(field, arg, 5);
		int protect = atoi(field);
		if (start && ticks) {
			rc = guard_save(protect * 1000 + ticks, start);
		}
	} else if (!strcmp(op, "guard") && end != arg && !*end && value > 0 && value <= 10800600) {
		rc = guard_save(value, 0);
	} else if (valid && !strcmp(op, "preset")) {
		rc = motor_save(value);
	} else if (valid && !strcmp(op, "keep")) {
		rc = motor_cmd(op, value);
	} else if (value >= 1 && value <= 100 && !strcmp(op, "start")) {
		if (!wireless && valid) {
			rc = motor_cmd(op, value);
		} else if (wireless && peer == challenge_peer && *end == ',' && challenge && k_uptime_get() < expires) {
			uint32_t nonce = strtoul(end + 1, &end, 16);
			if (!*end && nonce == challenge) {
				challenge = 0;
				rc = motor_cmd(op, value);
			}
		}
	}
	int duty, fault;
	int target = motor_status(&duty, &fault);
	struct reading r = ina_reading();
	int saved, speed, local;
	int dir = motor_settings(&saved, &speed, &local);
	int threshold, start_mv, duration, elapsed;
	bool resuming;
	int guard = guard_status(&threshold, &start_mv, &duration, &elapsed, &resuming);
	int ticks, percent, on;
	int led_rc = place_led_status(&ticks, &percent, &on);
	snprintk(out, size, "T %d R %d B %d E %d L %d %d %d %d D %d P 1 V %d %d %d %d M %d %d %d %d S3 %s %d %d %d %d %d %d %d %d %d %d %d %d %d %x END",
		 start_mv, resuming, !atomic_get(&persist_off), voltage_setting(), ticks, percent, on, led_rc, motor_debug(), threshold, duration, elapsed, guard, dir, saved, speed, local, APP_VERSION_STRING, rc, target, duty, fault, r.error,
		 r.mv, r.ma, r.mw, r.alert, r.shunt, debug_audio(-2),
		 radio_active(), (int)atomic_get(&radio_error), wireless && peer == challenge_peer ? challenge : 0);
	return rc;
}

static int command(const struct shell *sh, size_t argc, char **argv)
{
	char out[256];
	int rc = dispatch(argv[1], argc > 2 ? argv[2] : "", 0, out, sizeof(out));
	shell_print(sh, "%s", out);
	return rc;
}
SHELL_CMD_ARG_REGISTER(s3, NULL,
		       "status/led ticks,percent|test|off/guard/levels/dir/preset/start/keep/replay/renew/stop/tone/volume/shunt/volts/pin/radio on|off|disable|auto",
		       command, 2, 1);

static void server(void *a, void *b, void *c)
{
	struct radio_request request;
	/* Let RUN initialize first. Reserving the motor here would
	 * disarm a held switch or reject BLE when the vehicle resumes. */
	k_msleep(550);
	int startup_rc = load_radio_policy();
	if (!startup_rc && !atomic_get(&persist_off)) {
		startup_rc = setup_ble(true);
	}
	atomic_set(&radio_error, startup_rc);
	atomic_clear(&booting);
	LOG_INF("BLE startup result %d", startup_rc);
	for (;;) {
		k_msgq_get(&radio_jobs, &request, K_FOREVER);
		if (request.action == RADIO_FINISH_OFF) {
			k_msleep(1000);
			atomic_set(&radio_error, setup_ble(false));
			motor_release_update();
			continue;
		}
		if (request.action == RADIO_RESTART) {
			if (radio_active() && !atomic_get(&connected)) {
				int rc = advertise();
				if (rc && rc != -EALREADY) {
					atomic_set(&radio_error, rc);
					atomic_clear(&active);
				}
			}
			continue;
		}
		int rc = apply_radio(request.action);
		if (request.action == RADIO_TOGGLE && !rc) {
			atomic_set(&radio_flash, 18);
		}
		if (request.reply) {
			atomic_set(&reply_result, rc);
			k_sem_give(&radio_reply_sem);
		}
	}
}

K_THREAD_DEFINE(ble_server, 6144, server, NULL, NULL, NULL, 7, 0, 0);
