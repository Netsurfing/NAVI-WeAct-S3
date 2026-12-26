if(CONFIG_U13T)
  zephyr_library_named(u13t)
  zephyr_include_directories(include)
  zephyr_library_sources(drivers/u13t.c drivers/u13t_protocol.c)
endif()

if(CONFIG_U13T_GBK_TEXT)
  set(gbk_table "${CMAKE_CURRENT_BINARY_DIR}/u13t_gbk_table.inc")
  set(gbk_generator "${CMAKE_CURRENT_SOURCE_DIR}/scripts/generate_gbk_table.py")
  add_custom_command(
    OUTPUT "${gbk_table}"
    COMMAND "${Python3_EXECUTABLE}" "${gbk_generator}" "${gbk_table}"
    DEPENDS "${gbk_generator}"
    VERBATIM
  )
  zephyr_library_sources(drivers/u13t_text.c "${gbk_table}")
  zephyr_library_include_directories("${CMAKE_CURRENT_BINARY_DIR}")
endif()
