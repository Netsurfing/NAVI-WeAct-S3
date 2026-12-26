/* SPDX-License-Identifier: Apache-2.0 */

#define DT_DRV_COMPAT maxim_max98357a

#include <errno.h>
#include <zephyr/audio/codec.h>
#include <zephyr/device.h>
#include <zephyr/drivers/gpio.h>

struct max98357a_config {
	const struct device *i2s;
	struct gpio_dt_spec enable;
};

static int max98357a_configure(const struct device *dev, struct audio_codec_cfg *cfg)
{
	const struct max98357a_config *config = dev->config;

	if (cfg == NULL) {
		return -EINVAL;
	}

	if (cfg->dai_type != AUDIO_DAI_TYPE_I2S || cfg->dai_route != AUDIO_ROUTE_PLAYBACK) {
		return -ENOTSUP;
	}

	if (!device_is_ready(config->i2s)) {
		return -ENODEV;
	}

	const struct i2s_config *stream = &cfg->dai_cfg.i2s;

	if (stream->format != (I2S_FMT_DATA_FORMAT_I2S | I2S_FMT_CLK_NF_NB) ||
	    stream->channels != 2 ||
	    (stream->options & (I2S_OPT_BIT_CLK_TARGET | I2S_OPT_FRAME_CLK_TARGET)) != 0 ||
	    (stream->word_size != 16 && stream->word_size != 24 && stream->word_size != 32) ||
	    stream->frame_clk_freq < 8000 || stream->frame_clk_freq > 96000) {
		return -EINVAL;
	}

	return i2s_configure(config->i2s, I2S_DIR_TX, stream);
}

static int max98357a_enable(const struct device *dev, bool enabled)
{
	const struct max98357a_config *config = dev->config;

	return config->enable.port != NULL ? gpio_pin_set_dt(&config->enable, enabled) : 0;
}

static void max98357a_start_output(const struct device *dev)
{
	(void)max98357a_enable(dev, true);
}

static void max98357a_stop_output(const struct device *dev)
{
	(void)max98357a_enable(dev, false);
}

static int max98357a_set_property(const struct device *dev, audio_property_t property,
				 audio_channel_t channel, audio_property_value_t value)
{
	const struct max98357a_config *config = dev->config;

	if (property != AUDIO_PROPERTY_OUTPUT_MUTE || channel != AUDIO_CHANNEL_ALL ||
	    config->enable.port == NULL) {
		return -ENOTSUP;
	}

	return max98357a_enable(dev, !value.mute);
}

static int max98357a_apply_properties(const struct device *dev)
{
	ARG_UNUSED(dev);
	return 0;
}

static int max98357a_init(const struct device *dev)
{
	const struct max98357a_config *config = dev->config;

	if (config->enable.port == NULL) {
		return 0;
	}

	if (!gpio_is_ready_dt(&config->enable)) {
		return -ENODEV;
	}

	return gpio_pin_configure_dt(&config->enable, GPIO_OUTPUT_INACTIVE);
}

static DEVICE_API(audio_codec, max98357a_api) = {
	.configure = max98357a_configure,
	.start_output = max98357a_start_output,
	.stop_output = max98357a_stop_output,
	.set_property = max98357a_set_property,
	.apply_properties = max98357a_apply_properties,
};

#define MAX98357A_DEFINE(inst)                                                                     \
	static const struct max98357a_config max98357a_config_##inst = {                            \
		.i2s = DEVICE_DT_GET(DT_INST_BUS(inst)),                                            \
		.enable = GPIO_DT_SPEC_INST_GET_OR(inst, sd_mode_gpios, {0}),                      \
	};                                                                                         \
	DEVICE_DT_INST_DEFINE(inst, max98357a_init, NULL, NULL, &max98357a_config_##inst,            \
			      POST_KERNEL, CONFIG_AUDIO_CODEC_INIT_PRIORITY, &max98357a_api);

DT_INST_FOREACH_STATUS_OKAY(MAX98357A_DEFINE)
