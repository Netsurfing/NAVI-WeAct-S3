/* SPDX-License-Identifier: Apache-2.0 */

#include "player.h"
#include "places.h"
#include "motor.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <zephyr/app_version.h>
#include <zephyr/fs/fs.h>
#include <zephyr/kernel.h>
#include <zephyr/init.h>
#include <zephyr/mgmt/mcumgr/mgmt/callbacks.h>
#include <zephyr/mgmt/mcumgr/mgmt/mgmt.h>
#include <zephyr/mgmt/mcumgr/grp/fs_mgmt/fs_mgmt_callbacks.h>
#include <zephyr/mgmt/mcumgr/grp/os_mgmt/os_mgmt_callbacks.h>
#include <zephyr/logging/log.h>
#include <zephyr/shell/shell.h>

LOG_MODULE_REGISTER(skystar_media, LOG_LEVEL_INF);

#define DEFAULT_VOLUME 50

K_MUTEX_DEFINE(media_lock);
K_SEM_DEFINE(play_request, 0, 1);

static bool playing;
static bool pack_command_active;
static bool firmware_command_active;
static int64_t firmware_reboot_until;
static int64_t pack_open_until;
static int playback_result;
static atomic_t stopped;
static atomic_t volume = ATOMIC_INIT(DEFAULT_VOLUME);
static char pending_place[PLACES_NAME_SIZE];
static char current_place[PLACES_NAME_SIZE];

static int restore_volume(void)
{
	int saved = places_load_volume();

	if (saved >= 0) {
		atomic_set(&volume, saved);
	} else if (saved != -ENOENT) {
		LOG_WRN("Volume restore failed (%d)", saved);
	}
	return 0;
}

/* Load the setting after places_init mounts the SPI flash. */
SYS_INIT(restore_volume, APPLICATION, UTIL_INC(CONFIG_APPLICATION_INIT_PRIORITY));

static bool file_transfer_pending(void)
{
	return pack_command_active || k_uptime_get() < pack_open_until;
}

bool places_transfer_busy(void)
{
	k_mutex_lock(&media_lock, K_FOREVER);
	bool busy = file_transfer_pending();

	k_mutex_unlock(&media_lock);
	return busy;
}

static bool firmware_update_busy(void)
{
	return firmware_command_active || k_uptime_get() < firmware_reboot_until;
}

#ifdef CONFIG_MCUMGR_GRP_IMG
static enum mgmt_cb_return firmware_command(uint32_t event, enum mgmt_cb_return previous,
					    int32_t *rc, uint16_t *group, bool *abort_more,
					    void *data, size_t size)
{
	ARG_UNUSED(previous);
	ARG_UNUSED(group);
	ARG_UNUSED(abort_more);
	ARG_UNUSED(size);

	const struct mgmt_evt_op_cmd_arg *command = data;

	if (command->group != MGMT_GROUP_ID_IMAGE) {
		return MGMT_CB_OK;
	}

	enum mgmt_cb_return result = MGMT_CB_OK;

	k_mutex_lock(&media_lock, K_FOREVER);
	if (event == MGMT_EVT_OP_CMD_DONE) {
		if (firmware_command_active) {
			motor_image_guard();
			motor_release_update();
			firmware_command_active = false;
		}
	} else if (command->op == MGMT_OP_WRITE) {
		if (playing || file_transfer_pending() || firmware_update_busy() ||
		    !motor_reserve_update()) {
			*rc = MGMT_ERR_EBUSY;
			result = MGMT_CB_ERROR_RC;
		} else {
			motor_image_guard();
			firmware_command_active = true;
		}
	}
	k_mutex_unlock(&media_lock);
	return result;
}

static enum mgmt_cb_return firmware_reset(uint32_t event, enum mgmt_cb_return previous,
					  int32_t *rc, uint16_t *group, bool *abort_more,
					  void *data, size_t size)
{
	ARG_UNUSED(event);
	ARG_UNUSED(previous);
	ARG_UNUSED(group);
	ARG_UNUSED(abort_more);
	ARG_UNUSED(data);
	ARG_UNUSED(size);

	enum mgmt_cb_return result = MGMT_CB_OK;

	k_mutex_lock(&media_lock, K_FOREVER);
	if (playing || file_transfer_pending() || firmware_update_busy() || !motor_reserve_update()) {
		*rc = MGMT_ERR_EBUSY;
		result = MGMT_CB_ERROR_RC;
	} else {
		firmware_reboot_until = k_uptime_get() + CONFIG_MCUMGR_GRP_OS_RESET_MS + 250;
	}
	k_mutex_unlock(&media_lock);
	return result;
}

static struct mgmt_callback firmware_command_callback = {
	.callback = firmware_command,
	.event_id = MGMT_EVT_OP_CMD_RECV | MGMT_EVT_OP_CMD_DONE,
};

static struct mgmt_callback firmware_reset_callback = {
	.callback = firmware_reset,
	.event_id = MGMT_EVT_OP_OS_MGMT_RESET,
};
#endif

static enum mgmt_cb_return pack_file_access(uint32_t event, enum mgmt_cb_return previous,
					 int32_t *rc, uint16_t *group, bool *abort_more,
					 void *data, size_t size)
{
	ARG_UNUSED(previous);
	ARG_UNUSED(group);
	ARG_UNUSED(abort_more);
	ARG_UNUSED(size);

	const struct fs_mgmt_file_access *access = data;

	if (event != MGMT_EVT_OP_FS_MGMT_FILE_ACCESS) {
		return MGMT_CB_OK;
	}

	if (strcmp(access->filename, PLACES_INCOMING) == 0 &&
	    access->access == FS_MGMT_FILE_ACCESS_WRITE) {
		return MGMT_CB_OK;
	}
	*rc = MGMT_ERR_EACCESSDENIED;
	return MGMT_CB_ERROR_RC;
}

static enum mgmt_cb_return pack_command(uint32_t event, enum mgmt_cb_return previous,
				       int32_t *rc, uint16_t *group, bool *abort_more,
				       void *data, size_t size)
{
	ARG_UNUSED(previous);
	ARG_UNUSED(group);
	ARG_UNUSED(abort_more);
	ARG_UNUSED(size);

	const struct mgmt_evt_op_cmd_arg *command = data;

	if (command->group != MGMT_GROUP_ID_FS) {
		return MGMT_CB_OK;
	}

	enum mgmt_cb_return result = MGMT_CB_OK;

	k_mutex_lock(&media_lock, K_FOREVER);
	if (event == MGMT_EVT_OP_CMD_RECV) {
		/* Erasing the ESP32-S3 boot flash can stall the motor monitor. */
		if (firmware_update_busy() || !motor_reserve_update()) {
			*rc = MGMT_ERR_EBUSY;
			result = MGMT_CB_ERROR_RC;
		} else {
			pack_command_active = true;
		}
	} else if (pack_command_active) {
		pack_command_active = false;
		motor_release_update();
		/* Command 0 is upload/download. Its cached file can outlive a request. */
		if (command->id == 0) {
			pack_open_until = k_uptime_get() +
				CONFIG_MCUMGR_GRP_FS_FILE_AUTOMATIC_IDLE_CLOSE_TIME + 250;
		}
	}
	k_mutex_unlock(&media_lock);
	return result;
}

static struct mgmt_callback pack_access_callback = {
	.callback = pack_file_access,
	.event_id = MGMT_EVT_OP_FS_MGMT_FILE_ACCESS,
};

static struct mgmt_callback pack_command_callback = {
	.callback = pack_command,
	.event_id = MGMT_EVT_OP_CMD_RECV | MGMT_EVT_OP_CMD_DONE,
};

static int register_pack_callbacks(void)
{
	mgmt_callback_register(&pack_access_callback);
	mgmt_callback_register(&pack_command_callback);
#ifdef CONFIG_MCUMGR_GRP_IMG
	mgmt_callback_register(&firmware_command_callback);
	mgmt_callback_register(&firmware_reset_callback);
#endif
	return 0;
}

SYS_INIT(register_pack_callbacks, APPLICATION, CONFIG_APPLICATION_INIT_PRIORITY);

static void playback_worker(void *arg1, void *arg2, void *arg3)
{
	ARG_UNUSED(arg1);
	ARG_UNUSED(arg2);
	ARG_UNUSED(arg3);

	for (;;) {
		k_sem_take(&play_request, K_FOREVER);

		k_mutex_lock(&media_lock, K_FOREVER);
		if (!playing) {
			k_mutex_unlock(&media_lock);
			continue;
		}
		if (pending_place[0] != '\0') {
			strcpy(current_place, pending_place);
			pending_place[0] = '\0';
			atomic_clear(&stopped);
		}
		bool is_place = current_place[0] != '\0';
		playing = true;
		k_mutex_unlock(&media_lock);
		int result = is_place ? media_play_place(current_place, &stopped, &volume)
				      : media_play_tone(&stopped, &volume);

		if (result < 0 && result != -ECANCELED) {
			LOG_ERR("Playback failed (%d)", result);
		}

		k_mutex_lock(&media_lock, K_FOREVER);
		playback_result = result;
		current_place[0] = '\0';
		playing = pending_place[0] != '\0';
		k_mutex_unlock(&media_lock);
	}
}

K_THREAD_DEFINE(media_audio, 4096, playback_worker, NULL, NULL, NULL, 5, 0, 0);

int request_place(const char *name)
{
	size_t length = strlen(name);

	if (length == 0 || length >= sizeof(pending_place) || !places_has(name)) {
		return -ENOENT;
	}
	k_mutex_lock(&media_lock, K_FOREVER);
	int err = firmware_update_busy() ? -EBUSY : 0;

	if (err == 0) {
		strcpy(pending_place, name);
		if (playing) {
			atomic_set(&stopped, 1);
		}
		playing = true;
		k_sem_give(&play_request);
	}
	k_mutex_unlock(&media_lock);
	return err;
}

static int cmd_tone(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);
	int err = 0;

	k_mutex_lock(&media_lock, K_FOREVER);
	if (firmware_update_busy() || playing) {
		shell_error(sh, "Playback or firmware update in progress.");
		err = -EBUSY;
	} else {
		atomic_clear(&stopped);
		playing = true;
		k_sem_give(&play_request);
	}
	k_mutex_unlock(&media_lock);
	return err;
}

static int cmd_stop(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	k_mutex_lock(&media_lock, K_FOREVER);
	if (playing) {
		pending_place[0] = '\0';
		atomic_set(&stopped, 1);
		shell_print(sh, "Playback stop requested");
	} else {
		shell_print(sh, "Playback is idle");
	}
	k_mutex_unlock(&media_lock);
	return 0;
}

static int cmd_status(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	k_mutex_lock(&media_lock, K_FOREVER);
	if (playing) {
		shell_print(sh, "%s %s", atomic_get(&stopped) ? "Stopping" : "Playing",
			    current_place[0] ? current_place : "test tone");
	} else {
		shell_print(sh, "Playback idle, last result %d", playback_result);
	}
	k_mutex_unlock(&media_lock);
	return 0;
}

static int cmd_volume(const struct shell *sh, size_t argc, char **argv)
{
	if (argc == 2) {
		char *end;

		errno = 0;
		long level = strtol(argv[1], &end, 10);

		if (errno != 0 || end == argv[1] || *end != '\0' ||
		    level < 0 || level > NAVI_VOLUME_MAX) {
			shell_error(sh, "Volume must be an integer from 0 to 100.");
			return -EINVAL;
		}
		k_mutex_lock(&media_lock, K_FOREVER);
		atomic_set(&volume, level);
		int err = -EBUSY;

		if (motor_reserve_update()) {
			err = places_save_volume((uint8_t)level);
			motor_release_update();
		}

		k_mutex_unlock(&media_lock);
		if (err != 0) {
			shell_warn(sh, "Volume changed for this session. Save failed (%d).", err);
		}
	}
	shell_print(sh, "Volume: %ld%%", (long)atomic_get(&volume));
	return 0;
}

SHELL_STATIC_SUBCMD_SET_CREATE(media_commands,
	SHELL_CMD_ARG(status, NULL, "Show playback status.", cmd_status, 1, 0),
	SHELL_CMD_ARG(stop, NULL, "Stop playback.", cmd_stop, 1, 0),
	SHELL_CMD_ARG(tone, NULL, "Play a 1 kHz test tone.", cmd_tone, 1, 0),
	SHELL_CMD_ARG(volume, NULL, "Get or set software volume: [0-100]", cmd_volume, 1, 1),
	SHELL_SUBCMD_SET_END
);

SHELL_CMD_REGISTER(media, &media_commands, "NAVI audio.", NULL);

/* Keep Zephyr's app commands available with the NAVI release format. */
static int cmd_app_version(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);
	shell_print(sh, "%s", APP_VERSION_STRING);
	return 0;
}

static int cmd_app_build(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);
	shell_print(sh, "%s", STRINGIFY(APP_BUILD_VERSION));
	return 0;
}

SHELL_STATIC_SUBCMD_SET_CREATE(app_commands,
	SHELL_CMD_ARG(version, NULL, "Show firmware version.", cmd_app_version, 1, 0),
	SHELL_CMD_ARG(version-extended, NULL, "Show firmware version.", cmd_app_version, 1, 0),
	SHELL_CMD_ARG(build-version, NULL, "Show build ID.", cmd_app_build, 1, 0),
	SHELL_SUBCMD_SET_END
);
SHELL_CMD_REGISTER(app, &app_commands, "NAVI application version.", NULL);

static int cmd_navi(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);
	shell_print(sh, "NAVI %s %s", APP_VERSION_STRING, CONFIG_BOARD_TARGET);
	return 0;
}

SHELL_CMD_ARG_REGISTER(navi, NULL, "Show NAVI version and board.", cmd_navi, 1, 0);

/* Shared KEY / service station audio control. -1 toggles tone, -2 reads volume. */
int debug_audio(int level)
{
	int rc = 0;
	k_mutex_lock(&media_lock, K_FOREVER);
	if (level == -2) {
		rc = atomic_get(&volume);
	} else if (firmware_update_busy() || file_transfer_pending()) {
		rc = -EBUSY;
	} else if (level == -1) {
		if (playing) {
			pending_place[0] = 0;
			atomic_set(&stopped, 1);
		} else {
			atomic_clear(&stopped);
			playing = true;
			k_sem_give(&play_request);
		}
	} else if (level < 0 || level > 100 || !motor_reserve_update()) {
		rc = -EINVAL;
	} else {
		rc = places_save_volume(level);
		if (!rc) {
			atomic_set(&volume, level);
		}
		motor_release_update();
	}
	k_mutex_unlock(&media_lock);
	return rc;
}
