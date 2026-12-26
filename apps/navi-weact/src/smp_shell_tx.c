/* SPDX-License-Identifier: Apache-2.0 */

#include <errno.h>
#include <zephyr/kernel.h>
#include <zephyr/mgmt/mcumgr/transport/serial.h>
#include <zephyr/shell/shell_uart.h>

/*
 * Zephyr's SMP Shell transport normally uses uart_poll_out(). On CDC ACM that
 * can discard bytes after filling the current USB bulk packet. Send each
 * response through the Shell's interrupt-driven TX queue under its output lock.
 */

static int shell_smp_write(const void *buffer, int length)
{
	const struct shell_transport *iface = shell_backend_uart_get_ptr()->iface;
	const uint8_t *data = buffer;
	const int64_t deadline = k_uptime_get() + 500;

	while (length > 0) {
		size_t written = 0;
		int rc = iface->api->write(iface, data, length, &written);

		if (rc != 0) {
			return rc;
		}
		length -= written;
		data += written;
		if (written == 0) {
			if (k_uptime_get() >= deadline) {
				return -EAGAIN;
			}
			k_msleep(1);
		}
	}
	return 0;
}

int __real_mcumgr_serial_tx_pkt(const uint8_t *data, int length, mcumgr_serial_tx_cb write);
int __wrap_mcumgr_serial_tx_pkt(const uint8_t *data, int length, mcumgr_serial_tx_cb write);

int __wrap_mcumgr_serial_tx_pkt(const uint8_t *data, int length, mcumgr_serial_tx_cb write)
{
	ARG_UNUSED(write);

	const struct shell *shell = shell_backend_uart_get_ptr();
	int rc = k_sem_take(&shell->ctx->lock_sem, K_MSEC(1000));

	if (rc != 0) {
		return rc;
	}

	rc = __real_mcumgr_serial_tx_pkt(data, length, shell_smp_write);
	k_sem_give(&shell->ctx->lock_sem);
	return rc;
}

