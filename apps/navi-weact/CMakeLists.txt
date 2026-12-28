# SPDX-License-Identifier: Apache-2.0

cmake_minimum_required(VERSION 3.28.0)
set(U13T_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/../u13t-zephyr")
list(APPEND EXTRA_ZEPHYR_MODULES
  "${CMAKE_CURRENT_SOURCE_DIR}/../../modules/max98357a"
  "${U13T_SOURCE}"
)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(navi_weact)

target_sources(app PRIVATE
  src/main.c
  src/player.c
  src/places.c
  src/place_led.c
  src/usb_cdc.c
  "${U13T_SOURCE}/samples/stm32f407/src/main.c"
  src/heartbeat.c
)

if(CONFIG_MCUMGR_TRANSPORT_SHELL)
  target_sources(app PRIVATE src/smp_shell_tx.c)
  target_link_options(app PUBLIC "LINKER:--wrap=mcumgr_serial_tx_pkt")
endif()

target_sources_ifdef(CONFIG_NAVI_MOTOR app PRIVATE src/motor.c src/ina.c src/link.c)

target_compile_definitions(app PRIVATE NAVI_PLACE_AUDIO)
target_include_directories(app PRIVATE src)
