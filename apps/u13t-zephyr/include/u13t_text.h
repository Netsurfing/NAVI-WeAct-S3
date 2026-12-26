/* SPDX-License-Identifier: Apache-2.0 */

#ifndef U13T_TEXT_H_
#define U13T_TEXT_H_

#include <u13t.h>

#define U13T_BLOCK_UTF8_CAPACITY (U13T_BLOCK_SIZE * 3U / 2U + 1U)

/* Decode one data block, ignoring trailing 00/FF padding. */
int u13t_text_decode_block(const uint8_t data[U13T_BLOCK_SIZE],
			   char text[U13T_BLOCK_UTF8_CAPACITY]);

#define U13T_TEXT_SCAN_BLOCKS 9U
#define U13T_TEXT_DATA_BLOCKS 6U
#define U13T_TEXT_UTF8_CAPACITY (U13T_TEXT_DATA_BLOCKS * U13T_BLOCK_SIZE * 3U / 2U + 1U)

/*
 * The two snapshots must be from the same card. Verify data blocks, remove
 * repeated payloads, and decode GBK to UTF-8. Returns bytes written or -errno.
 */
int u13t_text_decode(const struct u13t_block_result first[U13T_TEXT_SCAN_BLOCKS],
		     const struct u13t_block_result second[U13T_TEXT_SCAN_BLOCKS],
		     char text[U13T_TEXT_UTF8_CAPACITY]);

#endif

