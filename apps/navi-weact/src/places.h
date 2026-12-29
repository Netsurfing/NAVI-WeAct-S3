/* SPDX-License-Identifier: Apache-2.0 */
#ifndef NAVI_PLACES_H
#define NAVI_PLACES_H

#include <zephyr/fs/fs.h>
#include <zephyr/sys/atomic.h>

#define PLACES_MOUNT "/places"
#define PLACES_INCOMING PLACES_MOUNT "/incoming.bin"
#define PLACES_NAME_SIZE 32
#define PLACES_RATE 16000U
#define NAVI_VOLUME_MAX 100

int places_open(struct fs_file_t *file, const char *name, uint32_t *size);
int places_close(struct fs_file_t *file);
bool places_mounted(void);
bool places_has(const char *name);
bool places_transfer_busy(void);
int request_place(const char *name);

/* Boot-time load after mounting. Returns a valid level or a negative error. */
int places_load_volume(void);
int places_save_volume(uint8_t level);

#endif

