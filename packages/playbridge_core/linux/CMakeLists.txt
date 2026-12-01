# SPDX-License-Identifier: AGPL-3.0-only
cmake_minimum_required(VERSION 3.16)

set(PROJECT_NAME "playbridge_core")
project(${PROJECT_NAME} LANGUAGES C CXX)

# Native core (libchiaki + PulseStream) as a shared library loaded by dart:ffi.
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../src" "${CMAKE_CURRENT_BINARY_DIR}/core")

set(PLUGIN_NAME "playbridge_core_plugin")
add_library(${PLUGIN_NAME} SHARED "playbridge_core_plugin.cc")
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)
target_include_directories(${PLUGIN_NAME} INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter PkgConfig::GTK playbridge_core)

set(playbridge_core_bundled_libraries
  "$<TARGET_FILE:playbridge_core>"
  PARENT_SCOPE
)
