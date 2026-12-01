# SPDX-License-Identifier: AGPL-3.0-only
#
# iOS dependencies built from source: OpenSSL (static, ios64-xcrun) and
# libevent (needed by chiaki's PSN hole punching on non-Android systems).

include(ExternalProject)
include(FetchContent)

# ---------------------------------------------------------------- OpenSSL
set(OPENSSL_INSTALL_DIR "${CMAKE_CURRENT_BINARY_DIR}/openssl-ios")
find_program(MAKE_EXE NAMES gmake make REQUIRED)
ExternalProject_Add(OpenSSL-ExternalProject
	URL https://www.openssl.org/source/openssl-1.1.1w.tar.gz
	URL_HASH SHA256=cf3098950cb4d853ad95c0841f1f9c6d3dc102dccfcacd521d93925208b76ac8
	INSTALL_DIR "${OPENSSL_INSTALL_DIR}"
	BUILD_IN_SOURCE 1
	CONFIGURE_COMMAND ${CMAKE_COMMAND} -E env --unset=CC --unset=CFLAGS --unset=LDFLAGS
		./Configure ios64-xcrun no-shared no-tests no-ui-console "--prefix=<INSTALL_DIR>"
		-mios-version-min=${CMAKE_OSX_DEPLOYMENT_TARGET}
	BUILD_COMMAND "${MAKE_EXE}" -j4 build_libs
	INSTALL_COMMAND "${MAKE_EXE}" install_dev
	BUILD_BYPRODUCTS "${OPENSSL_INSTALL_DIR}/lib/libcrypto.a" "${OPENSSL_INSTALL_DIR}/lib/libssl.a")
file(MAKE_DIRECTORY "${OPENSSL_INSTALL_DIR}/include")

add_library(OpenSSL_Crypto INTERFACE)
add_dependencies(OpenSSL_Crypto OpenSSL-ExternalProject)
target_include_directories(OpenSSL_Crypto INTERFACE "${OPENSSL_INSTALL_DIR}/include")
target_link_libraries(OpenSSL_Crypto INTERFACE "${OPENSSL_INSTALL_DIR}/lib/libssl.a" "${OPENSSL_INSTALL_DIR}/lib/libcrypto.a")

if(NOT TARGET OpenSSL::Crypto)
	add_library(OpenSSL::Crypto INTERFACE IMPORTED GLOBAL)
	set_property(TARGET OpenSSL::Crypto PROPERTY INTERFACE_INCLUDE_DIRECTORIES "${OPENSSL_INSTALL_DIR}/include")
	set_property(TARGET OpenSSL::Crypto PROPERTY INTERFACE_LINK_LIBRARIES "${OPENSSL_INSTALL_DIR}/lib/libcrypto.a")
	add_dependencies(OpenSSL::Crypto OpenSSL-ExternalProject)
endif()
if(NOT TARGET OpenSSL::SSL)
	add_library(OpenSSL::SSL INTERFACE IMPORTED GLOBAL)
	set_property(TARGET OpenSSL::SSL PROPERTY INTERFACE_INCLUDE_DIRECTORIES "${OPENSSL_INSTALL_DIR}/include")
	set_property(TARGET OpenSSL::SSL PROPERTY INTERFACE_LINK_LIBRARIES "${OPENSSL_INSTALL_DIR}/lib/libssl.a;OpenSSL::Crypto")
	add_dependencies(OpenSSL::SSL OpenSSL-ExternalProject)
endif()
set(OPENSSL_FOUND TRUE CACHE BOOL "" FORCE)
set(OpenSSL_FOUND TRUE CACHE BOOL "" FORCE)
set(OPENSSL_VERSION "1.1.1w" CACHE STRING "" FORCE)
set(OPENSSL_INCLUDE_DIR "${OPENSSL_INSTALL_DIR}/include" CACHE PATH "" FORCE)
set(OPENSSL_CRYPTO_LIBRARY "${OPENSSL_INSTALL_DIR}/lib/libcrypto.a" CACHE FILEPATH "" FORCE)
set(OPENSSL_SSL_LIBRARY "${OPENSSL_INSTALL_DIR}/lib/libssl.a" CACHE FILEPATH "" FORCE)

# --------------------------------------------------------------- libevent
set(EVENT__LIBRARY_TYPE STATIC CACHE STRING "" FORCE)
foreach(opt EVENT__DISABLE_OPENSSL EVENT__DISABLE_MBEDTLS EVENT__DISABLE_TESTS EVENT__DISABLE_REGRESS
		EVENT__DISABLE_SAMPLES EVENT__DISABLE_BENCHMARK EVENT__DISABLE_DEBUG_MODE)
	set(${opt} ON CACHE BOOL "" FORCE)
endforeach()
FetchContent_Declare(libevent
	URL https://github.com/libevent/libevent/releases/download/release-2.1.12-stable/libevent-2.1.12-stable.tar.gz)
FetchContent_MakeAvailable(libevent)
set(PB_LIBEVENT_INCLUDE_DIRS "${libevent_SOURCE_DIR}/include" "${libevent_BINARY_DIR}/include")
