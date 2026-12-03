// SPDX-License-Identifier: AGPL-3.0-only
//
// Raw dart:ffi bindings for src/pb_core.h.

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

DynamicLibrary _open() {
  if (Platform.isWindows) return DynamicLibrary.open('playbridge_core.dll');
  // iOS: the core is linked statically into the app (force-loaded).
  if (Platform.isIOS) return DynamicLibrary.process();
  if (Platform.isMacOS) return DynamicLibrary.open('libplaybridge_core.dylib');
  return DynamicLibrary.open('libplaybridge_core.so');
}

/// Controller buttons (same values as ChiakiControllerButton).
abstract final class PBButtons {
  static const cross = 1 << 0;
  static const circle = 1 << 1;
  static const square = 1 << 2;
  static const triangle = 1 << 3;
  static const dpadLeft = 1 << 4;
  static const dpadRight = 1 << 5;
  static const dpadUp = 1 << 6;
  static const dpadDown = 1 << 7;
  static const l1 = 1 << 8;
  static const r1 = 1 << 9;
  static const l3 = 1 << 10;
  static const r3 = 1 << 11;
  static const options = 1 << 12;
  static const share = 1 << 13;
  static const touchpad = 1 << 14;
  static const ps = 1 << 15;
  static const l2 = 1 << 16;
  static const r2 = 1 << 17;
}

/// Flags for [PulseStreamCore.setRemap].
abstract final class PBStick {
  static const swap = 1 << 0;
  static const invertLeftY = 1 << 1;
  static const invertRightY = 1 << 2;
  static const invertRightX = 1 << 3;
  static const comboShortcuts = 1 << 4;
}

abstract final class PBInputSource {
  static const touchUi = 0;
  static const keyboard = 1;
  static const platform = 2;
  static const sdl = 3;
}

final class PBSessionConfigStruct extends Struct {
  external Pointer<Utf8> host;
  @Int32()
  external int ps5;
  @Array(16)
  external Array<Uint8> registKey;
  @Array(16)
  external Array<Uint8> morning;
  @Array(8)
  external Array<Uint8> psnAccountId;
  @Int32()
  external int width;
  @Int32()
  external int height;
  @Int32()
  external int fps;
  @Int32()
  external int bitrateKbps;
  @Int32()
  external int codec;
  @Int32()
  external int enableDualsense;
  @Int32()
  external int hwDecode;
  @Int32()
  external int audioEnabled;
  @Int32()
  external int audioBufferMs;
  @Double()
  external double packetLossMax;
  external Pointer<Utf8> psnToken;
  @Array(32)
  external Array<Uint8> duid;
  @Int32()
  external int usePsn;
}

final class PBStatsStruct extends Struct {
  @Int32()
  external int running;
  @Int32()
  external int width;
  @Int32()
  external int height;
  @Double()
  external double fps;
  @Double()
  external double bitrateMbps;
  @Int32()
  external int framesLost;
  @Double()
  external double rttMs;
  @Double()
  external double audioLatencyMs;
}

typedef PBEventCallbackNative = Void Function(Int32 type, Pointer<Utf8> json);

class PBBindings {
  PBBindings() : _lib = _open() {
    init = _lib.lookupFunction<Int32 Function(Pointer<NativeFunction<PBEventCallbackNative>>, Uint32),
        int Function(Pointer<NativeFunction<PBEventCallbackNative>>, int)>('pb_init');
    setLogMask = _lib.lookupFunction<Void Function(Uint32), void Function(int)>('pb_set_log_mask');
    free = _lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('pb_free');
    version = _lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('pb_version');
    setCaFile = _lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('pb_set_ca_file');
    errorString = _lib.lookupFunction<Pointer<Utf8> Function(Int32), Pointer<Utf8> Function(int)>('pb_error_string');

    discoveryStart = _lib.lookupFunction<Int32 Function(), int Function()>('pb_discovery_start');
    discoveryStop = _lib.lookupFunction<Void Function(), void Function()>('pb_discovery_stop');
    discoveryAddHost =
        _lib.lookupFunction<Int32 Function(Pointer<Utf8>), int Function(Pointer<Utf8>)>('pb_discovery_add_host');
    discoveryClearHosts = _lib.lookupFunction<Void Function(), void Function()>('pb_discovery_clear_hosts');
    wakeup = _lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Uint8>, Int32),
        int Function(Pointer<Utf8>, Pointer<Uint8>, int)>('pb_wakeup');

    registStart = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32, Pointer<Uint8>, Pointer<Utf8>, Uint32, Int32),
        int Function(Pointer<Utf8>, int, Pointer<Uint8>, Pointer<Utf8>, int, int)>('pb_regist_start');
    registCancel = _lib.lookupFunction<Void Function(), void Function()>('pb_regist_cancel');
    psnListDevices =
        _lib.lookupFunction<Int32 Function(Pointer<Utf8>), int Function(Pointer<Utf8>)>('pb_psn_list_devices');

    sessionStart = _lib.lookupFunction<Int32 Function(Pointer<PBSessionConfigStruct>),
        int Function(Pointer<PBSessionConfigStruct>)>('pb_session_start');
    sessionStop = _lib.lookupFunction<Void Function(), void Function()>('pb_session_stop');
    sessionSetLoginPin =
        _lib.lookupFunction<Int32 Function(Pointer<Utf8>), int Function(Pointer<Utf8>)>('pb_session_set_login_pin');
    sessionGoHome = _lib.lookupFunction<Void Function(), void Function()>('pb_session_go_home');
    sessionSleepConsole = _lib.lookupFunction<Void Function(), void Function()>('pb_session_sleep_console');
    sessionRequestIdr = _lib.lookupFunction<Void Function(), void Function()>('pb_session_request_idr');
    sessionKeyboardSetText = _lib
        .lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('pb_session_keyboard_set_text');
    sessionKeyboardAccept = _lib.lookupFunction<Void Function(), void Function()>('pb_session_keyboard_accept');
    sessionKeyboardReject = _lib.lookupFunction<Void Function(), void Function()>('pb_session_keyboard_reject');
    sessionGetStats = _lib.lookupFunction<Void Function(Pointer<PBStatsStruct>), void Function(Pointer<PBStatsStruct>)>(
        'pb_session_get_stats');

    inputSetState = _lib.lookupFunction<Void Function(Int32, Uint32, Uint8, Uint8, Int16, Int16, Int16, Int16),
        void Function(int, int, int, int, int, int, int, int)>('pb_input_set_state');
    inputTouch = _lib.lookupFunction<Int32 Function(Int32, Int32, Uint16, Uint16), int Function(int, int, int, int)>(
        'pb_input_touch');
    inputMotion = _lib.lookupFunction<Void Function(Float, Float, Float, Float, Float, Float),
        void Function(double, double, double, double, double, double)>('pb_input_motion');
    inputSetRemap = _lib.lookupFunction<Void Function(Pointer<Int8>, Int32, Uint32), void Function(Pointer<Int8>, int, int)>(
      'pb_input_set_remap',
    );
    if (Platform.isWindows) {
      videoSetFsr = _lib.lookupFunction<Void Function(Int32, Int32, Float), void Function(int, int, double)>(
          'pb_video_d3d11_set_fsr');
      videoSetFramegen = _lib.lookupFunction<Void Function(Int32, Float), void Function(int, double)>(
          'pb_video_d3d11_set_framegen');
      videoSetDeband = _lib.lookupFunction<Void Function(Int32), void Function(int)>('pb_video_d3d11_set_deband');
    }
    try {
      videoSetLowLatency = _lib.lookupFunction<Void Function(Int32), void Function(int)>('pb_video_set_low_latency');
    } catch (_) {}
    inputNavState = _lib.lookupFunction<Uint32 Function(), int Function()>('pb_input_nav_state');
    inputSetAim = _lib.lookupFunction<Void Function(Int32, Float), void Function(int, double)>('pb_input_set_aim');
    videoAcquireFrame = _lib
        .lookupFunction<
          Int32 Function(Pointer<Pointer<Uint8>>, Pointer<Int32>, Pointer<Int32>),
          int Function(Pointer<Pointer<Uint8>>, Pointer<Int32>, Pointer<Int32>)
        >('pb_video_acquire_frame');
    videoReleaseFrame = _lib.lookupFunction<Void Function(), void Function()>('pb_video_release_frame');
    inputSetRumbleEnabled =
        _lib.lookupFunction<Void Function(Int32), void Function(int)>('pb_input_set_rumble_enabled');
    inputSetTriggersEnabled =
        _lib.lookupFunction<Void Function(Int32), void Function(int)>('pb_input_set_triggers_enabled');

    audioSetVolume = _lib.lookupFunction<Void Function(Float), void Function(double)>('pb_audio_set_volume');
    audioSetMuted = _lib.lookupFunction<Void Function(Int32), void Function(int)>('pb_audio_set_muted');
    micSetEnabled = _lib.lookupFunction<Int32 Function(Int32), int Function(int)>('pb_mic_set_enabled');
  }

  final DynamicLibrary _lib;

  late final int Function(Pointer<NativeFunction<PBEventCallbackNative>>, int) init;
  late final void Function(int) setLogMask;
  late final void Function(Pointer<Void>) free;
  late final Pointer<Utf8> Function() version;
  late final Pointer<Utf8> Function(int) errorString;
  late final void Function(Pointer<Utf8>) setCaFile;

  late final int Function() discoveryStart;
  late final void Function() discoveryStop;
  late final int Function(Pointer<Utf8>) discoveryAddHost;
  late final void Function() discoveryClearHosts;
  late final int Function(Pointer<Utf8>, Pointer<Uint8>, int) wakeup;

  late final int Function(Pointer<Utf8>, int, Pointer<Uint8>, Pointer<Utf8>, int, int) registStart;
  late final void Function() registCancel;
  late final int Function(Pointer<Utf8>) psnListDevices;

  late final int Function(Pointer<PBSessionConfigStruct>) sessionStart;
  late final void Function() sessionStop;
  late final int Function(Pointer<Utf8>) sessionSetLoginPin;
  late final void Function() sessionGoHome;
  late final void Function() sessionSleepConsole;
  late final void Function() sessionRequestIdr;
  late final void Function(Pointer<Utf8>) sessionKeyboardSetText;
  late final void Function() sessionKeyboardAccept;
  late final void Function() sessionKeyboardReject;
  late final void Function(Pointer<PBStatsStruct>) sessionGetStats;

  late final void Function(int, int, int, int, int, int, int, int) inputSetState;
  late final int Function() inputNavState;
  void Function(int, int, double)? videoSetFsr;
  void Function(int, double)? videoSetFramegen;
  void Function(int)? videoSetDeband;
  void Function(int)? videoSetLowLatency;
  late final int Function(int, int, int, int) inputTouch;
  late final void Function(double, double, double, double, double, double) inputMotion;
  late final void Function(int) inputSetRumbleEnabled;
  late final void Function(int) inputSetTriggersEnabled;
  late final void Function(Pointer<Int8>, int, int) inputSetRemap;
  late final void Function(int, double) inputSetAim;
  late final int Function(Pointer<Pointer<Uint8>>, Pointer<Int32>, Pointer<Int32>) videoAcquireFrame;
  late final void Function() videoReleaseFrame;

  late final void Function(double) audioSetVolume;
  late final void Function(int) audioSetMuted;
  late final int Function(int) micSetEnabled;
}

/// PSCStartConfig (pb_cloud.c).
final class PSCStartConfigStruct extends Struct {
  external Pointer<Utf8> serviceType;
  external Pointer<Utf8> gameIdentifier;
  external Pointer<Utf8> gameName;
  external Pointer<Utf8> npsso;
  external Pointer<Utf8> storeCountry;
  external Pointer<Utf8> storeLang;
  external Pointer<Utf8> ownedEntitlementId;
  external Pointer<Utf8> ownedPlatform;
  external Pointer<Utf8> forcedDatacenter;
  external Pointer<Utf8> gameLanguage;
  @Int32()
  external int catalogIsForeign;
  @Int32()
  external int resolution;
  @Int32()
  external int bitrateKbps;
  @Int32()
  external int hwDecode;
  @Int32()
  external int audioBufferMs;
}

/// libpscloud: PS Cloud (Android, Windows, iPhone). Null when missing.
class PSCBindings {
  PSCBindings._(DynamicLibrary lib, DynamicLibrary core) {
    final bridge = core.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('pb_cloud_bridge');
    final init = lib.lookupFunction<Int32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('psc_init');
    initOk = init(bridge(), 0x07) == 0;
    catalogFetch = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int)>('psc_catalog_fetch');
    catalogInvalidate =
        lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('psc_catalog_invalidate');
    start = lib.lookupFunction<Int32 Function(Pointer<PSCStartConfigStruct>), int Function(Pointer<PSCStartConfigStruct>)>(
        'psc_start');
    stop = lib.lookupFunction<Void Function(), void Function()>('psc_stop');
    goHome = lib.lookupFunction<Void Function(), void Function()>('psc_go_home');
  }

  static PSCBindings? open() {
    try {
      final DynamicLibrary lib;
      if (Platform.isWindows) {
        lib = DynamicLibrary.open('pscloud.dll');
      } else if (Platform.isAndroid) {
        lib = DynamicLibrary.open('libpscloud.so');
      } else if (Platform.isIOS) {
        lib = DynamicLibrary.process(); // linked statically, like the core
      } else {
        return null;
      }
      final b = PSCBindings._(lib, _open());
      return b.initOk ? b : null;
    } catch (_) {
      return null;
    }
  }

  late final bool initOk;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int) catalogFetch;
  late final void Function(Pointer<Utf8>) catalogInvalidate;
  late final int Function(Pointer<PSCStartConfigStruct>) start;
  late final void Function() stop;
  late final void Function() goHome;
}
