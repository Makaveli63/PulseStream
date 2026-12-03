#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds the PulseStream native core for iOS (arm64) as one static library,
# packages/playbridge_core/ios/Frameworks/libpbcore.a, force-loaded by the
# plugin. Needs a Mac with Xcode, CMake, Ninja, protoc and `pip install protobuf`.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
BUILD="$ROOT/build-core-ios"
OUT="$ROOT/packages/playbridge_core/ios/Frameworks"
mkdir -p "$OUT"

cmake -S packages/playbridge_core/src -B "$BUILD" -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DPython3_EXECUTABLE="$(command -v python3)" \
  -DPROTOC="$(command -v protoc)" \
  -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
  -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5

cmake --build "$BUILD" --target playbridge_core pscloud -j "$(sysctl -n hw.ncpu)"

# One static library with everything (core, libchiaki and its dependencies)
LIBS=$(find "$BUILD" -name "*.a" -not -path "*/CMakeFiles/*" -not -path "*/OpenSSL-ExternalProject-prefix/*" | sort)
echo "Merging:"; echo "$LIBS"
libtool -static -o "$OUT/libpbcore.a" $LIBS 2> >(grep -v "same member name" >&2 || true)
ls -la "$OUT/libpbcore.a"
nm -gU "$OUT/libpbcore.a" 2>/dev/null | grep -c " _pb_" || true
