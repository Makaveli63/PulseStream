// SPDX-License-Identifier: AGPL-3.0-only
//
// High level Dart API over the native PulseStream core.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import 'bindings.dart';

/// Console found on the network by discovery.
class DiscoveredHost {
  DiscoveredHost({
    required this.address,
    required this.state,
    required this.name,
    required this.hostId,
    required this.ps5,
    required this.systemVersion,
    this.runningAppName,
    this.runningAppTitleId,
  });

  factory DiscoveredHost.fromJson(Map<String, dynamic> j) => DiscoveredHost(
        address: j['addr'] as String? ?? '',
        state: j['state'] as String? ?? 'unknown',
        name: j['name'] as String? ?? 'PlayStation',
        hostId: j['id'] as String? ?? '',
        ps5: j['ps5'] as bool? ?? false,
        systemVersion: j['system_version'] as String? ?? '',
        runningAppName: j['app_name'] as String?,
        runningAppTitleId: j['app_titleid'] as String?,
      );

  final String address;

  /// "ready", "standby" or "unknown"
  final String state;
  final String name;

  /// Hex MAC address of the console, used to match registered consoles.
  final String hostId;
  final bool ps5;
  final String systemVersion;
  final String? runningAppName;
  final String? runningAppTitleId;

  bool get isReady => state == 'ready';
  bool get isStandby => state == 'standby';
}

/// Result of a registration (pairing) attempt.
class RegistResult {
  RegistResult(this.json);

  final Map<String, dynamic> json;

  bool get ok => json['ok'] as bool? ?? false;
  bool get canceled => json['canceled'] as bool? ?? false;
  bool get ps5 => json['ps5'] as bool? ?? false;
  int get target => json['target'] as int? ?? 0;
  String get nickname => json['nickname'] as String? ?? '';
  String get mac => json['mac'] as String? ?? '';
  String get registKeyHex => json['regist_key'] as String? ?? '';
  String get morningHex => json['morning'] as String? ?? '';
}

/// Events coming from a running stream.
class SessionEvent {
  SessionEvent(this.json);

  final Map<String, dynamic> json;

  String get type => json['type'] as String? ?? '';
  T? get<T>(String key) => json[key] as T?;
}

class StreamStats {
  const StreamStats({
    this.running = false,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.bitrateMbps = 0,
    this.framesLost = 0,
    this.rttMs = 0,
    this.audioLatencyMs = 0,
  });

  final bool running;
  final int width;
  final int height;
  final double fps;
  final double bitrateMbps;
  final int framesLost;
  final double rttMs;
  final double audioLatencyMs;
}

class LogLine {
  LogLine(this.level, this.message) : time = DateTime.now();

  final int level;
  final String message;
  final DateTime time;

  bool get isError => level == 1;
  bool get isWarning => level == 2;
}

enum VideoCodec { h264, h265, h265Hdr }

/// Console attached to the PSN account (Remote Play over the Internet).
class PsnDevice {
  PsnDevice.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String? ?? 'PlayStation',
        duidHex = j['duid'] as String? ?? '',
        ps5 = j['ps5'] as bool? ?? true,
        remotePlayEnabled = j['remoteplay'] as bool? ?? true;

  final String name;
  final String duidHex;
  final bool ps5;
  final bool remotePlayEnabled;
}

class PsnDeviceList {
  PsnDeviceList(this.devices, this.error);
  final List<PsnDevice> devices;
  final String? error;
}

class SessionConfig {
  const SessionConfig({
    required this.host,
    required this.ps5,
    required this.registKey,
    required this.morning,
    this.psnAccountId,
    this.width = 1280,
    this.height = 720,
    this.fps = 60,
    this.bitrateKbps = 0,
    this.codec = VideoCodec.h264,
    this.dualSense = true,
    this.hardwareDecode = true,
    this.audio = true,
    this.audioBufferMs = 60,
    this.packetLossMax = 0,
    this.psnToken,
    this.duid,
  });

  /// Connect through PlayStation Network instead of the local network.
  SessionConfig.psn({
    required this.psnToken,
    required Uint8List this.duid,
    required this.ps5,
    required this.psnAccountId,
    this.width = 1280,
    this.height = 720,
    this.fps = 60,
    this.bitrateKbps = 0,
    this.codec = VideoCodec.h264,
    this.dualSense = true,
    this.hardwareDecode = true,
    this.audio = true,
    this.audioBufferMs = 80,
    this.packetLossMax = 0,
  })  : host = '',
        registKey = Uint8List(16),
        morning = Uint8List(16);

  final String? psnToken;
  final Uint8List? duid;
  bool get viaPsn => psnToken != null && duid != null;

  final String host;
  final bool ps5;
  final Uint8List registKey; // 16 bytes
  final Uint8List morning; // 16 bytes
  final Uint8List? psnAccountId; // 8 bytes
  final int width;
  final int height;
  final int fps;
  final int bitrateKbps;
  final VideoCodec codec;
  /// Highest packet loss reported to the console (0 = chiaki default 5 %).
  /// The console lowers its bitrate live from these reports: a higher cap
  /// lets it react to a weak Internet / 4G-5G link without restarting.
  final double packetLossMax;
  final bool dualSense;
  final bool hardwareDecode;
  final bool audio;
  final int audioBufferMs;
}

/// Error raised when a native call fails.
class PulseStreamException implements Exception {
  PulseStreamException(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'PulseStreamException($code): $message';
}

/// Singleton entry point.
class PulseStreamCore {
  PulseStreamCore._();

  static final PulseStreamCore instance = PulseStreamCore._();

  static const _channel = MethodChannel('playbridge_core');

  late final PBBindings _b;
  NativeCallable<PBEventCallbackNative>? _callable;
  bool _ready = false;

  final _logs = StreamController<LogLine>.broadcast();
  final _discovery = StreamController<List<DiscoveredHost>>.broadcast();
  final _regist = StreamController<RegistResult>.broadcast();
  final _session = StreamController<SessionEvent>.broadcast();
  final _psn = StreamController<PsnDeviceList>.broadcast();
  final _cloud = StreamController<Map<String, dynamic>>.broadcast();
  PSCBindings? _psc;
  bool _pscTried = false;
  bool _cloudRunning = false;

  /// libpscloud (PS Cloud), loaded on first use. Null where unavailable.
  PSCBindings? get _cloudLib {
    if (!_pscTried && _ready) {
      _pscTried = true;
      _psc = PSCBindings.open();
    }
    return _psc;
  }

  /// PS Cloud (PS Plus Premium) is available on this platform.
  bool get cloudAvailable => _cloudLib != null;

  /// Catalog answers: {"type":"catalog","data":{...}} | {"type":"catalog_error","error":str}.
  Stream<Map<String, dynamic>> get cloudEvents => _cloud.stream;

  /// Answers to [listPsnDevices].
  Stream<PsnDeviceList> get psnDevices => _psn.stream;

  Stream<LogLine> get logs => _logs.stream;

  /// Each event carries the hosts seen by one probe (broadcast or unicast).
  Stream<List<DiscoveredHost>> get discovery => _discovery.stream;
  Stream<RegistResult> get registResults => _regist.stream;
  Stream<SessionEvent> get sessionEvents => _session.stream;

  bool get isReady => _ready;

  String get version => _ready ? _b.version().toDartString() : '?';

  /// Loads the native library and initialises libchiaki.
  void init({bool verbose = false}) {
    if (_ready) return;
    _b = PBBindings();
    _callable = NativeCallable<PBEventCallbackNative>.listener(_onEvent);
    final mask = verbose ? 0x1f : 0x07;
    final err = _b.init(_callable!.nativeFunction, mask);
    if (err != 0) {
      throw PulseStreamException(err, _b.errorString(err).toDartString());
    }
    _ready = true;
  }

  void setVerboseLogs(bool verbose) => _b.setLogMask(verbose ? 0x1f : 0x07);

  void _onEvent(int type, Pointer<Utf8> json) {
    final String text;
    try {
      text = json.toDartString();
    } finally {
      _b.free(json.cast());
    }
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (type) {
      case 0:
        _logs.add(LogLine(data['level'] as int? ?? 4, data['msg'] as String? ?? ''));
      case 1:
        final hosts = (data['hosts'] as List? ?? const [])
            .map((h) => DiscoveredHost.fromJson(h as Map<String, dynamic>))
            .toList();
        _discovery.add(hosts);
      case 2:
        _regist.add(RegistResult(data));
      case 3:
        final ev = SessionEvent(data);
        if (ev.type == 'rumble') {
          _channel.invokeMethod('rumble', {
            'left': ev.get<int>('left') ?? 0,
            'right': ev.get<int>('right') ?? 0,
            'phone': phoneHaptics,
          });
        } else if (ev.type == 'triggers' && Platform.isIOS) {
          // desktop: applied natively through SDL; Android has no API for it
          _channel.invokeMethod('triggers', {
            'type_left': ev.get<int>('type_left') ?? 5,
            'type_right': ev.get<int>('type_right') ?? 5,
            'left': _hex(ev.get<String>('left')),
            'right': _hex(ev.get<String>('right')),
          });
        }
        _session.add(ev);
      case 5:
        _cloud.add(data);
      case 4:
        _psn.add(PsnDeviceList(
          (data['devices'] as List? ?? const [])
              .map((d) => PsnDevice.fromJson(d as Map<String, dynamic>))
              .toList(),
          data['error'] as String?,
        ));
    }
  }

  void _check(int err) {
    if (err != 0) throw PulseStreamException(err, _b.errorString(err).toDartString());
  }

  // ---------------------------------------------------------------- discovery

  void startDiscovery() => _check(_b.discoveryStart());
  void stopDiscovery() => _b.discoveryStop();

  void addDiscoveryHost(String host) => using((arena) {
        _check(_b.discoveryAddHost(host.toNativeUtf8(allocator: arena)));
      });

  void clearDiscoveryHosts() => _b.discoveryClearHosts();

  /// Wakes a console in rest mode.
  void wakeup(String host, Uint8List registKey, {required bool ps5}) => using((arena) {
        final key = arena<Uint8>(16);
        key.asTypedList(16).setAll(0, registKey.take(16));
        _check(_b.wakeup(host.toNativeUtf8(allocator: arena), key, ps5 ? 1 : 0));
      });

  // -------------------------------------------------------------- registration

  /// Pairs with a console. [target]: 1000100 PS5, 1000 PS4 >= 8.0, 900 PS4 7.x, 800 PS4 < 7.
  void startRegistration({
    required String host,
    required int target,
    required int pin,
    Uint8List? psnAccountId,
    String? psnOnlineId,
    bool broadcast = false,
  }) =>
      using((arena) {
        Pointer<Uint8> account = nullptr;
        if (psnAccountId != null) {
          account = arena<Uint8>(8);
          account.asTypedList(8).setAll(0, psnAccountId.take(8));
        }
        final online = (psnOnlineId == null || psnOnlineId.isEmpty) ? nullptr : psnOnlineId.toNativeUtf8(allocator: arena);
        _check(_b.registStart(host.toNativeUtf8(allocator: arena), target, account, online, pin, broadcast ? 1 : 0));
      });

  void cancelRegistration() => _b.registCancel();

  // ---------------------------------------------------------------------- PSN

  /// Asks PSN for the account's consoles; the answer arrives on [psnDevices].
  void listPsnDevices(String accessToken) => using((arena) {
        _check(_b.psnListDevices(accessToken.toNativeUtf8(allocator: arena)));
      });

  // ------------------------------------------------------------------ session

  void startSession(SessionConfig c) => using((arena) {
        final cfg = arena<PBSessionConfigStruct>();
        cfg.ref.host = c.host.toNativeUtf8(allocator: arena);
        cfg.ref.ps5 = c.ps5 ? 1 : 0;
        for (var i = 0; i < 16; i++) {
          cfg.ref.registKey[i] = i < c.registKey.length ? c.registKey[i] : 0;
          cfg.ref.morning[i] = i < c.morning.length ? c.morning[i] : 0;
        }
        for (var i = 0; i < 8; i++) {
          final id = c.psnAccountId;
          cfg.ref.psnAccountId[i] = (id != null && i < id.length) ? id[i] : 0;
        }
        cfg.ref.width = c.width;
        cfg.ref.height = c.height;
        cfg.ref.fps = c.fps;
        cfg.ref.bitrateKbps = c.bitrateKbps;
        cfg.ref.codec = c.codec.index;
        cfg.ref.enableDualsense = c.dualSense ? 1 : 0;
        cfg.ref.hwDecode = c.hardwareDecode ? 1 : 0;
        cfg.ref.audioEnabled = c.audio ? 1 : 0;
        cfg.ref.audioBufferMs = c.audioBufferMs;
        cfg.ref.packetLossMax = c.packetLossMax;
        final duid = c.duid;
        if (c.viaPsn && duid != null) {
          cfg.ref.psnToken = c.psnToken!.toNativeUtf8(allocator: arena);
          for (var i = 0; i < 32; i++) {
            cfg.ref.duid[i] = i < duid.length ? duid[i] : 0;
          }
          cfg.ref.usePsn = 1;
        } else {
          cfg.ref.psnToken = nullptr;
          cfg.ref.usePsn = 0;
        }
        _check(_b.sessionStart(cfg));
      });

  void stopSession() {
    if (_cloudRunning) {
      _cloudRunning = false;
      _psc?.stop();
    }
    _b.sessionStop();
  }

  // ----------------------------------------------------------------- PS Cloud

  /// Loads the cloud catalog; the answer arrives on [cloudEvents].
  bool fetchCloudCatalog({required String npsso, required String locale, required String cacheDir, bool force = false}) {
    final lib = _cloudLib;
    if (lib == null) return false;
    return using((arena) =>
        lib.catalogFetch(npsso.toNativeUtf8(allocator: arena), locale.toNativeUtf8(allocator: arena),
            cacheDir.toNativeUtf8(allocator: arena), force ? 1 : 0) >=
        0);
  }

  void invalidateCloudCatalog(String cacheDir) =>
      using((arena) => _cloudLib?.catalogInvalidate(cacheDir.toNativeUtf8(allocator: arena)));

  /// Allocates a cloud machine and streams [gameIdentifier]. Progress
  /// ("cloud_progress"), "connected" and "quit" arrive on [sessionEvents].
  void startCloud({
    required String serviceType,
    required String gameIdentifier,
    required String gameName,
    required String npsso,
    String storeCountry = '',
    String storeLang = '',
    String ownedEntitlementId = '',
    String ownedPlatform = '',
    String datacenter = '',
    String language = 'en-US',
    bool catalogIsForeign = false,
    int resolution = 1080,
    int bitrateKbps = 15000,
    bool hardwareDecode = true,
    int audioBufferMs = 80,
  }) {
    final lib = _cloudLib;
    if (lib == null) throw PulseStreamException(-1, 'PS Cloud indisponible sur cet appareil');
    using((arena) {
      Pointer<Utf8> str(String v) => v.toNativeUtf8(allocator: arena);
      final c = arena<PSCStartConfigStruct>();
      c.ref.serviceType = str(serviceType);
      c.ref.gameIdentifier = str(gameIdentifier);
      c.ref.gameName = str(gameName);
      c.ref.npsso = str(npsso);
      c.ref.storeCountry = str(storeCountry);
      c.ref.storeLang = str(storeLang);
      c.ref.ownedEntitlementId = str(ownedEntitlementId);
      c.ref.ownedPlatform = str(ownedPlatform);
      c.ref.forcedDatacenter = str(datacenter);
      c.ref.gameLanguage = str(language);
      c.ref.catalogIsForeign = catalogIsForeign ? 1 : 0;
      c.ref.resolution = resolution;
      c.ref.bitrateKbps = bitrateKbps;
      c.ref.hwDecode = hardwareDecode ? 1 : 0;
      c.ref.audioBufferMs = audioBufferMs;
      final err = lib.start(c);
      if (err != 0) throw PulseStreamException(err, 'Démarrage PS Cloud impossible');
    });
    _cloudRunning = true;
  }

  void setLoginPin(String pin) => using((arena) {
        _check(_b.sessionSetLoginPin(pin.toNativeUtf8(allocator: arena)));
      });

  void goHome() => _cloudRunning ? _psc?.goHome() : _b.sessionGoHome();
  void sleepConsole() => _b.sessionSleepConsole();
  void requestKeyframe() => _b.sessionRequestIdr();

  void keyboardSetText(String text) => using((arena) {
        _b.sessionKeyboardSetText(text.toNativeUtf8(allocator: arena));
      });
  void keyboardAccept() => _b.sessionKeyboardAccept();
  void keyboardReject() => _b.sessionKeyboardReject();

  StreamStats stats() => using((arena) {
        final s = arena<PBStatsStruct>();
        _b.sessionGetStats(s);
        return StreamStats(
          running: s.ref.running != 0,
          width: s.ref.width,
          height: s.ref.height,
          fps: s.ref.fps,
          bitrateMbps: s.ref.bitrateMbps,
          framesLost: s.ref.framesLost,
          rttMs: s.ref.rttMs,
          audioLatencyMs: s.ref.audioLatencyMs,
        );
      });

  // -------------------------------------------------------------------- input

  void setInputState(
    int source, {
    int buttons = 0,
    int l2 = 0,
    int r2 = 0,
    int lx = 0,
    int ly = 0,
    int rx = 0,
    int ry = 0,
  }) {
    if (!_ready) return;
    var b = buttons;
    if (l2 > 0) b |= PBButtons.l2;
    if (r2 > 0) b |= PBButtons.r2;
    _b.inputSetState(source, b, l2.clamp(0, 255), r2.clamp(0, 255), lx.clamp(-32768, 32767),
        ly.clamp(-32768, 32767), rx.clamp(-32768, 32767), ry.clamp(-32768, 32767));
  }

  /// Windows: FSR-style upscale of the video to [width] x [height] pixels
  /// (0 = video size) with RCAS sharpening [sharpness] 0..1, done on the GPU
  /// like PXPlay. Returns false where unsupported.
  /// Windows: frame generation (in-between frames when the screen refreshes
  /// at least ~1.7x faster than the stream, e.g. 120/144 Hz for 60 fps).
  bool setFrameGeneration(bool on, {int streamFps = 60}) {
    final f = _ready ? _b.videoSetFramegen : null;
    if (f == null) return false;
    f(on ? 1 : 0, streamFps.toDouble());
    return true;
  }

  /// iPhone/iPad: frame generation on 120 Hz (ProMotion) screens. Returns a
  /// line for the log.
  Future<String?> setFrameGenerationApple(bool on) async {
    if (!Platform.isIOS) return null;
    try {
      return await _channel.invokeMethod<String>('setFrameGeneration', on);
    } on MissingPluginException {
      return null;
    }
  }

  /// Presentation: lowest latency (newest frame at once) or smooth (paced).
  void setLowLatency(bool on) {
    if (_ready) _b.videoSetLowLatency?.call(on ? 1 : 0);
  }

  /// Windows GPU path: anti-banding + dithering (phones: in the Flutter shader).
  void setDeband(bool on) {
    if (_ready) _b.videoSetDeband?.call(on ? 1 : 0);
  }

  bool setFsr(int width, int height, double sharpness) {
    final f = _ready ? _b.videoSetFsr : null;
    if (f == null) return false;
    f(width, height, sharpness);
    return true;
  }

  /// Physical controllers' buttons (PBButtons bits) plus left stick
  /// directions (bits 24-27: left, right, up, down), for menu navigation.
  int navState() => _ready ? _b.inputNavState() : 0;

  /// Touchpad: action 0 down, 1 move, 2 up. Coordinates in 1920x1080 space.
  int touch(int action, int id, double x, double y) =>
      _ready ? _b.inputTouch(action, id, x.clamp(0, 1919).round(), y.clamp(0, 1079).round()) : -1;

  void motion(double gx, double gy, double gz, double ax, double ay, double az) =>
      _b.inputMotion(gx, gy, gz, ax, ay, az);

  void setRumbleEnabled(bool on) => _b.inputSetRumbleEnabled(on ? 1 : 0);

  /// DualSense adaptive triggers (PC through SDL, iPhone/iPad through
  /// GameController). Turning them off releases the triggers right away.
  void setTriggersEnabled(bool on) {
    _b.inputSetTriggersEnabled(on ? 1 : 0);
    if (!on && Platform.isIOS) {
      _channel.invokeMethod('triggers', {
        'type_left': 5,
        'type_right': 5,
        'left': Uint8List(10),
        'right': Uint8List(10),
      });
    }
  }

  /// iOS: app group shared with the home-screen widget (renamed by the
  /// sideloading tool, so asked to the native side).
  Future<String?> appGroupId() async {
    if (!Platform.isIOS) return null;
    try {
      return await _channel.invokeMethod<String>('appGroupId');
    } catch (_) {
      return null;
    }
  }

  /// iOS: writes the widget data into every shared app group; returns which
  /// groups were usable ("group.x OK, group.y refusé").
  Future<String?> widgetSave(Map<String, String> values) async {
    if (!Platform.isIOS) return null;
    try {
      return await _channel.invokeMethod<String>('widgetSave', values);
    } catch (e) {
      return 'erreur $e';
    }
  }

  /// App icon: 'light' (white controller), 'sunset' (black controller) or
  /// 'dark' (night). Home-screen icon on iOS/Android, window icon on PC.
  Future<bool> setAppIcon(String variant) async {
    try {
      return await _channel.invokeMethod<bool>('setAppIcon', variant) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Vibrate the phone itself when no controller is connected (touch controls).
  bool phoneHaptics = true;

  static Uint8List _hex(String? s) {
    final out = Uint8List(10);
    if (s == null) return out;
    for (var i = 0; i + 1 < s.length && i ~/ 2 < 10; i += 2) {
      out[i ~/ 2] = int.tryParse(s.substring(i, i + 2), radix: 16) ?? 0;
    }
    return out;
  }

  /// Button remapping (see [PBRemap]); [map] null = default layout.
  void setRemap(List<int>? map, {int stickFlags = 0}) {
    if (map == null) {
      _b.inputSetRemap(nullptr, 0, stickFlags);
      return;
    }
    final p = calloc<Int8>(map.length);
    for (var i = 0; i < map.length; i++) {
      p[i] = map[i];
    }
    _b.inputSetRemap(p, map.length, stickFlags);
    calloc.free(p);
  }

  /// Phone gyroscope: 0 off, 1 aim, 2 aim while L2 held, 3 DualSense motion.
  Future<void> setGyro(int mode, double sensitivity) async {
    _b.inputSetAim(mode, sensitivity);
    if (Platform.isAndroid || Platform.isIOS) await _channel.invokeMethod('setGyroSensor', mode > 0);
  }

  /// Desktop: copy of the latest decoded frame (RGBA), or null.
  ({Uint8List rgba, int width, int height})? latestFrame() {
    final pp = calloc<Pointer<Uint8>>();
    final pw = calloc<Int32>();
    final ph = calloc<Int32>();
    try {
      _b.videoAcquireFrame(pp, pw, ph);
      if (pp.value == nullptr || pw.value <= 0) {
        _b.videoReleaseFrame();
        return null;
      }
      final w = pw.value, h = ph.value;
      final copy = Uint8List.fromList(pp.value.asTypedList(w * h * 4));
      _b.videoReleaseFrame();
      return (rgba: copy, width: w, height: h);
    } finally {
      calloc.free(pp);
      calloc.free(pw);
      calloc.free(ph);
    }
  }

  /// Mobile: saves a screenshot to the gallery; returns where, or null.
  Future<String?> mobileScreenshot() => _channel.invokeMethod<String>('screenshot');

  // -------------------------------------------------------------------- audio

  void setVolume(double v) => _b.audioSetVolume(v);
  void setMuted(bool muted) => _b.audioSetMuted(muted ? 1 : 0);

  /// Trusted root certificates (PEM file) for the PSN HTTPS requests.
  void setCaFile(String path) {
    if (!_ready) return;
    final p = path.toNativeUtf8();
    _b.setCaFile(p);
    calloc.free(p);
  }

  /// Voice chat: sends the microphone to the console. Asks for the
  /// permission first on mobile. Returns false if refused or unavailable.
  /// iPhone/iPad audio session: Spatial Audio (Playback category) unless
  /// the microphone is on. Returns a line for the log, or null elsewhere.
  bool spatialAudio = false;
  bool _micOn = false;

  Future<String?> applyAudioMode({bool newSession = false}) async {
    if (!Platform.isIOS) return null;
    if (newSession) _micOn = false; // each session starts with the mic off
    try {
      final r = await _channel.invokeMapMethod<String, Object?>(
        'setAudioMode',
        {'spatial': spatialAudio, 'mic': _micOn},
      );
      if (r == null) return null;
      final route = r['route'] as String? ?? '';
      final on = r['spatial'] == true;
      if (!spatialAudio) return 'Son : stéréo${route.isEmpty ? '' : ' ($route)'}';
      if (_micOn) return 'Son : Spatial Audio coupé pendant le micro';
      return on
          ? 'Son : Spatial Audio actif ($route)'
          : 'Son : Spatial Audio prêt, actif avec des AirPods ou Beats compatibles${route.isEmpty ? '' : ' (sortie : $route)'}';
    } on PlatformException catch (e) {
      return 'Son : ${e.message}';
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool> setMicrophone(bool on) async {
    if (!_ready) return false;
    if (Platform.isIOS && on != _micOn) {
      _micOn = on; // the microphone needs play-and-record
      await applyAudioMode();
    }
    if (on && (Platform.isAndroid || Platform.isIOS)) {
      final granted = await _channel.invokeMethod<bool>('requestMicrophone') ?? false;
      if (!granted) return false;
    }
    return _b.micSetEnabled(on ? 1 : 0) == 0;
  }

  // --------------------------------------------------------- platform helpers

  /// [gpu] (Windows): frames stay on the graphics card (D3D11 shared
  /// textures) instead of being copied through the CPU.
  Future<int> createVideoTexture(int width, int height, {bool gpu = true}) async =>
      (await _channel.invokeMethod<int>('createVideoTexture', {'width': width, 'height': height, 'gpu': gpu}))!;

  Future<void> disposeVideoTexture() => _channel.invokeMethod('disposeVideoTexture');
  Future<void> setFullscreen(bool on) => _channel.invokeMethod('setFullscreen', on);

  /// Desktop: stretches the window over every monitor (dual screen) and
  /// returns them in window coordinates, the one of the window first. Empty
  /// with a single monitor or when [on] is false (window restored).
  Future<List<Rect>> setDualScreen(bool on) async {
    if (Platform.isAndroid || Platform.isIOS) return const [];
    try {
      final list = await _channel.invokeMethod<List<Object?>>('setDualScreen', on) ?? const [];
      return [
        for (final m in list.whereType<Map<Object?, Object?>>())
          Rect.fromLTWH(
            (m['x'] as num).toDouble(),
            (m['y'] as num).toDouble(),
            (m['w'] as num).toDouble(),
            (m['h'] as num).toDouble(),
          ),
      ];
    } on MissingPluginException {
      return const [];
    }
  }
  /// Android: session kept alive in the background by a foreground service.
  /// [until] = null while on screen, else the countdown end.
  Future<void> keepAlive(bool on, {String title = 'PulseStream', DateTime? until}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('keepAlive', {
        'on': on,
        'title': title,
        'until': until?.millisecondsSinceEpoch ?? 0,
      });
    } catch (_) {}
  }

  Future<void> requestNotifications() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestNotifications');
    } catch (_) {}
  }

  /// Android: installs a downloaded APK (Android asks the user to confirm).
  /// Returns "ok", "permission" (settings opened) or an error.
  Future<String> installApk(String path, {void Function(String)? onStatus}) async {
    listenNative();
    _installStatus = onStatus;
    try {
      return await _channel.invokeMethod<String>('installApk', path) ?? 'échec';
    } catch (e) {
      return '$e';
    }
  }

  void Function(String)? _installStatus;

  /// "Déconnecter" tapped in the background notification.
  void Function()? onKeepAliveQuit;
  bool _handlerSet = false;
  void listenNative() {
    if (_handlerSet) return;
    _handlerSet = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'keepAliveQuit') onKeepAliveQuit?.call();
      if (call.method == 'installStatus') _installStatus?.call(call.arguments as String? ?? '');
      return null;
    });
  }

  Future<void> setKeepScreenOn(bool on) => _channel.invokeMethod('setKeepScreenOn', on);
  Future<void> setGamepadCapture(bool on) => _channel.invokeMethod('setGamepadCapture', on);
  Future<void> setSwapConfirm(bool on) async {
    try {
      await _channel.invokeMethod('setSwapConfirm', on);
    } on MissingPluginException {
      // desktop
    }
  }

  /// True on mobile data (metered / cellular network). Always false on desktop.
  Future<bool> isMobileData() async {
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('networkInfo');
      return info != null && (info['cellular'] == true || (info['metered'] == true && info['wifi'] != true));
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<List<String>> connectedGamepads() async {
    try {
      return (await _channel.invokeListMethod<String>('connectedGamepads')) ?? const [];
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }
}
