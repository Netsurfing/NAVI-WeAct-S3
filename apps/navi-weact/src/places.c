/* SPDX-License-Identifier: Apache-2.0 */

#include "places.h"
#include "motor.h"

#include <errno.h>
#include <string.h>
#include <zephyr/fs/littlefs.h>
#include <zephyr/init.h>
#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>
#include <zephyr/shell/shell.h>
#include <zephyr/storage/flash_map.h>
#include <zephyr/sys/byteorder.h>
#include <zephyr/sys/crc.h>
#include <zephyr/sys/util.h>

LOG_MODULE_REGISTER(navi_places, LOG_LEVEL_INF);

#define PLACES_PARTITION places_partition
#define ACTIVE_PACK PLACES_MOUNT "/places.bin"
#define VOLUME_FILE PLACES_MOUNT "/volume.bin"
#define VOLUME_TEMP PLACES_MOUNT "/volume.tmp"
#define HEADER_SIZE 16
#define MAX_ENTRIES 128
#define MAX_PACK (3U * 1024U * 1024U)

struct place_entry {
	char name[PLACES_NAME_SIZE];
	uint32_t offset;
	uint32_t size;
};

static struct place_entry index_entries[MAX_ENTRIES];
static struct place_entry staging[MAX_ENTRIES];
static size_t entry_count;
static bool mounted;
static bool playing;
static int persisted_volume = -1;
K_MUTEX_DEFINE(places_lock);

FS_LITTLEFS_DECLARE_DEFAULT_CONFIG(places_lfs);
static struct fs_mount_t mount_info = {
	.type = FS_LITTLEFS,
	.fs_data = &places_lfs,
	.storage_dev = (void *)PARTITION_ID(PLACES_PARTITION),
	.mnt_point = PLACES_MOUNT,
	.flags = FS_MOUNT_FLAG_NO_FORMAT,
};

static int read_exact(struct fs_file_t *file, void *buffer, size_t size)
{
	ssize_t got = fs_read(file, buffer, size);

	return got < 0 ? (int)got : (size_t)got == size ? 0 : -EIO;
}

static int read_pack(const char *path, size_t *count, bool verify)
{
	struct fs_file_t file;
	struct fs_dirent stat;
	uint8_t header[HEADER_SIZE];
	uint8_t buffer[512];
	uint32_t crc = 0;
	int err = fs_stat(path, &stat);

	if (err != 0) {
		return err;
	}
	if (stat.type != FS_DIR_ENTRY_FILE || stat.size > MAX_PACK || stat.size < HEADER_SIZE) {
		return -EINVAL;
	}
	fs_file_t_init(&file);
	err = fs_open(&file, path, FS_O_READ);
	if (err != 0) {
		return err;
	}
	err = read_exact(&file, header, sizeof(header));
	if (err != 0) {
		goto done;
	}
	uint32_t entries = sys_get_le32(header + 8);
	uint32_t expected_crc = sys_get_le32(header + 12);
	uint32_t offset = HEADER_SIZE + entries * sizeof(struct place_entry);

	if (memcmp(header, "NAVIPCM1", 8) != 0 || entries == 0 || entries > MAX_ENTRIES ||
	    offset > stat.size) {
		err = -EINVAL;
		goto done;
	}
	for (size_t i = 0; i < entries; i++) {
		struct place_entry *entry = &staging[i];
		const size_t size = sizeof(*entry);

		err = read_exact(&file, buffer, size);
		if (err != 0) {
			goto done;
		}
		crc = crc32_ieee_update(crc, buffer, size);
		memcpy(entry->name, buffer, sizeof(entry->name));
		entry->offset = sys_get_le32(buffer + PLACES_NAME_SIZE);
		entry->size = sys_get_le32(buffer + PLACES_NAME_SIZE + 4);
		if (entry->name[0] == '\0' || memchr(entry->name, '\0', sizeof(entry->name)) == NULL ||
		    (i > 0 && strcmp(staging[i - 1].name, entry->name) >= 0) ||
		    entry->offset != offset || entry->size == 0 || (entry->size & 1) ||
		    entry->size > stat.size - offset) {
			err = -EINVAL;
			goto done;
		}
		offset += entry->size;
	}
	if (offset != stat.size) {
		err = -EINVAL;
		goto done;
	}
	if (verify) {
		for (size_t left = stat.size - HEADER_SIZE - entries * sizeof(struct place_entry);
		     left != 0;) {
			size_t size = MIN(left, sizeof(buffer));

			err = read_exact(&file, buffer, size);
			if (err != 0) {
				goto done;
			}
			crc = crc32_ieee_update(crc, buffer, size);
			left -= size;
		}
		if (crc != expected_crc) {
			err = -EBADMSG;
			goto done;
		}
	}
	*count = entries;
done:
	(void)fs_close(&file);
	return err;
}

static int load_index(void)
{
	size_t count = 0;
	int err = read_pack(ACTIVE_PACK, &count, false);

	if (err == 0) {
		memcpy(index_entries, staging, count * sizeof(*staging));
		entry_count = count;
	}
	return err;
}

static int places_mount(void)
{
	int err = fs_mount(&mount_info);

	if (err == 0) {
		mounted = true;
		(void)load_index();
	}
	return err;
}

bool places_mounted(void)
{
	return mounted;
}

static int places_init(void)
{
	(void)places_mount();
	return 0;
}
SYS_INIT(places_init, APPLICATION, CONFIG_APPLICATION_INIT_PRIORITY);

static const struct place_entry *find_place(const char *name)
{
	size_t low = 0, high = entry_count;

	while (low < high) {
		size_t mid = low + (high - low) / 2;
		const struct place_entry *entry = &index_entries[mid];
		int cmp = strcmp(name, entry->name);

		if (cmp == 0) {
			return entry;
		}
		if (cmp < 0) {
			high = mid;
		} else {
			low = mid + 1;
		}
	}
	return NULL;
}

bool places_has(const char *name)
{
	k_mutex_lock(&places_lock, K_FOREVER);
	bool found = find_place(name) != NULL;

	k_mutex_unlock(&places_lock);
	return found;
}

int places_open(struct fs_file_t *file, const char *name, uint32_t *size)
{
	k_mutex_lock(&places_lock, K_FOREVER);
	const struct place_entry *entry = find_place(name);
	int err = -ENOENT;

	if (entry != NULL) {
		fs_file_t_init(file);
		err = fs_open(file, ACTIVE_PACK, FS_O_READ);
		if (err == 0) {
			err = fs_seek(file, entry->offset, FS_SEEK_SET);
			if (err == 0) {
				*size = entry->size;
				playing = true;
			} else {
				(void)fs_close(file);
			}
		}
	}
	k_mutex_unlock(&places_lock);
	return err;
}

int places_close(struct fs_file_t *file)
{
	k_mutex_lock(&places_lock, K_FOREVER);
	int err = fs_close(file);

	playing = false;
	k_mutex_unlock(&places_lock);
	return err;
}

static int setup_blank(void)
{
	const struct flash_area *area;
	int err = flash_area_open(PARTITION_ID(PLACES_PARTITION), &area);

	if (err != 0) {
		return err;
	}

	uint8_t data[512];
	for (size_t offset = 0; offset < area->fa_size; offset += sizeof(data)) {
		err = flash_area_read(area, offset, data, sizeof(data));
		if (err != 0) {
			break;
		}
		for (size_t i = 0; i < sizeof(data); i++) {
			if (data[i] != 0xff) {
				err = -EEXIST;
				break;
			}
		}
		if (err != 0) {
			break;
		}
	}
	flash_area_close(area);
	if (err != 0) {
		return err;
	}

	mount_info.flags = 0;
	err = places_mount();
	mount_info.flags = FS_MOUNT_FLAG_NO_FORMAT;
	return err;
}

int places_load_volume(void)
{
	struct fs_file_t file;
	struct fs_dirent stat;
	uint8_t level;

	if (!mounted) {
		return -ENODEV;
	}
	int err = fs_stat(VOLUME_FILE, &stat);

	if (err != 0) {
		return err;
	}
	if (stat.type != FS_DIR_ENTRY_FILE || stat.size != sizeof(level)) {
		return -EBADMSG;
	}
	fs_file_t_init(&file);
	err = fs_open(&file, VOLUME_FILE, FS_O_READ);
	if (err != 0) {
		return err;
	}
	err = read_exact(&file, &level, sizeof(level));
	int close_err = fs_close(&file);

	if (err != 0 || close_err != 0) {
		return err != 0 ? err : close_err;
	}
	if (level > NAVI_VOLUME_MAX) {
		return -EBADMSG;
	}
	persisted_volume = level;
	return level;
}

int places_save_volume(uint8_t level)
{
	struct fs_file_t file;

	if (level > NAVI_VOLUME_MAX) {
		return -EINVAL;
	}
	k_mutex_lock(&places_lock, K_FOREVER);
	int err = mounted ? 0 : setup_blank();

	if (err != 0 || persisted_volume == level) {
		goto done;
	}
	fs_file_t_init(&file);
	err = fs_open(&file, VOLUME_TEMP, FS_O_CREATE | FS_O_WRITE | FS_O_TRUNC);
	if (err != 0) {
		goto done;
	}
	ssize_t written = fs_write(&file, &level, sizeof(level));
	int close_err = fs_close(&file);

	if (written != (ssize_t)sizeof(level)) {
		err = written < 0 ? (int)written : -EIO;
	} else if (close_err != 0) {
		err = close_err;
	} else {
		/* LittleFS replaces the previous setting atomically. */
		err = fs_rename(VOLUME_TEMP, VOLUME_FILE);
		if (err == 0) {
			persisted_volume = level;
		}
	}
done:
	k_mutex_unlock(&places_lock);
	return err;
}

static int cmd_setup(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	if (!motor_reserve_update()) {
		shell_error(sh, "Stop motor and transfers before places setup.");
		return -EBUSY;
	}
	k_mutex_lock(&places_lock, K_FOREVER);
	int err = mounted ? 0 : setup_blank();

	k_mutex_unlock(&places_lock);
	motor_release_update();
	if (err == 0) {
		shell_print(sh, "Places storage ready");
	} else {
		shell_error(sh, "Places setup failed (%d); only blank SPI storage can be initialized", err);
	}
	return err;
}

static int cmd_install(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);
	bool transfers = places_transfer_busy();

	if (transfers || !motor_reserve_update()) {
		shell_error(sh, "Stop motor and transfers before places install.");
		return -EBUSY;
	}
	k_mutex_lock(&places_lock, K_FOREVER);
	size_t count = 0;
	int err = !mounted ? -ENODEV : playing ? -EBUSY :
		  read_pack(PLACES_INCOMING, &count, true);

	if (err == 0) {
		err = fs_rename(PLACES_INCOMING, ACTIVE_PACK);
	}
	if (err == 0) {
		memcpy(index_entries, staging, count * sizeof(*staging));
		entry_count = count;
	}
	k_mutex_unlock(&places_lock);
	motor_release_update();

	if (err == 0) {
		shell_print(sh, "Places installed: %u", (unsigned int)count);
	} else {
		shell_error(sh, "Places install failed (%d)", err);
	}
	return err;
}

static int cmd_status(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	k_mutex_lock(&places_lock, K_FOREVER);
	shell_print(sh, "Places SPI flash: %s; clips: %u",
		    mounted ? "mounted" : "unmounted", (unsigned int)entry_count);
	k_mutex_unlock(&places_lock);
	return 0;
}

static int cmd_play(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	char name[PLACES_NAME_SIZE];
	size_t len = strlen(argv[1]);

	if (len == 0 || len % 2 || len / 2 >= sizeof(name) ||
	    hex2bin(argv[1], len, (uint8_t *)name, sizeof(name) - 1) != len / 2 ||
	    memchr(name, '\0', len / 2) != NULL) {
		return -EINVAL;
	}
	name[len / 2] = '\0';
	int err = request_place(name);

	shell_print(sh, "Places play request: %d", err);
	return err;
}

SHELL_STATIC_SUBCMD_SET_CREATE(place_commands,
	SHELL_CMD_ARG(setup, NULL, "Initialize blank SPI audio storage", cmd_setup, 1, 0),
	SHELL_CMD_ARG(install, NULL, "Verify and activate the uploaded voice pack", cmd_install, 1, 0),
	SHELL_CMD_ARG(status, NULL, "Show SPI audio pack status", cmd_status, 1, 0),
	SHELL_CMD_ARG(play, NULL, "Play a place name encoded as UTF-8 hex", cmd_play, 2, 0),
	SHELL_SUBCMD_SET_END
);
SHELL_CMD_REGISTER(places, &place_commands, "SPI Flash place-name audio", NULL);



