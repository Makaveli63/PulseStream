# SPDX-License-Identifier: AGPL-3.0-only
Pod::Spec.new do |s|
  s.name             = 'playbridge_core'
  s.version          = '0.1.0'
  s.summary          = 'PulseStream native core (PS4/PS5 Remote Play via libchiaki).'
  s.description      = 'Remote Play protocol (libchiaki), VideoToolbox decoding, audio and controllers.'
  s.homepage         = 'https://github.com/Makaveli63/PulseStream'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'PulseStream' => 'pulsestream@users.noreply.github.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.{h,m}'
  s.public_header_files = 'Classes/**/*.h'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.frameworks = 'VideoToolbox', 'CoreMedia', 'CoreVideo', 'AudioToolbox', 'AVFoundation',
                 'GameController', 'CoreHaptics', 'SystemConfiguration', 'Security', 'UIKit',
                 'CoreMotion', 'CoreImage', 'Photos', 'Metal', 'IOSurface'
  s.libraries = 'z', 'resolv', 'c++'

  # Static native core built by scripts/build_core_ios.sh (libchiaki, OpenSSL,
  # libevent, opus, curl, json-c, miniupnpc...). It is force-loaded into the
  # app so that dart:ffi can find its symbols with DynamicLibrary.process().
  s.vendored_libraries = 'Frameworks/libpbcore.a'
  s.user_target_xcconfig = {
    'OTHER_LDFLAGS' => '$(inherited) -force_load "${PODS_ROOT}/../.symlinks/plugins/playbridge_core/ios/Frameworks/libpbcore.a"'
  }
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386 x86_64',
                            'HEADER_SEARCH_PATHS' => '"${PODS_TARGET_SRCROOT}/../src"' }
end
