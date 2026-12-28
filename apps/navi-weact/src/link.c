/* SPDX-License-Identifier: Apache-2.0 */
#include "control.h"
#include "places.h"
#include "place_led.h"
#include "motor.h"
#include <zephyr/app_version.h>
#include <zephyr/net/dhcpv4_server.h>
#include <zephyr/net/wifi_mgmt.h>
#include <zephyr/net/socket.h>
#include <zephyr/shell/shell.h>
#include <zephyr/random/random.h>
#include <zephyr/logging/log.h>
#include <stdlib.h>
#include <string.h>

LOG_MODULE_REGISTER(navi_link, LOG_LEVEL_INF);

#define FILE_PSK PLACES_MOUNT "/ap.key"
#define TMP_PSK PLACES_MOUNT "/ap.tmp"
#define HOST "192.168.47.1"

enum radio_action {
	RADIO_OFF,
	RADIO_ON,
	RADIO_TOGGLE,
};

struct radio_request {
	uint8_t action;
	bool reply;
};

K_MSGQ_DEFINE(radio_jobs, sizeof(struct radio_request), 4, 4);
K_SEM_DEFINE(radio_reply_sem, 0, 1);
K_MUTEX_DEFINE(radio_command_lock);
static atomic_t active;
static atomic_t reply_result;
atomic_t radio_error;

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

#define PSK_MIN_LEN 8
#define PSK_MAX_LEN 63

static int passphrase_valid(const uint8_t *key, size_t length)
{
	if (length < PSK_MIN_LEN || length > PSK_MAX_LEN) {
		return -EINVAL;
	}
	for (size_t i = 0; i < length; i++) {
		if (key[i] < 0x20 || key[i] > 0x7e) {
			return -EINVAL;
		}
	}
	return 0;
}

/* Existing 24-character hex keys are valid WPA2 passphrases too. */
static int password_read(char *key, size_t size)
{
	if (size <= PSK_MAX_LEN) {
		return -ENOSPC;
	}
	struct fs_file_t f;
	fs_file_t_init(&f);
	int rc = fs_open(&f, FILE_PSK, FS_O_READ);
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

static int hex_nibble(char c)
{
	if (c >= '0' && c <= '9') {
		return c - '0';
	}
	if (c >= 'a' && c <= 'f') {
		return c - 'a' + 10;
	}
	if (c >= 'A' && c <= 'F') {
		return c - 'A' + 10;
	}
	return -1;
}

static int passphrase_decode(const char *hex, char *key, size_t size)
{
	size_t digits = strlen(hex);
	if ((digits & 1) || digits / 2 < PSK_MIN_LEN ||
	    digits / 2 > PSK_MAX_LEN || digits / 2 >= size) {
		return -EINVAL;
	}
	size_t length = digits / 2;
	for (size_t i = 0; i < length; i++) {
		int high = hex_nibble(hex[i * 2]);
		int low = hex_nibble(hex[i * 2 + 1]);
		if (high < 0 || low < 0) {
			return -EINVAL;
		}
		key[i] = (char)((high << 4) | low);
	}
	key[length] = 0;
	int rc = passphrase_valid((const uint8_t *)key, length);
	return rc ? rc : (int)length;
}

static int setup_ap(bool enable)
{
	char key[PSK_MAX_LEN + 1] = {0};
	struct net_if *iface = net_if_get_default();
	if (!iface) {
		return -ENODEV;
	}
	if (!enable) {
		int rc = net_mgmt(NET_REQUEST_WIFI_AP_DISABLE, iface, NULL, 0);
		if (!rc) {
			atomic_clear(&active);
			net_dhcpv4_server_stop(iface);
		}
		return rc;
	}
	int key_length = password_read(key, sizeof(key));
	if (key_length < 0) {
		return key_length;
	}
	static bool assigned;
	struct net_in_addr addr, mask;
	net_addr_pton(NET_AF_INET, HOST, &addr);
	net_addr_pton(NET_AF_INET, "255.255.255.0", &mask);
	if (!assigned) {
		if (!net_if_ipv4_addr_add(iface, &addr, NET_ADDR_MANUAL, 0) ||
		    !net_if_ipv4_set_netmask_by_addr(iface, &addr, &mask)) {
			return -EIO;
		}
		assigned = true;
	}
	struct wifi_connect_req_params ap = {
		.ssid = (const uint8_t *)"NAVI-S3", .ssid_length = 7,
		.psk = (const uint8_t *)key, .psk_length = key_length,
		.security = WIFI_SECURITY_TYPE_PSK, .channel = 6,
		.band = WIFI_FREQ_BAND_2_4_GHZ,
	};
	int rc = net_mgmt(NET_REQUEST_WIFI_AP_ENABLE, iface, &ap, sizeof(ap));
	if (rc) {
		return rc;
	}
	/* Bring the radio up before attaching the DHCP socket service. */
	addr.s4_addr[3] = 10;
	rc = net_dhcpv4_server_start(iface, &addr);
	if (rc) {
		(void)net_mgmt(NET_REQUEST_WIFI_AP_DISABLE, iface, NULL, 0);
		return rc;
	}
	atomic_set(&active, 1);
	return 0;
}

/* A short idle KEY press permits one remote admin command for 15 seconds. */
static atomic_t admin_grant;
void radio_authorize(void)
{
	if (radio_active()) {
		atomic_set(&admin_grant, k_uptime_get_32() | 1U);
	}
}

static bool admin_allowed(void)
{
	uint32_t stamp = atomic_clear(&admin_grant);
	return stamp && ((k_uptime_get_32() | 1U) - stamp) < 15000U;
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
	atomic_clear(&admin_grant);
	int rc = setup_ap(enable);
	atomic_set(&radio_error, rc);
	motor_release_update();
	LOG_INF("Radio %s result %d", enable ? "on" : "off", rc);
	return rc;
}

/* USB/USB-shell entry. The AP server thread owns all radio transitions. */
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

/* Every wireless start needs a fresh, short-lived challenge from status.
 * Retransmitted keep packets can never restart a stopped motor. */
static uint32_t challenge;
static uint32_t challenge_peer, replay_peer;
static int64_t expires;
/* Only the AP thread sets this flag and completes the reserved shutdown. */
static bool pending_off;
static int dispatch(char *op, char *arg, uint32_t peer, char *out, size_t size)
{
	bool wifi = peer != 0;
	int rc = -EINVAL;
	char *end;
	long value = strtol(arg, &end, 10);
	bool valid = end != arg && !*end && value >= 0 && value <= 1000;
	if (!strcmp(op, "status")) {
		rc = 0;
		if (wifi) {
			challenge_peer = peer;
			challenge = sys_rand32_get();
			expires = k_uptime_get() + 1000;
		}
	} else if (!strcmp(op, "stop")) {
		if (wifi) {
			challenge = 0;
		}
		rc = motor_cmd(op, 0);
	} else if (!strcmp(op, "replay") || !strcmp(op, "renew")) {
		if (!wifi && !*arg) {
			rc = motor_cmd(op, 0);
		} else if (wifi && radio_active() && *arg && strlen(arg) <= 8 &&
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
	} else if (!strcmp(op, "radio")) {
		if (wifi) {
			if (strcmp(arg, "off") || !admin_allowed()) {
				rc = -EACCES;
			} else if (!motor_reserve_update()) {
				rc = -EBUSY;
			} else {
				pending_off = true;
				rc = 0;
			}
		} else if (!strcmp(arg, "on")) {
			rc = radio_command(RADIO_ON);
		} else if (!strcmp(arg, "off")) {
			rc = radio_command(RADIO_OFF);
		}
	} else if (!wifi && !strcmp(op, "pair") && strlen(arg) == 24 &&
		   strspn(arg, "0123456789abcdef") == 24) {
		if (radio_active() || !motor_reserve_update()) {
			rc = -EBUSY;
		} else {
			rc = password_write(arg, 24);
			motor_release_update();
			if (!rc) {
				atomic_clear(&radio_error);
			}
		}
	} else if (!strcmp(op, "pairhex")) {
		char key[PSK_MAX_LEN + 1];
		int length = passphrase_decode(arg, key, sizeof(key));
		if (length < 0) {
			rc = length;
		} else if (wifi && !admin_allowed()) {
			rc = -EACCES;
		} else if ((!wifi && radio_active()) || !motor_reserve_update()) {
			rc = -EBUSY;
		} else {
			rc = password_write(key, (size_t)length);
			motor_release_update();
			if (!rc) {
				atomic_clear(&radio_error);
			}
		}
	} else if (valid && !strcmp(op, "volume")) {
		rc = debug_audio(value);
	} else if (valid && !strcmp(op, "shunt")) {
		rc = ina_shunt(value);
	} else if (valid && value <= 1 && !strcmp(op, "dir")) {
		rc = motor_cmd(op, value);
	} else if (!strcmp(op, "led")) {
		rc = place_led_command(arg);
	} else if (!strcmp(op, "guard") && end != arg && !*end && value > 0 && value <= 10800600) {
		rc = guard_save(value);
	} else if (valid && !strcmp(op, "preset")) {
		rc = motor_save(value);
	} else if (valid && !strcmp(op, "keep")) {
		rc = motor_cmd(op, value);
	} else if (value >= 1 && value <= 100 && !strcmp(op, "start")) {
		if (!wifi && valid) {
			rc = motor_cmd(op, value);
		} else if (wifi && peer == challenge_peer && *end == ',' && challenge && k_uptime_get() < expires) {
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
	int threshold, duration, elapsed;
	int guard = guard_status(&threshold, &duration, &elapsed);
	int ticks, percent, on;
	int led_rc = place_led_status(&ticks, &percent, &on);
	snprintk(out, size, "L %d %d %d %d D %d P 1 V %d %d %d %d M %d %d %d %d S3 %s %d %d %d %d %d %d %d %d %d %d %d %d %d %x END",
		 ticks, percent, on, led_rc, motor_debug(), threshold, duration, elapsed, guard, dir, saved, speed, local, APP_VERSION_STRING, rc, target, duty, fault, r.error,
		 r.mv, r.ma, r.mw, r.alert, r.shunt, debug_audio(-2),
		 radio_active(), (int)atomic_get(&radio_error), wifi && peer == challenge_peer ? challenge : 0);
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
		       "status/led ticks,percent|test|off/guard/dir/preset/start/keep/replay/renew/stop/tone/volume/shunt/pair/pairhex/radio on|off",
		       command, 2, 1);

static void server(void *a, void *b, void *c)
{
	struct net_sockaddr_in local = {
		.sin_family = NET_AF_INET, .sin_port = net_htons(8833),
	};
	int fd = -1;
	for (;;) {
		struct radio_request request;
		if (!k_msgq_get(&radio_jobs, &request, K_MSEC(150))) {
			int rc = apply_radio(request.action);
			if (request.reply) {
				atomic_set(&reply_result, rc);
				k_sem_give(&radio_reply_sem);
			}
			if (!radio_active() && fd >= 0) {
				zsock_close(fd);
				fd = -1;
			}
		}
		if (!radio_active()) {
			continue;
		}
		if (fd < 0) {
			fd = zsock_socket(NET_AF_INET, NET_SOCK_DGRAM, NET_IPPROTO_UDP);
			if (fd < 0 || zsock_bind(fd, (void *)&local, sizeof(local))) {
				atomic_set(&radio_error, -errno);
				if (fd >= 0) {
					zsock_close(fd);
					fd = -1;
				}
				k_msleep(500);
				continue;
			}
			atomic_clear(&radio_error);
		}
		struct zsock_pollfd poll = { .fd = fd, .events = ZSOCK_POLLIN };
		if (zsock_poll(&poll, 1, 150) <= 0) {
			continue;
		}
		struct net_sockaddr_in peer;
		net_socklen_t len = sizeof(peer);
		char buf[144], out[256];
		int n = zsock_recvfrom(fd, buf, sizeof(buf), 0, (void *)&peer, &len);
		if (n <= 0 || n >= sizeof(buf)) {
			continue;
		}
		if (memchr(buf, 0, n)) {
			continue;
		}
		buf[n] = 0;
		char *arg = strchr(buf, ' ');
		if (arg) {
			*arg++ = 0;
		}
		/* Clients use ephemeral UDP ports. Bind replay to IPv4 + session. */
		uint32_t source;
		memcpy(&source, &peer.sin_addr, sizeof(source));
		if (!source) {
			continue;
		}
		dispatch(buf, arg ? arg : "", source, out, sizeof(out));
		zsock_sendto(fd, out, strlen(out), 0, (void *)&peer, len);
		if (pending_off) {
			pending_off = false;
			k_msleep(150);
			int rc = setup_ap(false);
			atomic_set(&radio_error, rc);
			if (!rc) {
				zsock_close(fd);
				fd = -1;
			}
			motor_release_update();
		}
	}
}
K_THREAD_DEFINE(ap_server, 4608, server, NULL, NULL, NULL, 7, 0, 0);
