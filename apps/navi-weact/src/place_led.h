/* SPDX-License-Identifier: Apache-2.0 */
#pragma once

void place_led_hit(void);
int place_led_status(int *ticks, int *percent, int *on);
int place_led_command(const char *arg);
