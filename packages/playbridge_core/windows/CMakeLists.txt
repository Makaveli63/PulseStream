# SPDX-License-Identifier: AGPL-3.0-only
cmake_minimum_required(VERSION 3.16)

set(PROJECT_NAME "playbridge_core")
project(${PROJECT_NAME} LANGUAGES C CXX)

# The native core (libchiaki + PulseStream) is best compiled with clang-cl
# and Ninja (see scripts/build_core_windows.ps1). Point PLAYBRIDGE_CORE_DIR
# at the install prefix produced by that script (bin/*.dll + lib/*.lib).
# Without it, we try to build it from source with the current toolchain.
if(DEFINED ENV{PLAYBRIDGE_CORE_DIR})
  file(TO_CMAKE_PATH "$ENV{PLAYBRIDGE_CORE_DIR}" PB_CORE_DIR)
  add_library(playbridge_core SHARED IMPORTED)
  set_target_properties(playbridge_core PROPERTIES
    IMPORTED_LOCATION "${PB_CORE_DIR}/bin/playbridge_core.dll"
    IMPORTED_IMPLIB "${PB_CORE_DIR}/lib/playbridge_core.lib"
    INTERFACE_INCLUDE_DIRECTORIES "${CMAKE_CURRENT_SOURCE_DIR}/../src")
  file(GLOB PB_RUNTIME_DLLS "${PB_CORE_DIR}/bin/*.dll")
else()
  message(WARNING "PLAYBRIDGE_CORE_DIR not set: building the native core with the Flutter toolchain")
  add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../src" "${CMAKE_CURRENT_BINARY_DIR}/core")
  set(PB_RUNTIME_DLLS "$<TARGET_FILE:playbridge_core>")
endif()

set(PLUGIN_NAME "playbridge_core_plugin")
add_library(${PLUGIN_NAME} SHARED
  "include/playbridge_core/playbridge_core_plugin_c_api.h"
  "playbridge_core_plugin_c_api.cpp"
  "playbridge_core_plugin.cpp"
  "playbridge_core_plugin.h"
)
apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL NOMINMAX)
target_include_directories(${PLUGIN_NAME} INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_include_directories(${PLUGIN_NAME} PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/../src")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin playbridge_core)

set(playbridge_core_bundled_libraries
  ${PB_RUNTIME_DLLS}
  PARENT_SCOPE
)
