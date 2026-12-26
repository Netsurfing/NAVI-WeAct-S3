#ifndef U13T_H_
#define U13T_H_

#include <stddef.h>
#include <stdint.h>
#include <zephyr/device.h>

#ifdef __cplusplus
extern "C" {
#endif

#define U13T_BLOCK_SIZE 16
#define U13T_S50_BLOCKS 64
#define U13T_KEY_SIZE 6

#define U13T_CARD_S50 0x0004
#define U13T_CARD_ULTRALIGHT 0x0044

struct u13t_card {
	uint32_t uid;
	uint16_t type;
};

struct u13t_card_event {
	struct u13t_card card;
	uint32_t received_ms;
};

struct u13t_block_result {
	/* Zero on success. Untouched rows in an aborted scan use -ECANCELED. */
	int status;
	uint8_t data[U13T_BLOCK_SIZE];
};

struct u13t_scan_result {
	struct u13t_card card;
	uint8_t successful_blocks;
	struct u13t_block_result blocks[U13T_S50_BLOCKS];
};

/* All calls block and must run in thread context. */

/* Wait for a spontaneous UID report from a reader in automatic UID mode. */
int u13t_wait_card_event(const struct device *dev, struct u13t_card_event *event);

/* Return 0 when a card is read, -ENODATA when the module reports no card. */
int u13t_read_card(const struct device *dev, struct u13t_card *card);

/* Read one block. On success, card may receive the UID and type, or be NULL. */
int u13t_read_block(const struct device *dev, uint8_t block,
		    uint8_t data[U13T_BLOCK_SIZE], struct u13t_card *card);

/*
 * Read a block twice under one lock and verify its contents, S50 type and UID
 * against the preceding card detection. Output is valid only on success.
 */
int u13t_read_block_verified(const struct device *dev, uint32_t expected_uid, uint8_t block,
			     uint8_t data[U13T_BLOCK_SIZE]);

/*
 * Read a contiguous range of S50 blocks. A completed scan returns 0 and
 * reports each block's status separately. A changed UID or transport failure
 * ends the scan and leaves the remaining statuses as -ECANCELED.
 */
int u13t_read_blocks(const struct device *dev, uint32_t expected_uid, uint8_t first_block,
		      struct u13t_block_result *blocks, size_t count, struct u13t_card *card);

/*
 * Read blocks 0 through 63 from the requested S50 UID.
 * A completed scan returns 0, with any per-block errors in result->blocks.
 * A transport error, card removal or UID mismatch (-EAGAIN) ends the scan.
 * Earlier rows are retained.
 */
int u13t_read_all(const struct device *dev, uint32_t expected_uid,
		   struct u13t_scan_result *result);

/*
 * Write an S50 data block after checking the UID. Success requires matching read-back.
 * If the write was acknowledged but verification fails, read the block to check its state.
 */
int u13t_write_block(const struct device *dev, uint32_t expected_uid, uint8_t block,
		     const uint8_t data[U13T_BLOCK_SIZE]);

/* Store authentication keys in the reader module. */
int u13t_load_keys(const struct device *dev, const uint8_t key_a[U13T_KEY_SIZE],
		   const uint8_t key_b[U13T_KEY_SIZE]);

#ifdef __cplusplus
}
#endif

#endif
