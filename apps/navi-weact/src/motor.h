/* SPDX-License-Identifier: Apache-2.0 */
#pragma once

#include <stdbool.h>

/* A successful reservation excludes motor starts during an image write or reset. */
#ifdef CONFIG_NAVI_MOTOR
bool motor_reserve_update(void);
void motor_release_update(void);
void motor_image_guard(void);
#else
static inline bool motor_reserve_update(void) { return true; }
static inline void motor_release_update(void) {}
static inline void motor_image_guard(void) {}
#endif
