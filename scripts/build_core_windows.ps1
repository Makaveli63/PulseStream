# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds the PulseStream native core (libchiaki + PulseStream) on Windows with
# clang-cl + Ninja, then gathers every runtime DLL into $InstallDir\bin.
# Afterwards:  $env:PLAYBRIDGE_CORE_DIR = "<repo>\core-install"; flutter build windows
#
# Requirements: Visual Studio 2022 (C++ + Clang tools), CMake, Ninja, Python 3
# with `pip install protobuf`, protoc in PATH, vcpkg (VCPKG_ROOT) and a shared
# FFmpeg build (e.g. BtbN "win64-lgpl-shared") extracted to $FfmpegDir.
# Run from a "x64 Native Tools" / Developer PowerShell.

param(
  [string]$BuildDir = "build-core",
  [string]$InstallDir = "core-install",
  [string]$FfmpegDir = "deps\ffmpeg",
  [string]$VcpkgRoot = $env:VCPKG_ROOT,
  [string]$VcpkgInstalled = "vcpkg_installed"
)

$ErrorActionPreference = "Stop"
$root = Resolve-Path "$PSScriptRoot\.."
Set-Location $root

if (-not $VcpkgRoot) { throw "VCPKG_ROOT is not set" }
$FfmpegDir = (Resolve-Path $FfmpegDir).Path
# Use the same Python as the one where `pip install protobuf` was run
# (the nanopb generator imports google.protobuf).
$Python = (Get-Command python).Source
Write-Host "Python: $Python"

cmake -S packages/playbridge_core/src -B $BuildDir -G Ninja `
  -DCMAKE_BUILD_TYPE=Release `
  -DCMAKE_C_COMPILER=clang-cl -DCMAKE_CXX_COMPILER=clang-cl `
  "-DCMAKE_TOOLCHAIN_FILE=$VcpkgRoot\scripts\buildsystems\vcpkg.cmake" `
  -DVCPKG_TARGET_TRIPLET=x64-windows `
  "-DVCPKG_MANIFEST_DIR=$root\ci\windows" `
  "-DVCPKG_INSTALLED_DIR=$root\$VcpkgInstalled" `
  "-DFFMPEG_ROOT=$FfmpegDir" `
  "-DPython3_EXECUTABLE=$Python" `
  "-DCMAKE_INSTALL_PREFIX=$root\$InstallDir"
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed" }

cmake --build $BuildDir --target playbridge_core pscloud
if ($LASTEXITCODE -ne 0) { throw "Build failed" }
cmake --install $BuildDir
if ($LASTEXITCODE -ne 0) { throw "Install failed" }

# Runtime dependencies next to playbridge_core.dll
$bin = Join-Path $root "$InstallDir\bin"
Copy-Item "$FfmpegDir\bin\*.dll" $bin -Force
Copy-Item "$root\$VcpkgInstalled\x64-windows\bin\*.dll" $bin -Force
Write-Host "Native core ready in $root\$InstallDir"
