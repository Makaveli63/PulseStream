# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds libplaybridge_core (shared library loaded from Dart via dart:ffi).
# Used by:
#   * android/build.gradle.kts  (externalNativeBuild)
#   * linux/CMakeLists.txt      (add_subdirectory)
#   * scripts/build_core_windows.ps1 (standalone, Ninja + clang-cl)

cmake_minimum_required(VERSION 3.16)
project(playbridge_core_native LANGUAGES C CXX)

include(FetchContent)

set(PB_SRC_DIR "${CMAKE_CURRENT_LIST_DIR}")
set(CHIAKI_DIR "${PB_SRC_DIR}/chiaki-ng")
if(NOT EXISTS "${CHIAKI_DIR}/lib/CMakeLists.txt")
	message(FATAL_ERROR "chiaki-ng submodule missing. Run: git submodule update --init --recursive")
endif()

set(CMAKE_POSITION_INDEPENDENT_CODE ON)

if(ANDROID OR IOS)
	set(PB_DEFAULT_EXTERNAL ON)
	set(PB_DEFAULT_SDL OFF)
else()
	set(PB_DEFAULT_EXTERNAL OFF)
	set(PB_DEFAULT_SDL ON)
endif()

option(PB_ENABLE_SDL "Desktop game controller support through SDL2" ${PB_DEFAULT_SDL})
option(PB_FETCH_OPUS "Build libopus from source instead of using the system one" ${PB_DEFAULT_EXTERNAL})
set(FFMPEG_ROOT "" CACHE PATH "Prefix of a prebuilt FFmpeg (include/ + lib/), e.g. on Windows")

#############################################################################
# chiaki-ng (protocol library) – we only build lib/ and third-party/
#############################################################################

set(CHIAKI_VERSION_MAJOR 1)
set(CHIAKI_VERSION_MINOR 10)
set(CHIAKI_VERSION_PATCH 1)
set(CHIAKI_VERSION ${CHIAKI_VERSION_MAJOR}.${CHIAKI_VERSION_MINOR}.${CHIAKI_VERSION_PATCH})

set(CHIAKI_IS_SWITCH OFF)
set(CHIAKI_ENABLE_TESTS OFF)
set(CHIAKI_ENABLE_FFMPEG_DECODER OFF)
set(CHIAKI_ENABLE_PI_DECODER OFF)
set(CHIAKI_LIB_ENABLE_OPUS ON) # chiaki's Opus encoder sends the microphone
set(CHIAKI_LIB_ENABLE_MBEDTLS OFF)
set(CHIAKI_ENABLE_STEAM_SHORTCUT OFF)
set(CHIAKI_USE_SYSTEM_JERASURE OFF)
set(CHIAKI_USE_SYSTEM_NANOPB OFF)
set(CHIAKI_USE_SYSTEM_CURL OFF)
set(CHIAKI_ENABLE_ANDROID ${ANDROID}) # only disables libevent inside lib/
if(IOS)
	# libevent is built below (FetchContent) and linked by hand
	set(CHIAKI_ENABLE_ANDROID ON)
endif()

option(CHIAKI_LIB_OPENSSL_EXTERNAL_PROJECT "Build OpenSSL from source" ${PB_DEFAULT_EXTERNAL})
option(CHIAKI_LIB_JSONC_EXTERNAL_PROJECT "Build json-c from source" ${PB_DEFAULT_EXTERNAL})
option(CHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT "Build miniupnpc from source" ${PB_DEFAULT_EXTERNAL})

list(APPEND CMAKE_MODULE_PATH "${CHIAKI_DIR}/cmake")

find_package(Python3 REQUIRED COMPONENTS Interpreter)
set(PYTHON_EXECUTABLE "${Python3_EXECUTABLE}")
set(Python_EXECUTABLE "${Python3_EXECUTABLE}")

if(IOS)
	include("${PB_SRC_DIR}/cmake/iOSDeps.cmake") # OpenSSL + libevent for iPhone
elseif(CHIAKI_LIB_OPENSSL_EXTERNAL_PROJECT)
	include(OpenSSLExternalProject)
endif()

# chiaki's third-party/CMakeLists.txt references ${PROJECT_SOURCE_DIR}/cmake
set(PB_SAVED_PROJECT_SOURCE_DIR "${PROJECT_SOURCE_DIR}")
set(PROJECT_SOURCE_DIR "${CHIAKI_DIR}")
if(ANDROID OR IOS)
	# No system CA store usable by OpenSSL on mobile: libcurl falls back to
	# OpenSSL's default paths, which honour SSL_CERT_FILE, set at runtime to the
	# Mozilla bundle shipped with the app (pb_set_ca_file).
	set(CURL_CA_BUNDLE "none" CACHE STRING "" FORCE)
	set(CURL_CA_PATH "none" CACHE STRING "" FORCE)
	set(CURL_CA_FALLBACK ON CACHE BOOL "" FORCE)
endif()
add_subdirectory("${CHIAKI_DIR}/third-party" "${CMAKE_CURRENT_BINARY_DIR}/chiaki-third-party" EXCLUDE_FROM_ALL)

# gf-complete calls __cpuidex without including <intrin.h>: MSVC accepts it,
# clang-cl does not. Force-include the header instead of patching the submodule.
if(MSVC AND TARGET gf_complete)
	target_compile_options(gf_complete PRIVATE /FIintrin.h)
endif()

add_definitions(
	-DCHIAKI_VERSION_MAJOR=${CHIAKI_VERSION_MAJOR}
	-DCHIAKI_VERSION_MINOR=${CHIAKI_VERSION_MINOR}
	-DCHIAKI_VERSION_PATCH=${CHIAKI_VERSION_PATCH}
	-DCHIAKI_VERSION=\"${CHIAKI_VERSION}\")

if(CHIAKI_LIB_JSONC_EXTERNAL_PROJECT)
	include(JsoncExternalProject)
endif()
if(CHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT)
	include(MiniupnpcExternalProject)
endif()

#############################################################################
# Opus
#############################################################################

if(PB_FETCH_OPUS)
	set(OPUS_BUILD_TESTING OFF CACHE BOOL "" FORCE)
	set(OPUS_BUILD_PROGRAMS OFF CACHE BOOL "" FORCE)
	set(OPUS_INSTALL_PKG_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
	set(OPUS_INSTALL_CMAKE_CONFIG_MODULE OFF CACHE BOOL "" FORCE)
	FetchContent_Declare(opus
		URL https://github.com/xiph/opus/releases/download/v1.5.2/opus-1.5.2.tar.gz
		URL_HASH SHA256=65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1)
	FetchContent_MakeAvailable(opus)
	set(PB_OPUS_TARGET opus)
	# chiaki includes <opus/opus.h>: expose the headers under an opus/ prefix
	set(PB_OPUS_PREFIX_INCLUDE "${CMAKE_BINARY_DIR}/_deps/opus-prefix-include")
	file(MAKE_DIRECTORY "${PB_OPUS_PREFIX_INCLUDE}")
	if(NOT EXISTS "${PB_OPUS_PREFIX_INCLUDE}/opus")
		file(CREATE_LINK "${opus_SOURCE_DIR}/include" "${PB_OPUS_PREFIX_INCLUDE}/opus" SYMBOLIC)
	endif()
	set(Opus_INCLUDE_DIRS "${PB_OPUS_PREFIX_INCLUDE};${opus_SOURCE_DIR}/include" CACHE STRING "" FORCE)
	set(Opus_LIBRARIES opus CACHE STRING "" FORCE)
else()
	find_package(Opus CONFIG QUIET)
	if(TARGET Opus::opus)
		set(PB_OPUS_TARGET Opus::opus)
	else()
		find_package(PkgConfig REQUIRED)
		pkg_check_modules(PB_OPUS REQUIRED IMPORTED_TARGET opus)
		set(PB_OPUS_TARGET PkgConfig::PB_OPUS)
	endif()
endif()

add_subdirectory("${CHIAKI_DIR}/lib" "${CMAKE_CURRENT_BINARY_DIR}/chiaki-lib" EXCLUDE_FROM_ALL)
# Certificate-chain recovery (Sony's push server): our copies of aia.c and
# aia_openssl.c also find the CA bundle when curl reports none (mobile builds).
get_target_property(PB_CHIAKI_SOURCES chiaki-lib SOURCES)
list(FILTER PB_CHIAKI_SOURCES INCLUDE REGEX "aia_openssl\\.c$")
if(PB_CHIAKI_SOURCES)
	get_target_property(PB_CHIAKI_SOURCES chiaki-lib SOURCES)
	list(FILTER PB_CHIAKI_SOURCES EXCLUDE REGEX "/aia(_openssl)?\\.c$")
	list(APPEND PB_CHIAKI_SOURCES "${PB_SRC_DIR}/pb_aia.c" "${PB_SRC_DIR}/pb_aia_openssl.c")
	set_property(TARGET chiaki-lib PROPERTY SOURCES ${PB_CHIAKI_SOURCES})
	target_include_directories(chiaki-lib PRIVATE "${CHIAKI_DIR}/lib/src")
endif()
if(IOS)
	target_include_directories(chiaki-lib PRIVATE ${PB_LIBEVENT_INCLUDE_DIRS})
	target_link_libraries(chiaki-lib event_core_static)
endif()
set(PROJECT_SOURCE_DIR "${PB_SAVED_PROJECT_SOURCE_DIR}")

#############################################################################
# PulseStream core
#############################################################################

set(PB_SOURCES
	"${PB_SRC_DIR}/pb_core.h"
	"${PB_SRC_DIR}/pb_internal.h"
	"${PB_SRC_DIR}/pb_core.c"
	"${PB_SRC_DIR}/pb_audio.c")

if(IOS)
	list(APPEND PB_SOURCES
		"${PB_SRC_DIR}/pb_video_apple.c"
		"${PB_SRC_DIR}/pb_gamepad_sdl.c") # no SDL: stubs (controllers handled by the iOS plugin)
elseif(ANDROID)
	list(APPEND PB_SOURCES
		"${PB_SRC_DIR}/pb_android.h"
		"${PB_SRC_DIR}/pb_video_android.c"
		"${PB_SRC_DIR}/pb_jni.c")
else()
	list(APPEND PB_SOURCES
		"${PB_SRC_DIR}/pb_video_ffmpeg.c"
		"${PB_SRC_DIR}/pb_gamepad_sdl.c")
	if(WIN32)
		list(APPEND PB_SOURCES "${PB_SRC_DIR}/pb_video_d3d11.cpp")
	endif()
endif()

if(IOS)
	# miniaudio uses AVAudioSession on iOS: compile it as Objective-C
	set_source_files_properties("${PB_SRC_DIR}/pb_audio.c" PROPERTIES COMPILE_OPTIONS "-xobjective-c")
endif()

if(IOS)
	# iOS apps link native code statically; the plugin force-loads it so that
	# dart:ffi finds the symbols in the process (DynamicLibrary.process()).
	add_library(playbridge_core STATIC ${PB_SOURCES})
else()
	add_library(playbridge_core SHARED ${PB_SOURCES})
endif()
set_target_properties(playbridge_core PROPERTIES
	C_VISIBILITY_PRESET hidden
	OUTPUT_NAME playbridge_core)
target_include_directories(playbridge_core PRIVATE "${PB_SRC_DIR}")
target_include_directories(playbridge_core INTERFACE "${PB_SRC_DIR}")
target_compile_definitions(playbridge_core PRIVATE PB_BUILDING_CORE)
target_link_libraries(playbridge_core PRIVATE chiaki-lib ${PB_OPUS_TARGET})

if(IOS)
	target_link_libraries(playbridge_core PRIVATE
		"-framework VideoToolbox" "-framework CoreMedia" "-framework CoreVideo"
		"-framework AudioToolbox" "-framework AVFoundation" "-framework CoreFoundation"
		"-framework Foundation")
elseif(ANDROID)
	find_library(PB_LIB_LOG log)
	find_library(PB_LIB_MEDIANDK mediandk)
	find_library(PB_LIB_ANDROID android)
	target_link_libraries(playbridge_core PRIVATE ${PB_LIB_LOG} ${PB_LIB_MEDIANDK} ${PB_LIB_ANDROID} OpenSLES)
	# 16 KB page size support (Android 15+)
	target_link_options(playbridge_core PRIVATE "-Wl,-z,max-page-size=16384")
else()
	# ---- FFmpeg (avcodec, avutil, swscale) ----
	if(FFMPEG_ROOT)
		find_path(PB_FFMPEG_INCLUDE libavcodec/avcodec.h HINTS "${FFMPEG_ROOT}/include" REQUIRED)
		foreach(comp avcodec avutil swscale)
			find_library(PB_FFMPEG_${comp} NAMES ${comp} HINTS "${FFMPEG_ROOT}/lib" REQUIRED)
			target_link_libraries(playbridge_core PRIVATE "${PB_FFMPEG_${comp}}")
		endforeach()
		target_include_directories(playbridge_core PRIVATE "${PB_FFMPEG_INCLUDE}")
	else()
		find_package(PkgConfig REQUIRED)
		pkg_check_modules(PB_FFMPEG REQUIRED IMPORTED_TARGET libavcodec libavutil libswscale)
		target_link_libraries(playbridge_core PRIVATE PkgConfig::PB_FFMPEG)
	endif()

	# ---- SDL2 (optional) ----
	if(PB_ENABLE_SDL)
		find_package(SDL2 CONFIG QUIET)
		if(TARGET SDL2::SDL2)
			target_link_libraries(playbridge_core PRIVATE SDL2::SDL2)
			target_compile_definitions(playbridge_core PRIVATE PB_HAVE_SDL)
		else()
			find_package(PkgConfig QUIET)
			if(PKG_CONFIG_FOUND)
				pkg_check_modules(PB_SDL2 QUIET IMPORTED_TARGET sdl2)
			endif()
			if(PB_SDL2_FOUND)
				target_link_libraries(playbridge_core PRIVATE PkgConfig::PB_SDL2)
				target_compile_definitions(playbridge_core PRIVATE PB_HAVE_SDL)
			else()
				message(WARNING "SDL2 not found: physical game controllers disabled on desktop")
			endif()
		endif()
	endif()

	if(UNIX)
		target_link_libraries(playbridge_core PRIVATE m ${CMAKE_DL_LIBS} pthread)
	endif()
endif()

if(MSVC)
	target_compile_definitions(playbridge_core PRIVATE _CRT_SECURE_NO_WARNINGS)
endif()
if(WIN32)
	target_link_libraries(playbridge_core PRIVATE winmm avrt d3d11 dxgi) # timeBeginPeriod, GPU presenter
endif()

install(TARGETS playbridge_core
	RUNTIME DESTINATION bin
	LIBRARY DESTINATION lib
	ARCHIVE DESTINATION lib)
