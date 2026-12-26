cmake_minimum_required(VERSION 3.20.0)
list(APPEND EXTRA_ZEPHYR_MODULES "${CMAKE_CURRENT_SOURCE_DIR}/../..")
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(u13t_stm32f407)

target_sources(app PRIVATE src/main.c)
target_sources_ifdef(CONFIG_BOARD_SKYSTAR_STM32F407VGT6 app PRIVATE src/heartbeat.c)
