# SPDX-License-Identifier: Apache-2.0

if(CONFIG_AUDIO_CODEC_MAX98357A)
  zephyr_library()
  zephyr_library_sources(drivers/max98357a.c)
endif()
