/* SPDX-License-Identifier: Apache-2.0 */

#include <zephyr/init.h>
#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>
#include <zephyr/usb/usbd.h>

LOG_MODULE_REGISTER(skystar_usb, LOG_LEVEL_WRN);

USBD_DEVICE_DEFINE(skystar_usb, DEVICE_DT_GET(DT_NODELABEL(zephyr_udc0)), 0x2fe3, 0x0004);
USBD_DESC_LANG_DEFINE(usb_lang);
USBD_DESC_MANUFACTURER_DEFINE(usb_manufacturer, "Zephyr Project");
USBD_DESC_PRODUCT_DEFINE(usb_product, "NAVI WeAct ESP32-S3-B");
USBD_DESC_SERIAL_NUMBER_DEFINE(usb_serial);
USBD_DESC_CONFIG_DEFINE(usb_config_desc, "NAVI CDC ACM");
USBD_CONFIGURATION_DEFINE(usb_config, 0, 125, &usb_config_desc);

static int usb_start(void)
{
	struct usbd_desc_node *const descriptors[] = {
		&usb_lang, &usb_manufacturer, &usb_product, &usb_serial,
	};
	int rc = 0;

	for (size_t i = 0; rc == 0 && i < ARRAY_SIZE(descriptors); i++) {
		rc = usbd_add_descriptor(&skystar_usb, descriptors[i]);
	}
	if (rc == 0) {
		rc = usbd_add_configuration(&skystar_usb, USBD_SPEED_FS, &usb_config);
	}
	if (rc == 0) {
		rc = usbd_device_set_code_triple(&skystar_usb, USBD_SPEED_FS,
						 USB_BCC_MISCELLANEOUS, 0x02, 0x01);
	}
	if (rc == 0) {
		rc = usbd_register_class(&skystar_usb, "cdc_acm_0", USBD_SPEED_FS, 1);
	}
	if (rc == 0) {
		rc = usbd_init(&skystar_usb);
	}
	if (rc == 0) {
		rc = usbd_enable(&skystar_usb);
	}
	if (rc != 0) {
		LOG_ERR("CDC ACM initialization failed (%d)", rc);
	}
	return rc;
}

SYS_INIT(usb_start, APPLICATION, CONFIG_APPLICATION_INIT_PRIORITY);

