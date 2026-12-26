/* SPDX-License-Identifier: Apache-2.0 */

#ifndef SKYSTAR_PLAYER_H_
#define SKYSTAR_PLAYER_H_

#include <zephyr/sys/atomic.h>

/* Call from a single worker thread. */
int media_play_place(const char *name, const atomic_t *stop, const atomic_t *volume);
int media_play_tone(const atomic_t *stop, const atomic_t *volume);

#endif
