/* SPDX-License-Identifier: Apache-2.0 */
#include "control.h"
#include <zephyr/drivers/i2c.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/sys/byteorder.h>

static const struct device *bus = DEVICE_DT_GET(DT_NODELABEL(i2c0));
static const struct gpio_dt_spec alert = GPIO_DT_SPEC_GET(DT_PATH(zephyr_user), alert_gpios);
static K_MUTEX_DEFINE(samples);
#define DEFAULT_SHUNT_MOHM 100
static struct reading latest = { .error = -ENODEV, .shunt = DEFAULT_SHUNT_MOHM };
static atomic_t resistance = ATOMIC_INIT(DEFAULT_SHUNT_MOHM);

#define INA226_ADDR_FIRST 0x40
#define INA226_ADDR_LAST  0x4f
#define INA226_MANUFACTURER 0x5449
#define INA226_DEVICE_ID 0x226

int ina_shunt(int mohm)
{
	if (mohm < 1 || mohm > 1000) {
		return -EINVAL;
	}
	atomic_set(&resistance, mohm);
	return 0;
}

struct reading ina_reading(void)
{
	k_mutex_lock(&samples, K_FOREVER);
	struct reading copy = latest;
	k_mutex_unlock(&samples);
	return copy;
}

static int read16(uint16_t address, uint8_t reg, uint16_t *value)
{
	uint8_t buf[2];
	int rc = i2c_write_read(bus, address, &reg, 1, buf, sizeof(buf));
	if (!rc) {
		*value = sys_get_be16(buf);
	}
	return rc;
}

/*
 * A0 and A1 select one of sixteen addresses. Probe the full range and check
 * both identification registers so an absent address or another device on
 * the bus cannot be mistaken for the INA226.
 */
static int detect_address(uint16_t *address)
{
	for (uint16_t candidate = INA226_ADDR_FIRST;
	     candidate <= INA226_ADDR_LAST; candidate++) {
		uint16_t manufacturer, device;

		if (!read16(candidate, 0xfe, &manufacturer) &&
		    manufacturer == INA226_MANUFACTURER &&
		    !read16(candidate, 0xff, &device) &&
		    (device >> 4) == INA226_DEVICE_ID) {
			*address = candidate;
			return 0;
		}
	}
	return -ENODEV;
}

static void convert(struct reading *r, uint16_t bus_raw, int16_t shunt_raw)
{
	/* Bus LSB 1.25 mV, signed shunt LSB 2.5 uV. */
	r->mv = (bus_raw * 5 + 2) / 4;
	r->ma = DIV_ROUND_CLOSEST(shunt_raw * 5, 2 * r->shunt);
	r->mw = (int64_t)r->mv * r->ma / 1000;
	if (shunt_raw == INT16_MIN || shunt_raw == INT16_MAX) {
		r->error = -ERANGE;
	}
}

static void sample(void *a, void *b, void *c)
{
	if (!device_is_ready(bus) || !gpio_is_ready_dt(&alert) ||
	    gpio_pin_configure_dt(&alert, GPIO_INPUT)) {
		return;
	}
	bool online = false;
	uint16_t address = 0;
	for (;;) {
		uint16_t v, s, flags;
		struct reading r = { .shunt = atomic_get(&resistance) };
		if (!online) {
			/* No averaging, 1.1ms per conversion, continuous shunt and bus. */
			const uint8_t cfg[] = {0, 0x41, 0x27};
			online = !detect_address(&address) &&
				 !i2c_write(bus, cfg, sizeof(cfg), address);
			k_msleep(45);
		}
		if (!online || read16(address, 6, &flags) || !(flags & 8) ||
		    read16(address, 2, &v) || v > 28800 || read16(address, 1, &s)) {
			online = false;
			r.error = -EIO;
		} else {
			convert(&r, v, (int16_t)s);
		}
		motor_sample(r.mv, r.error);
		r.alert = gpio_pin_get_dt(&alert);
		k_mutex_lock(&samples, K_FOREVER);
		latest = r;
		k_mutex_unlock(&samples);
		k_msleep(online ? 5 : 1000);
	}
}
K_THREAD_DEFINE(ina_task, 2048, sample, NULL, NULL, NULL, 3, 0, 0);
