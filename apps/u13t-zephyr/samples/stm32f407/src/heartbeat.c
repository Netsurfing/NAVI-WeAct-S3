/* SPDX-License-Identifier: Apache-2.0 */

#include <errno.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/init.h>
#include <zephyr/kernel.h>

static const struct gpio_dt_spec heartbeat_led = GPIO_DT_SPEC_GET(DT_ALIAS(led0), gpios);

static void heartbeat_toggle(struct k_work *work)
{
	if (gpio_pin_toggle_dt(&heartbeat_led) == 0) {
		k_work_reschedule(k_work_delayable_from_work(work), K_SECONDS(1));
	}
}

static K_WORK_DELAYABLE_DEFINE(heartbeat_work, heartbeat_toggle);

static int heartbeat_init(void)
{
	if (!gpio_is_ready_dt(&heartbeat_led)) {
		return -ENODEV;
	}

	int err = gpio_pin_configure_dt(&heartbeat_led, GPIO_OUTPUT_ACTIVE);

	if (err < 0) {
		return err;
	}

	k_work_schedule(&heartbeat_work, K_SECONDS(1));
	return 0;
}

SYS_INIT(heartbeat_init, APPLICATION, CONFIG_APPLICATION_INIT_PRIORITY);
