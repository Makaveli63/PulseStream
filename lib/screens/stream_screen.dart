// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../input/keyboard_input.dart';
import '../models/console.dart';
import '../models/settings.dart';
import '../services/app_state.dart';
import '../services/cloud.dart';
import '../services/game_art.dart';
import '../util/bytes.dart';
import '../ui/glass.dart';
import '../widgets/game_backdrop.dart';
import '../widgets/lens.dart';
import '../widgets/stats_overlay.dart';
import '../widgets/gamepad_nav.dart';
import '../widgets/touch_controls.dart';

enum _Phase { waking, connecting, streaming, ended }

class StreamScreen extends StatefulWidget {
  const StreamScreen({super.key, this.console, this.psnDevice, this.cloudGame})
      : assert(console != null || psnDevice != null || cloudGame != null);

  /// PS Cloud game (PlayStation Plus Premium), streamed from Sony's servers.
  final CloudGame? cloudGame;
  bool get cloud => cloudGame != null;

  /// Paired console (local network, or Internet when it has a PSN id).
  final RegisteredConsole? console;

  /// Console from the PSN account that is not paired yet (Internet only).
  final PsnDevice? psnDevice;

  String get name => cloudGame?.name ?? console?.nickname ?? psnDevice!.name;
  bool get ps5 => cloudGame != null ? cloudGame!.platform != 'ps3' && cloudGame!.platform != 'ps4' : (console?.ps5 ?? psnDevice!.ps5);

  @override
  State<StreamScreen> createState() => _StreamScreenState();
}

class _StreamScreenState extends State<StreamScreen> with WidgetsBindingObserver {
  final state = AppState.instance;
  final _keyboard = KeyboardInput();
  final _focus = FocusNode();

  PulseStreamCore get core => state.core;

  _Phase _phase = _Phase.connecting;
  String _status = 'Connexion…';
  // loading bar: reached value and the next step's value (the bar creeps
  // towards it while waiting)
  double _progress = 0.04;
  double _ceiling = 0.15;

  void _stepTo(double p, double next) {
    _progress = p;
    _ceiling = next;
  }
  String? _error;
  int? _textureId;
  StreamSubscription<SessionEvent>? _sub;
  Timer? _statsTimer;
  StreamStats _stats = const StreamStats();
  bool _showStats = false;
  bool _showTouch = false;
  bool _menuShown = false;
  Timer? _menuTimer;

  void _revealMenu() {
    _menuTimer?.cancel();
    _menuTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _menuShown = false);
    });
    if (!_menuShown) setState(() => _menuShown = true);
  }
  bool _fullscreen = false;
  bool _sessionRunning = false;
  bool _pinDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _showStats = state.settings.showStats;
    _showTouch = state.touchControlsEnabled;
    _superRes = state.settings.superRes;
    _loadSuperResolution();
    _padSub = state.gamepadEvents.listen((ev) {
      if (!mounted) return;
      final (connected, name) = ev;
      showGlassToast(
        context,
        connected ? 'Manette connectée · $name' : 'Manette déconnectée',
        icon: connected ? Icons.sports_esports_rounded : Icons.portable_wifi_off_rounded,
      );
      // auto mode: hide the on-screen pad when a real one is connected
      if (state.settings.touchControls == null && state.isMobile) {
        setState(() => _showTouch = state.gamepads.isEmpty);
      }
      _applyOrientation();
    });
    WidgetsBinding.instance.addObserver(this);
    core.listenNative();
    core.onKeepAliveQuit = _quitFromBackground;
    _enterStreamMode();
    _start();
  }

  // ---- Android: session kept alive in the background (countdown)
  Timer? _bgTimer;
  bool _keepAliveOn = false;

  bool get _keepAliveWanted => Platform.isAndroid && state.settings.backgroundMinutes > 0;

  void _quitFromBackground() {
    _bgTimer?.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (!_keepAliveWanted || !_keepAliveOn) return;
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      if (_bgTimer != null) return;
      final minutes = state.settings.backgroundMinutes;
      final until = DateTime.now().add(Duration(minutes: minutes));
      core.keepAlive(true, title: widget.name, until: until);
      state.logs.add(LogLine(3, 'Arrière-plan : session gardée $minutes min'));
      _bgTimer = Timer(Duration(minutes: minutes), () {
        state.logs.add(LogLine(3, 'Arrière-plan : temps écoulé, déconnexion'));
        _quitFromBackground();
      });
    } else if (s == AppLifecycleState.resumed) {
      _bgTimer?.cancel();
      _bgTimer = null;
      core.keepAlive(true, title: widget.name);
    }
  }

  // ---- super résolution (adaptive sharpening shader over the video)
  ui.FragmentProgram? _srProgram;
  int _superRes = 0;

  Future<void> _loadSuperResolution() async {
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    try {
      final p = await ui.FragmentProgram.fromAsset('shaders/super_resolution.frag');
      if (mounted) setState(() => _srProgram = p);
    } catch (_) {}
  }

  bool get _superResAvailable => _srProgram != null || _nativeFsr;

  // Windows + GPU path: FSR done natively like PXPlay (upscale to the
  // window's pixels, then RCAS), instead of the Flutter sharpening filter.
  bool get _nativeFsr => Platform.isWindows && state.settings.gpuRender && state.settings.hardwareDecode;
  Size _fsrSize = Size.zero;
  int _fsrLevel = -1;

  void _applyFsr(Size physical) {
    if (!_nativeFsr) return;
    if (physical == _fsrSize && _superRes == _fsrLevel) return;
    _fsrSize = physical;
    _fsrLevel = _superRes;
    if (_superRes <= 0 || physical.isEmpty) {
      core.setFsr(0, 0, 0);
      return;
    }
    // the 16:9 picture fitted in the view, in real pixels
    var w = physical.width, h = w * 9 / 16;
    if (h > physical.height) {
      h = physical.height;
      w = h * 16 / 9;
    }
    core.setFsr(w.round(), h.round(), AppSettings.superResStrength[_superRes]);
  }

  Widget _video() {
    Widget v = Texture(textureId: _textureId!, filterQuality: FilterQuality.medium);
    if (_nativeFsr) {
      return LayoutBuilder(
        builder: (context, box) {
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final size = Size(box.maxWidth * dpr, box.maxHeight * dpr);
          WidgetsBinding.instance.addPostFrameCallback((_) => _applyFsr(size));
          return v;
        },
      );
    }
    final program = _srProgram;
    final deband = state.settings.deband;
    if ((_superRes > 0 || deband) && program != null) {
      final src = _currentRes;
      final shader = program.fragmentShader()
        ..setFloat(2, AppSettings.superResStrength[_superRes])
        // stream size: the shader rebuilds the picture from its own pixels
        ..setFloat(3, (src?.width ?? 0).toDouble())
        ..setFloat(4, (src?.height ?? 0).toDouble())
        ..setFloat(5, deband ? 1 : 0);
      v = ImageFiltered(imageFilter: ui.ImageFilter.shader(shader), child: v);
    }
    return v;
  }

  Future<void> _applyOrientation() async {
    if (!state.isMobile) return;
    const land = [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight];
    final o = state.settings.orientation;
    // Auto follows the phone: upright = picture on top (pad under the
    // screen), turned = landscape. It no longer depends on the pad being
    // detected first.
    final List<DeviceOrientation> list = o == 2
        ? [DeviceOrientation.portraitUp]
        : o == 1
            ? land
            : [DeviceOrientation.portraitUp, ...land];
    state.logs.add(LogLine(3,
        'Orientation en jeu : ${AppSettings.orientationLabels[o]}, manettes : ${state.gamepads.length}'));
    await SystemChrome.setPreferredOrientations(list);
  }

  Future<void> _enterStreamMode() async {
    if (state.isMobile) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await _applyOrientation();
    }
    core.setLowLatency(state.settings.lowLatency);
    if (Platform.isWindows) {
      core.setDeband(state.settings.deband);
      // needs the GPU shader path (hardware decoding + GPU rendering)
      core.setFrameGeneration(state.settings.frameGen && _nativeFsr, streamFps: state.settings.fps);
    }
    if (Platform.isIOS) {
      final fg = await core.setFrameGenerationApple(state.settings.frameGen);
      if (fg != null) state.logs.add(LogLine(3, fg));
      core.spatialAudio = state.settings.spatialAudio;
      final line = await core.applyAudioMode(newSession: true);
      if (line != null) state.logs.add(LogLine(3, line));
    }
    await core.setKeepScreenOn(true);
    G.backgroundPaused.value = true;
    if (_keepAliveWanted) {
      // started while visible: Android 12+ refuses it from the background
      await core.requestNotifications();
      await core.keepAlive(true, title: widget.name);
      _keepAliveOn = true;
    }
    GamepadNav.paused = true;
    await core.setGamepadCapture(true);
  }

  Future<void> _leaveStreamMode() async {
    await core.setGamepadCapture(false); // releases buttons still held
    GamepadNav.paused = false;
    if (state.isMobile) await core.setGamepadCapture(true); // menus: navigation with the pad
    await core.setKeepScreenOn(false);
    G.backgroundPaused.value = false;
    if (_fullscreen) await core.setFullscreen(false);
    if (state.isMobile) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations([]);
    }
  }

  StreamSubscription<(bool, String)>? _padSub;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bgTimer?.cancel();
    if (core.onKeepAliveQuit == _quitFromBackground) core.onKeepAliveQuit = null;
    if (_keepAliveOn) core.keepAlive(false);
    if (_nativeFsr) core.setFsr(0, 0, 0);
    if (Platform.isWindows) core.setFrameGeneration(false);
    if (Platform.isIOS) core.setFrameGenerationApple(false);
    _applyGyro(false);
    if (_screens.isNotEmpty) core.setDualScreen(false);
    _padSub?.cancel();
    _sub?.cancel();
    _statsTimer?.cancel();
    _menuTimer?.cancel();
    if (_dataBytes > 0) {
      state.addDataUsage(_dataBytes, mobile: _onMobileData);
      state.lastSessionData = _dataBytes;
      state.lastSessionMobile = _onMobileData;
    }
    _keyboard.reset();
    if (_sessionRunning) core.stopSession();
    core.disposeVideoTexture();
    _leaveStreamMode();
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ flow

  String? _duidHex;
  bool _viaPsn = false;
  bool _forcePsn = false; // set by the local -> PSN fallback
  bool _triedPsnFallback = false;
  bool _triedPsnWake = false; // console silent over the Internet: woken once via PSN
  // automatic reconnection after a drop in the middle of a game
  int _reconnects = 0;
  DateTime? _lastConnected;
  bool get _everStreamed => _sessionStart != null;

  bool _onMobileData = false;
  int _dataWarned = 0; // 1 = 80 % warned, 2 = limit reached warned

  void _checkDataLimit() {
    final limit = state.settings.dataLimitGb * 1e9;
    if (!_onMobileData || limit <= 0 || _dataWarned >= 2) return;
    final used = state.dataUsageThisMonth.mobile + _dataBytes;
    final level = used >= limit ? 2 : (used >= limit * 0.8 ? 1 : 0);
    if (level <= _dataWarned) return;
    _dataWarned = level;
    showGlassToast(
      context,
      level == 2
          ? 'Limite de données mobiles atteinte (${StatsOverlay.formatData(used)})'
          : '80 % de la limite de données mobiles · qualité réduite à la prochaine session',
      icon: Icons.data_usage_rounded,
    );
  }

  /// PS Cloud: Sony allocates a server for the game, then streams it.
  Future<void> _startCloud() async {
    final g = widget.cloudGame!;
    unawaited(state.markCloudPlayed(g.name));
    final cat = CloudCatalog.instance;
    final npsso = state.psnNpsso;
    setState(() {
      _error = null;
      _phase = _Phase.connecting;
      _status = 'Réservation d\'un serveur PlayStation…';
      _stepTo(0.05, 0.3);
    });
    if (npsso == null) {
      _fail('Reconnectez-vous à PlayStation Network pour jouer dans le cloud.');
      return;
    }
    final s = state.settings;
    final h = s.cloudResolution;
    final w = h >= 2160 ? 3840 : (h >= 1440 ? 2560 : (h >= 1080 ? 1920 : 1280));
    try {
      _textureId = await core.createVideoTexture(w, h, gpu: s.gpuRender);
      if (!mounted) return;
      _sub?.cancel();
      _sub = core.sessionEvents.listen(_onEvent);
      core.startCloud(
        serviceType: g.streamServiceType,
        gameIdentifier: g.streamIdentifier,
        gameName: g.name,
        npsso: npsso,
        storeCountry: cat.storeCountry,
        storeLang: cat.storeLang,
        ownedEntitlementId: g.owned ? g.entitlementId : '',
        ownedPlatform: g.owned ? g.platform : '',
        language: cat.language,
        catalogIsForeign: cat.foreign,
        resolution: h,
        bitrateKbps: s.cloudBitrateKbps,
        hardwareDecode: s.hardwareDecode,
        audioBufferMs: s.audioBufferMs < 80 ? 80 : s.audioBufferMs,
      );
      _sessionRunning = true;
    } catch (e) {
      _fail('Impossible de démarrer PS Cloud : $e');
    }
  }

  Future<void> _start() async {
    if (widget.cloud) return _startCloud();
    setState(() {
      _error = null;
      _phase = _Phase.connecting;
      _status = 'Recherche de ${widget.name}…';
      _stepTo(0.04, 0.15);
    });
    final c = widget.console;
    _duidHex = widget.psnDevice?.duidHex ?? c?.duidHex;
    final canPsn = _duidHex != null && state.psnSignedIn;

    // 1. Local network first (lowest latency), 2. PSN over the Internet.
    _viaPsn = c == null || (_forcePsn && canPsn);
    if (c != null && !_viaPsn) {
      final onLan = c.host.isNotEmpty && await _seenOnLan(c);
      if (!mounted) return;
      if (!onLan && canPsn) {
        _viaPsn = true;
      } else if (state.settings.autoWake && c.host.isNotEmpty) {
        final ok = await _wakeIfNeeded(c);
        if (!mounted) return;
        if (!ok) {
          if (canPsn) {
            _viaPsn = true;
          } else {
            _fail(
              'La console ne répond pas. Vérifiez qu\'elle est allumée ou en mode repos '
              'avec « Rester connecté à Internet » activé. '
              'Hors de chez vous, connectez-vous à PlayStation Network dans les Réglages.',
            );
            return;
          }
        }
      }
    }
    if (_viaPsn && !canPsn) {
      _fail('Connectez-vous à PlayStation Network pour jouer via Internet.');
      return;
    }

    final s = state.settings;
    try {
      String? token;
      if (_viaPsn) {
        setState(() {
          _status = 'Connexion à PlayStation Network…';
          _stepTo(0.1, 0.2);
        });
        token = await state.psnAccessToken();
        // missing intermediate certificates of Sony's push server (phones)
        await state.repairPsnChain().timeout(const Duration(seconds: 12), onTimeout: () {});
        if (!mounted) return;
      }
      // Mobile data (4G/5G): cap resolution/bitrate like Asobi away from home.
      final onMobile = s.mobileProfile && await core.isMobileData();
      var res = onMobile && s.resolution.height > s.mobileResolution.height ? s.mobileResolution : s.resolution;
      var bitrate = onMobile ? s.mobileBitrateKbps : s.bitrateKbps;
      if (_viaPsn) {
        // Over the Internet a lighter stream avoids lost packets (stutter,
        // blocky picture), like chiaki-ng's remote profile.
        if (s.internetResolution.height < res.height) res = s.internetResolution;
        final cap = s.internetBitrateKbps;
        bitrate = bitrate > 0 ? math.min(bitrate, cap) : math.min(res.defaultBitrate, cap);
      }
      // Monthly mobile data limit: past 80 %, a much lighter stream.
      final limit = s.dataLimitGb * 1e9;
      if (onMobile && limit > 0) {
        final used = state.dataUsageThisMonth.mobile;
        _dataWarned = used >= limit ? 2 : (used >= limit * 0.8 ? 1 : 0);
        if (_dataWarned > 0) {
          if (res.height > 540) res = Resolution.p540;
          bitrate = math.min(bitrate > 0 ? bitrate : res.defaultBitrate, 3000);
          final pct = (used / limit * 100).round();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              showGlassToast(context, '$pct % de la limite de données mobiles · qualité réduite',
                  icon: Icons.data_usage_rounded);
            }
          });
        }
      }
      final cap = _resCap;
      if (cap != null && cap.height < res.height) {
        res = cap; // lowered by the automatic quality
        bitrate = onMobile || _viaPsn ? math.min(bitrate, cap.defaultBitrate) : 0;
      }
      _currentRes = res;
      _onMobileData = onMobile;
      if (!mounted) return;
      _textureId = await core.createVideoTexture(res.width, res.height, gpu: s.gpuRender);
      if (!mounted) return;
      _sub?.cancel();
      _sub = core.sessionEvents.listen(_onEvent);
      final account = parsePsnAccountId(s.psnAccountId);
      final codec = !widget.ps5 ? VideoCodec.h264 : (s.hdr ? VideoCodec.h265Hdr : s.codec);
      core.startSession(
        _viaPsn
            ? SessionConfig.psn(
                psnToken: token!,
                duid: hexToBytes(_duidHex!),
                ps5: widget.ps5,
                psnAccountId: account,
                width: res.width,
                height: res.height,
                fps: s.fps,
                bitrateKbps: bitrate,
                codec: codec,
                dualSense: s.dualSense,
                hardwareDecode: s.hardwareDecode,
                audio: s.audioEnabled,
                audioBufferMs: s.audioBufferMs < 80 ? 80 : s.audioBufferMs,
                packetLossMax: 0.15,
              )
            : SessionConfig(
                host: c!.host,
                ps5: c.ps5,
                registKey: c.registKey,
                morning: c.morning,
                psnAccountId: account,
                width: res.width,
                height: res.height,
                fps: s.fps,
                bitrateKbps: bitrate,
                codec: codec,
                dualSense: s.dualSense,
                hardwareDecode: s.hardwareDecode,
                audio: s.audioEnabled,
                audioBufferMs: s.audioBufferMs,
                packetLossMax: onMobile ? 0.15 : 0,
              ),
      );
      _sessionRunning = true;
      setState(() {
        _status = _viaPsn
            ? (_onMobileData ? 'Connexion via Internet (profil données mobiles)…' : 'Connexion via Internet…')
            : 'Ouverture de la session sur ${widget.name}…';
        if (_viaPsn) {
          _stepTo(0.2, 0.35);
        } else {
          _stepTo(0.45, 0.95);
        }
      });
    } catch (e) {
      _fail('Impossible de démarrer le stream : $e');
    }
  }

  /// True when the console answers discovery on the local network.
  Future<bool> _seenOnLan(RegisteredConsole c) async {
    state.startDiscovery();
    for (var i = 0; i < 12 && state.discoveredFor(c) == null; i++) {
      await Future.delayed(const Duration(milliseconds: 150));
    }
    final seen = state.discoveredFor(c) != null;
    if (!seen) state.stopDiscovery();
    if (seen) return true;
    // A console added by IP (iPhone: no local discovery) is assumed to be on
    // the home network, but never on 4G/5G: there the home address is
    // unreachable and only PlayStation Network works.
    return c.manualHost && !await core.isMobileData();
  }

  /// Wakes the console when it is in rest mode and waits until it's ready.
  Future<bool> _wakeIfNeeded(RegisteredConsole c) async {
    state.startDiscovery();
    try {
      // give discovery a moment to see the console
      for (var i = 0; i < 10 && state.discoveredFor(c) == null; i++) {
        await Future.delayed(const Duration(milliseconds: 150));
      }
      var d = state.discoveredFor(c);
      if (d != null && d.isReady) return true;
      if (d == null && c.manualHost) return true; // remote console without discovery: just try

      setState(() {
        _phase = _Phase.waking;
        _status = 'Réveil de ${c.nickname}…';
        _stepTo(0.08, 0.4);
      });
      final deadline = DateTime.now().add(const Duration(seconds: 45));
      var lastWake = DateTime.fromMillisecondsSinceEpoch(0);
      while (mounted && DateTime.now().isBefore(deadline)) {
        if (DateTime.now().difference(lastWake) > const Duration(seconds: 8)) {
          try {
            core.wakeup(c.host, c.registKey, ps5: c.ps5);
          } catch (_) {}
          lastWake = DateTime.now();
        }
        await Future.delayed(const Duration(milliseconds: 500));
        d = state.discoveredFor(c);
        if (d != null && d.isReady) {
          await Future.delayed(const Duration(seconds: 2)); // let Remote Play service start
          return true;
        }
      }
      return false;
    } finally {
      state.stopDiscovery();
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.ended;
      _error = message;
    });
  }

  void _onEvent(SessionEvent e) {
    if (!mounted) return;
    switch (e.type) {
      case 'connected':
        _sessionStart ??= DateTime.now();
        _lastConnected = DateTime.now();
        _applyGyro(true);
        _applyDualScreen(true);
        setState(() => _phase = _Phase.streaming);
        _statsTimer?.cancel();
        _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          final s = core.stats();
          // data used: measured video bitrate + ~0.1 Mb/s of audio and control
          if (s.running) _dataBytes += (s.bitrateMbps + 0.1) * 1e6 / 8;
          _checkDataLimit();
          final lost = s.framesLost - _stats.framesLost;
          _recentLoss = (_recentLoss * 0.6) + (lost > 0 ? lost : 0);
          setState(() => _stats = s);
          _checkAutoQuality();
        });
        _focus.requestFocus();
      case 'login_pin':
        _askLoginPin(e.get<bool>('incorrect') ?? false);
      case 'quit':
        _statsTimer?.cancel();
        core.stopSession();
        _sessionRunning = false;
        if (widget.cloud && (e.get<bool>('error') ?? true)) {
          _fail(_cloudMessage(e.get<String>('reason_str') ?? 'Session terminée'));
        } else if (e.get<bool>('error') ?? true) {
          // Sony refuses the push websocket (HTTP 403) when the access token
          // is no longer accepted: renew it and try once more.
          if (_viaPsn && (e.get<String>('reason_str') ?? '').contains('PSN Connection Failed')) {
            // Sony's server accepted us but the console never answered the
            // session request: it is in rest mode (or busy starting). Wake it
            // through PSN and try once more.
            if (_consoleSilent()) {
              if (!_triedPsnWake && !_everStreamed && _duidHex != null) {
                _triedPsnWake = true;
                _wakeOverPsnAndRetry();
                return;
              }
              _fail('La console ne répond pas via Internet. Vérifiez qu\'elle est allumée, ou en mode repos avec '
                  '« Rester connecté à Internet » et « Activer l\'allumage de la PS5 depuis le réseau » '
                  '(Paramètres > Système > Économie d\'énergie), et que la Lecture à distance est activée.');
              return;
            }
            state.psnDiagnose();
          }
          // Local attempt failed (console not on this network after all):
          // go through PlayStation Network once before giving up.
          if (!_viaPsn && !_triedPsnFallback && _duidHex != null && state.psnSignedIn && !_everStreamed) {
            _triedPsnFallback = true;
            _forcePsn = true;
            _restartSession();
            return;
          }
          // Dropped during a game (network hiccup): reconnect by itself, up
          // to 3 times in a row; a game that ran a while resets the count.
          // Not when the console itself ended the session (shut down, other
          // device took over…): that's what the remote reason says.
          final remote = e.get<String>('remote_str');
          final last = _lastConnected;
          if (last != null && DateTime.now().difference(last) > const Duration(minutes: 2)) _reconnects = 0;
          final why = (e.get<String>('reason_str') ?? '').toLowerCase();
          // the console ended it (or can't take it): no point retrying
          const final_ = ['shut down', 'remote has disconnected', 'in use', 'refused', 'version', 'crash', 'stopped', 'registration'];
          if (_everStreamed && (remote == null || remote.isEmpty) && !final_.any(why.contains) && _reconnects < 3) {
            _reconnects++;
            _lastConnected = null;
            if (mounted) {
              showGlassToast(context, 'Connexion perdue : reconnexion ($_reconnects/3)…', icon: Icons.sync_rounded);
            }
            _restartSession();
            return;
          }
          _fail(_quitMessage(e.get<String>('reason_str') ?? 'Session terminée', remote));
        } else if (mounted) {
          Navigator.of(context).pop();
        }
      case 'menu_combo':
        if (_phase == _Phase.streaming) _openMenu();
      case 'keyboard_open':
        _openKeyboard();
      case 'nickname':
        final name = e.get<String>('name');
        final c = widget.console;
        if (c != null && name != null && name.isNotEmpty && name != c.nickname) {
          c.nickname = name;
          state.saveConsoles();
        }
      case 'cloud_progress':
        setState(() {
          _status = _cloudStep(e.get<String>('text') ?? '');
          _stepTo(math.min(_ceiling, 0.9), math.min(_ceiling + 0.12, 0.97));
        });
      case 'psn_progress':
        setState(() {
          final step = e.get<String>('step');
          _status = switch (step) {
            'upnp' => 'Préparation de la connexion…',
            'session' => 'Connexion aux serveurs PlayStation…',
            'console' => 'Contact de ${widget.name} via Internet…',
            'punch' => 'Établissement de la liaison directe…',
            _ => 'Démarrage du flux…',
          };
          switch (step) {
            case 'upnp':
              _stepTo(0.22, 0.35);
            case 'session':
              _stepTo(0.35, 0.55);
            case 'console':
              _stepTo(0.55, 0.75);
            case 'punch':
              _stepTo(0.75, 0.9);
            default:
              _stepTo(0.9, 0.98);
          }
        });
      case 'regist':
        // Automatic pairing done by the console during a PSN session.
        state.saveAutoRegistration(e.json, duidHex: _duidHex, fallbackName: widget.name);
    }
  }

  /// Pylux reports its steps in English: the usual ones in French.
  static String _cloudStep(String t) {
    final l = t.toLowerCase();
    final m = RegExp(r'step (\d+) of (\d+)').firstMatch(l);
    final step = m == null ? '' : ' (${m[1]}/${m[2]})';
    String fr() {
      if (l.contains('queue') || l.contains('waiting')) return 'File d\'attente PlayStation : $t';
      if (l.contains('migrat')) {
        final pct = RegExp(r'(\d+)\s*%').firstMatch(t)?[1];
        final att = RegExp(r'attempt (\d+)').firstMatch(l)?[1];
        return 'Sony prépare vos sauvegardes sur le serveur${pct != null ? ' ($pct %)' : ''}'
            '${att != null ? ' · essai $att' : ''} : jusqu\'à 4 min la première fois';
      }
      if (l.contains('license')) return 'Vérification de la licence du jeu…';
      if (l.contains('resolving game')) return 'Recherche du jeu…';
      if (l.contains('lock')) return 'Réservation de la session…';
      if (l.contains('datacenter') || l.contains('ping')) return 'Choix du centre de données le plus proche…';
      if (l.contains('alloc')) return 'Réservation d\'un serveur PlayStation…';
      if (l.contains('authori') || l.contains('auth') || l.contains('token') || l.contains('client id') ||
          l.contains('configuration') || l.contains('sign')) {
        return 'Connexion à PlayStation Plus…';
      }
      if (l.contains('session') || l.contains('launch') || l.contains('start')) return 'Ouverture de la session…';
      return t.isEmpty ? 'Préparation…' : t;
    }

    final s = fr();
    if (l.contains('migrat')) return s;
    return l.contains('reconnecting') ? '$s (nouvel essai)' : '$s$step';
  }

  static String _cloudMessage(String reason) {
    final l = reason.toLowerCase();
    if (l.contains('ps_plus_subscription_required')) {
      return 'Sony demande un abonnement PlayStation Plus Premium actif pour jouer dans le cloud.';
    }
    if (l.contains('"httpcode":401') || l.contains('unauthorized')) {
      return 'Sony refuse pour l\'instant les jeux PS5 du cloud aux applications non officielles '
          '(Pylux et Asobi aussi, depuis novembre). Les jeux PS4 et PS3 du cloud fonctionnent.';
    }
    if (l.contains('nogameforentitlementid')) {
      return 'Ce jeu n\'est pas disponible en streaming pour ce compte.';
    }
    if (l.contains('ping_timeout')) {
      return 'Aucun centre de données PlayStation ne répond depuis ce réseau.';
    }
    if (l.contains('authoriz') || l.contains('npsso') || l.contains('expired')) {
      return 'Session PlayStation expirée : reconnectez-vous à PSN dans les Réglages.';
    }
    if (l.contains('premium') || l.contains('subscription') || l.contains('entitle') || l.contains('not owned')) {
      return 'Ce jeu demande un abonnement PlayStation Plus Premium actif (ou l\'achat du jeu).';
    }
    if (l.contains('capacity') || l.contains('no server') || l.contains('busy')) {
      return 'Les serveurs PlayStation sont pleins pour le moment. Réessayez dans quelques minutes.';
    }
    return 'PS Cloud : $reason';
  }

  String _quitMessage(String reason, String? remote) {
    if (reason.contains('In Use')) return 'La console est déjà utilisée par une autre session Remote Play.';
    if (reason.contains('Crash')) return 'Le service Remote Play de la console a planté. Redémarrez la console.';
    if (reason.contains('Version')) return 'Version du protocole non prise en charge par la console.';
    if (reason.contains('PSN Connection Failed')) {
      return 'PlayStation Network refuse la connexion. Dans Réglages, déconnectez puis reconnectez votre '
          'compte PSN : la connexion à distance exige désormais un identifiant d\'appareil, ajouté lors '
          'd\'une nouvelle connexion. Si l\'erreur persiste juste après plusieurs essais, attendez une '
          'vingtaine de minutes (Sony limite les tentatives) puis réessayez une seule fois.';
    }
    if (reason.contains('Connection Refused')) {
      return 'Connexion refusée. La Lecture à distance est-elle activée et la console appairée ?';
    }
    return remote != null && remote.isNotEmpty ? '$reason ($remote)' : reason;
  }

  Future<void> _askLoginPin(bool incorrect) async {
    if (_pinDialogOpen) return;
    _pinDialogOpen = true;
    final ctrl = TextEditingController();
    final pin = await showGlassDialog<String>(
      context: context,
      dismissible: false,
      title: 'Code de connexion',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            incorrect ? 'Code incorrect, réessayez.' : 'Saisissez le code de connexion de votre compte PSN.',
            style: G.callout,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          GlassTextField(
            controller: ctrl,
            label: 'Code',
            keyboardType: TextInputType.number,
            obscure: true,
            maxLength: 4,
            big: true,
            autofocus: true,
          ),
        ],
      ),
      actions: (ctx) => [
        GlassButton(label: 'Annuler', onTap: () => Navigator.pop(ctx)),
        GlassButton(label: 'Valider', prominent: true, onTap: () => Navigator.pop(ctx, ctrl.text)),
      ],
    );
    _pinDialogOpen = false;
    if (pin == null || pin.isEmpty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    try {
      core.setLoginPin(pin);
    } catch (_) {}
  }

  Future<void> _openKeyboard() async {
    final ctrl = TextEditingController();
    final text = await showGlassDialog<String>(
      context: context,
      title: 'Envoyer du texte',
      content: GlassTextField(
        controller: ctrl,
        label: 'Texte',
        icon: Icons.keyboard_rounded,
        autofocus: true,
        onChanged: core.keyboardSetText,
      ),
      actions: (ctx) => [
        GlassButton(label: 'Annuler', onTap: () => Navigator.pop(ctx)),
        GlassButton(label: 'Envoyer', prominent: true, onTap: () => Navigator.pop(ctx, ctrl.text)),
      ],
    );
    if (text == null) {
      core.keyboardReject();
    } else {
      core.keyboardSetText(text);
      core.keyboardAccept();
    }
    _focus.requestFocus();
  }

  // ------------------------------------------------------------------ input

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _openMenu();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.f11) {
        _toggleFullscreen();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.f3) {
        setState(() => _showStats = !_showStats);
        return KeyEventResult.handled;
      }
    }
    if (_phase == _Phase.streaming && !state.isMobile) {
      return _keyboard.handle(event) ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _toggleFullscreen() async {
    _fullscreen = !_fullscreen;
    await core.setFullscreen(_fullscreen);
    setState(() {});
  }

  bool _micOn = false;
  bool _editingTouch = false;
  bool _touchHidden = false;

  // map / lens
  late bool _lensOn = state.settings.lensMode != 0;
  bool _editingLens = false;
  List<Rect> _screens = const [];

  Future<void> _applyDualScreen(bool on) async {
    if (state.isMobile) return;
    final wanted = on && _lensOn && state.settings.lensMode == 2;
    final screens = await core.setDualScreen(wanted);
    if (mounted) setState(() => _screens = screens);
  }

  // automatic quality
  Resolution? _resCap;
  Resolution? _currentRes;
  int _poorSeconds = 0;
  int _downgrades = 0;

  void _checkAutoQuality() {
    if (widget.cloud || !state.settings.autoQuality || _phase != _Phase.streaming) return;
    _poorSeconds = _quality == 2 ? _poorSeconds + 1 : math.max(0, _poorSeconds - 2);
    final cur = _currentRes;
    if (_poorSeconds < 8 || cur == null || cur.index == 0 || _downgrades >= 2) return;
    _poorSeconds = 0;
    _downgrades++;
    final lower = Resolution.values[cur.index - 1];
    _resCap = lower;
    showGlassToast(context, 'Connexion faible : passage en ${lower.label}', icon: Icons.network_check_rounded);
    _restartSession();
  }

  /// The last PSN attempt reached Sony but the console sent nothing back.
  bool _consoleSilent() {
    final since = DateTime.now().subtract(const Duration(minutes: 2));
    return state.logs.reversed.takeWhile((l) => l.time.isAfter(since)).any((l) =>
        l.message.contains('Timed out waiting for holepunch session start') ||
        l.message.contains('Timed out waiting for holepunch session messages'));
  }

  Future<void> _wakeOverPsnAndRetry() async {
    _sub?.cancel();
    _statsTimer?.cancel();
    if (_sessionRunning) core.stopSession();
    _sessionRunning = false;
    if (!mounted) return;
    setState(() {
      _phase = _Phase.waking;
      _status = 'La console ne répond pas : réveil via Internet…';
      _stepTo(0.1, 0.4);
    });
    final ok = await state.wakeViaPsn(_duidHex!);
    if (!mounted) return;
    setState(() => _status = ok ? 'Réveil envoyé : démarrage de la console…' : 'Nouvel essai…');
    await Future.delayed(Duration(seconds: ok ? 25 : 3));
    if (!mounted) return;
    await _start();
  }

  Future<void> _restartSession() async {
    _sub?.cancel(); // the "quit" of the old session must not close the screen
    _statsTimer?.cancel();
    if (_sessionRunning) core.stopSession();
    _sessionRunning = false;
    _recentLoss = 0;
    await _start();
  }

  Future<void> _applyGyro(bool on) async {
    if (!state.isMobile) return;
    final s = state.settings;
    await core.setGyro(on ? s.gyroMode : 0, s.gyroSensitivity);
  }

  Future<void> _screenshot() async {
    await Future<void>.delayed(const Duration(milliseconds: 350)); // menu gone
    String? where;
    if (state.isMobile) {
      where = await core.mobileScreenshot();
    } else {
      where = await _desktopScreenshot();
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    showGlassToast(
      context,
      where == null ? 'Capture impossible' : 'Capture enregistrée · $where',
      icon: where == null ? Icons.error_outline_rounded : Icons.photo_camera_rounded,
    );
  }

  Future<String?> _desktopScreenshot() async {
    final f = core.latestFrame();
    if (f == null) return null;
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(f.rgba, f.width, f.height, ui.PixelFormat.rgba8888, done.complete);
    final img = await done.future;
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (png == null) return null;
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '.';
    final dir = Directory('$home${Platform.pathSeparator}Pictures${Platform.pathSeparator}PulseStream');
    await dir.create(recursive: true);
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final name = 'PulseStream_${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}.png';
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(png.buffer.asUint8List());
    return file.path;
  }

  DateTime? _sessionStart;
  double _dataBytes = 0; // received since the screen opened (estimate)
  double _recentLoss = 0; // decaying count of lost frames

  /// 0 = good, 1 = average, 2 = poor
  bool get _touchVisible => (_showTouch || _editingTouch) && !_touchHidden;

  int get _quality {
    final rtt = _stats.rttMs;
    // Over the Internet a 40-80 ms round trip is normal (Asobi/PXPlay do not
    // flag it): only real latency or lost frames count as a weak connection.
    final avgRtt = _viaPsn ? 90 : 40, poorRtt = _viaPsn ? 160 : 90;
    if (_recentLoss > 3 || rtt > poorRtt) return 2;
    if (_recentLoss > 0.5 || rtt > avgRtt) return 1;
    return 0;
  }

  String get _playTime {
    final start = _sessionStart;
    if (start == null) return '';
    final d = DateTime.now().difference(start);
    final h = d.inHours, m = d.inMinutes % 60;
    return h > 0 ? '$h h ${m.toString().padLeft(2, '0')}' : '$m min';
  }

  Future<void> _quitGame() async {
    // option (idea from akira): the console goes to rest mode when the game
    // is left from here
    if (state.settings.sleepOnExit && _sessionRunning && !widget.cloud) {
      core.sleepConsole();
      state.logs.add(LogLine(3, 'Console mise en mode repos en quittant'));
      await Future.delayed(const Duration(milliseconds: 700));
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _openMenu() async {
    _keyboard.reset();
    await showGlassSheet<void>(
      context: context,
      builder: (ctx) {
        void close(VoidCallback action) {
          Navigator.pop(ctx);
          action();
        }

        return StatefulBuilder(
          builder: (ctx, setSheet) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.name, style: G.title),
                            const SizedBox(height: 2),
                            Text(
                              _phase == _Phase.streaming
                                  ? '${state.settings.resolution.label} · ${state.settings.fps} i/s · ${const ['Connexion excellente', 'Connexion moyenne', 'Connexion faible'][_quality]}${_playTime.isEmpty ? '' : ' · en jeu depuis $_playTime'}'
                                  : _status,
                              style: G.caption,
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(icon: Icons.close_rounded, size: 38, onTap: () => Navigator.pop(ctx)),
                    ],
                  ),
                ),
                // quick actions grid
                Row(
                  children: [
                    _QuickAction(
                      icon: Icons.sports_esports_rounded,
                      label: 'Accueil PS',
                      onTap: () => close(core.goHome),
                    ),
                    _QuickAction(icon: Icons.keyboard_rounded, label: 'Texte', onTap: () => close(_openKeyboard)),
                    _QuickAction(
                      icon: Icons.insights_rounded,
                      label: 'Stats',
                      active: _showStats,
                      onTap: () => close(() => setState(() => _showStats = !_showStats)),
                    ),
                    _QuickAction(
                      icon: Icons.data_usage_rounded,
                      label: StatsOverlay.formatData(_dataBytes),
                      caption: 'Données',
                    ),
                    _QuickAction(
                      icon: Icons.logout_rounded,
                      label: 'Quitter',
                      color: G.red,
                      onTap: () async {
                        Navigator.pop(ctx);
                        await _quitGame();
                      },
                    ),
                    if (!widget.cloud)
                      _QuickAction(
                        icon: Icons.bedtime_rounded,
                        label: 'Mode repos',
                        onTap: () => close(core.sleepConsole),
                      ),
                    if (!state.isMobile)
                      _QuickAction(
                        icon: _fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                        label: 'Plein écran',
                        onTap: () => close(_toggleFullscreen),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                GlassRow(
                  icon: Icons.touch_app_rounded,
                  iconColor: const Color(0xFFBF5AF2),
                  title: 'Manette tactile',
                  trailing: GlassSwitch(
                    value: _showTouch,
                    onChanged: (v) {
                      setState(() => _showTouch = v);
                      setSheet(() {});
                    },
                  ),
                ),
                GlassRow(
                  icon: _lensOn ? Icons.map_rounded : Icons.map_outlined,
                  iconColor: const Color(0xFF30D158),
                  title: 'Carte',
                  subtitle: 'Agrandir une partie de l’image (mini-carte)',
                  trailing: GlassSwitch(
                    value: _lensOn,
                    onChanged: (v) {
                      setState(() {
                        _lensOn = v;
                        if (_lensOn && state.settings.lensMode == 0) state.settings.lensMode = state.isMobile ? 1 : 2;
                      });
                      state.saveSettings();
                      _applyDualScreen(true);
                      setSheet(() {});
                    },
                  ),
                ),
                GlassRow(
                  icon: Icons.crop_free_rounded,
                  iconColor: const Color(0xFF30D158),
                  title: 'Zone de la carte',
                  subtitle: 'Choisir la partie de l’image à agrandir',
                  trailing: const Icon(Icons.chevron_right_rounded, color: G.tertiary),
                  onTap: () => close(() => setState(() => _editingLens = true)),
                ),
                GlassRow(
                  icon: Icons.dashboard_customize_rounded,
                  iconColor: const Color(0xFFFF9F0A),
                  title: 'Personnaliser la manette',
                  subtitle: 'Déplacer et redimensionner les boutons',
                  trailing: const Icon(Icons.chevron_right_rounded, color: G.tertiary),
                  onTap: () => close(() => setState(() => _editingTouch = true)),
                ),
                GlassRow(
                  icon: _micOn ? Icons.mic_rounded : Icons.mic_off_rounded,
                  iconColor: const Color(0xFF30D158),
                  title: 'Micro (chat vocal)',
                  trailing: GlassSwitch(
                    value: _micOn,
                    onChanged: (v) async {
                      final ok = await core.setMicrophone(v);
                      if (!mounted) return;
                      setState(() => _micOn = v && ok);
                      setSheet(() {});
                      if (v && !ok) {
                        showGlassToast(context, 'Micro indisponible ou refusé', icon: Icons.mic_off_rounded);
                      }
                    },
                  ),
                ),
                GlassRow(
                  icon: state.settings.rumble ? Icons.vibration_rounded : Icons.mobile_off_rounded,
                  iconColor: const Color(0xFFBF5AF2),
                  title: 'Vibrations',
                  subtitle: Platform.isAndroid ? null : 'Et gâchettes adaptatives DualSense',
                  trailing: GlassSwitch(
                    value: state.settings.rumble,
                    onChanged: (v) {
                      state.settings.rumble = v;
                      if (!Platform.isAndroid) state.settings.triggers = v;
                      state.saveSettings();
                      setState(() {});
                      setSheet(() {});
                    },
                  ),
                ),
                GlassRow(
                  icon: Icons.photo_camera_rounded,
                  iconColor: const Color(0xFF64D2FF),
                  title: 'Capture d\'écran',
                  trailing: const Icon(Icons.chevron_right_rounded, color: G.tertiary),
                  onTap: () => close(_screenshot),
                ),
                if (_superResAvailable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_nativeFsr ? 'Super résolution (FSR)' : 'Super résolution', style: G.body),
                        const SizedBox(height: 8),
                        GlassSegmented<int>(
                          value: _superRes,
                          values: const [0, 1, 2, 3],
                          label: (v) => AppSettings.superResLabels[v],
                          onChanged: (v) {
                            setState(() => _superRes = v);
                            setSheet(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
    _focus.requestFocus();
  }

  // ------------------------------------------------------------------ UI

  /// Game shown while connecting to the console: same choice as its card on
  /// the home screen (the console's last game when its art is known, else
  /// the last game of the PSN account, else any recent game with art).
  GameInfo? get _consoleGame {
    bool art(GameInfo? g) => (g?.bestImage ?? '').startsWith('http');
    final own = widget.console?.lastGame;
    return [own, state.accountLastGame, state.heroGame, ...state.recentGames].firstWhere(art, orElse: () => null) ?? own;
  }

  List<Widget> _overlays() => [
    if (_phase == _Phase.connecting || _phase == _Phase.waking)
      _Connecting(
        status: _status,
        progress: _progress,
        ceiling: _ceiling,
        logo: widget.cloud ? null : _consoleGame?.logoUrl,
        waking: _phase == _Phase.waking,
        name: widget.name,
        ps5: widget.ps5,
        art: widget.cloud
            ? (widget.cloudGame!.landscapeUrl.isNotEmpty ? widget.cloudGame!.landscapeUrl : widget.cloudGame!.imageUrl)
            : _consoleGame?.bestImage,
      ),
    if (_phase == _Phase.ended)
      _Ended(message: _error ?? 'Session terminée', onRetry: _start, onBack: () => Navigator.of(context).pop()),
    if (_phase == _Phase.streaming && (_showTouch || _editingTouch))
      TouchControls(
        settings: state.settings,
        editing: _editingTouch,
        onMenu: _openMenu,
        onHiddenChanged: (h) => setState(() => _touchHidden = h),
        onEditDone: () {
          setState(() => _editingTouch = false);
          state.saveSettings();
        },
      ),
    if (_phase == _Phase.streaming && !_showStats && _quality > 0)
      Positioned(top: 12, right: 12, child: _QualityBadge(poor: _quality == 2)),
    if (_phase == _Phase.streaming && _showStats)
      // over the touch controller: centred (L1/L2 sit top left) and never
      // stealing touches from the buttons underneath
      Positioned(
        left: _touchVisible ? 0 : 12,
        right: _touchVisible ? 0 : null,
        top: 12,
        child: IgnorePointer(child: Align(alignment: _touchVisible ? Alignment.topCenter : Alignment.topLeft, child: StatsOverlay(stats: _stats, dataBytes: _dataBytes))),
      ),
    // the on-screen controller has its own menu button
    if (_phase != _Phase.ended && !(_phase == _Phase.streaming && (_showTouch || _editingTouch) && !_touchHidden))
      // in game the button hides: a tap (or the mouse) at the top brings it back
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: _phase == _Phase.streaming ? 64 : 56,
        child: MouseRegion(
          onEnter: (_) => _revealMenu(),
          onHover: (_) => _revealMenu(),
          child: GestureDetector(
            behavior: _phase == _Phase.streaming ? HitTestBehavior.opaque : HitTestBehavior.deferToChild,
            onTap: _revealMenu,
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: IgnorePointer(
                  ignoring: _phase == _Phase.streaming && !_menuShown,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 220),
                    opacity: _phase != _Phase.streaming ? 1 : (_menuShown ? 0.9 : 0),
                    child: GlassIconButton(icon: Icons.more_horiz_rounded, size: 40, tooltip: 'Menu (Échap)', onTap: _openMenu),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    if (_editingLens)
      Positioned(
        bottom: 24,
        left: 0,
        right: 0,
        child: Center(
          child: GlassPanel(
            radius: 22,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Placez le cadre sur la mini-carte', style: G.callout),
                const SizedBox(width: 14),
                GlassButton(
                  label: 'Terminé',
                  prominent: true,
                  onTap: () {
                    setState(() => _editingLens = false);
                    state.saveSettings();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final stretch = state.settings.stretch;
    final texture = _textureId == null ? const SizedBox.shrink() : _video();

    return PopScope(
      canPop: _phase == _Phase.ended,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _openMenu();
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: _phase == _Phase.streaming && _textureId != null
              ? LensStage(
                  video: () => texture,
                  lensVideo: () => Texture(textureId: _textureId!, filterQuality: FilterQuality.medium),
                  settings: state.settings,
                  screens: _screens,
                  lensOn: _lensOn,
                  editing: _editingLens,
                  stretch: stretch,
                  onChanged: state.saveSettings,
                  overlay: Stack(fit: StackFit.expand, children: _overlays()),
                )
              : Stack(fit: StackFit.expand, children: _overlays()),
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({required this.icon, required this.label, this.onTap, this.active = false, this.caption, this.color});
  final IconData icon;
  /// Filled tile (e.g. red for "Quitter").
  final Color? color;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  /// Small grey text under the label (information tiles).
  final String? caption;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Pressable(
        onTap: onTap,
        child: GlassPanel(
          radius: 22,
          shadow: false,
          tint: color ?? (active ? G.accent : null),
          tintStrength: color != null ? 0.85 : (active ? 0.35 : 0.0),
          padding: EdgeInsets.symmetric(vertical: caption == null ? 16 : 10),
          child: Column(
            children: [
              Icon(icon, color: color != null ? Colors.white : G.label, size: 26),
              const SizedBox(height: 8),
              Text(
                label,
                style: G.caption.copyWith(color: color != null ? Colors.white : G.label,
                    fontWeight: color != null ? FontWeight.w700 : null),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (caption != null)
                Text(caption!, style: G.caption.copyWith(color: G.tertiary, fontSize: 11), maxLines: 1),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Connecting extends StatefulWidget {
  const _Connecting({
    required this.status,
    required this.waking,
    required this.name,
    required this.ps5,
    required this.progress,
    required this.ceiling,
    this.art,
    this.logo,
  });
  final String? art;
  final String? logo;
  final String status;
  final bool waking;
  final String name;
  final bool ps5;

  /// Step reached (0–1) and the value of the next one.
  final double progress;
  final double ceiling;

  @override
  State<_Connecting> createState() => _ConnectingState();
}

/// Loading screen in the spirit of Apple's: the game's artwork, its logo,
/// a thin progress bar and one line of text.
class _ConnectingState extends State<_Connecting> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _started = DateTime.now();
  DateTime _stepAt = DateTime.now();
  double _shown = 0;

  @override
  void initState() {
    super.initState();
    // (a lazy field was never read before dispose: the bar never moved)
    _ticker = createTicker(_tick)..start();
  }

  @override
  void didUpdateWidget(covariant _Connecting old) {
    super.didUpdateWidget(old);
    if (old.progress != widget.progress) _stepAt = DateTime.now();
  }

  void _tick(Duration _) {
    // creep towards the next step while waiting, never reaching it
    final waited = DateTime.now().difference(_stepAt).inMilliseconds / 1000;
    final span = math.max(0.0, widget.ceiling - widget.progress);
    final goal = widget.progress + span * 0.9 * (1 - math.exp(-waited / 9));
    final next = _shown + (goal - _shown) * 0.06;
    if ((next - _shown).abs() > 0.0005 || DateTime.now().difference(_started).inMilliseconds % 1000 < 20) {
      setState(() => _shown = next);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final art = widget.art;
    final logo = widget.logo;
    final elapsed = DateTime.now().difference(_started).inSeconds;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (art != null) ...[
            // slow zoom, like the Apple TV screensaver
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 1.04, end: 1.14),
              duration: const Duration(seconds: 40),
              builder: (context, s, child) => Transform.scale(scale: s, child: child),
              child: GameImage(url: art, blur: 18, opacity: 0.55),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: 1.1,
                  colors: [Color(0x66000000), Color(0xE6000000)],
                ),
              ),
            ),
          ] else
            const AuroraBackground(child: SizedBox.expand()),
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 96,
                    child: logo != null && !widget.waking
                        ? Image(
                            image: gameImageProvider(logo),
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, _, _) => _icon(),
                          )
                        : _icon(),
                  ),
                  const SizedBox(height: 34),
                  // the bar
                  SizedBox(
                    width: 260,
                    height: 5,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: Stack(
                        children: [
                          const Positioned.fill(child: ColoredBox(color: Color(0x33FFFFFF))),
                          FractionallySizedBox(
                            widthFactor: _shown.clamp(0.0, 1.0),
                            child: const ColoredBox(color: Colors.white, child: SizedBox.expand()),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: Text(
                      widget.status,
                      key: ValueKey(widget.status),
                      textAlign: TextAlign.center,
                      style: G.callout.copyWith(color: Colors.white.withValues(alpha: 0.85)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${widget.name}${elapsed >= 5 ? ' · $elapsed s' : ''}',
                    style: G.caption.copyWith(color: Colors.white.withValues(alpha: 0.45)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _icon() => Icon(
    widget.waking ? Icons.power_settings_new_rounded : Icons.sports_esports_rounded,
    size: 64,
    color: Colors.white.withValues(alpha: 0.9),
  );
}

class _Ended extends StatelessWidget {
  const _Ended({required this.message, required this.onRetry, required this.onBack});
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => AuroraBackground(
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: GlassPanel(
            radius: 36,
            padding: const EdgeInsets.fromLTRB(26, 30, 26, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(color: G.red.withValues(alpha: 0.18), shape: BoxShape.circle),
                  child: const Icon(Icons.link_off_rounded, size: 32, color: G.red),
                ),
                const SizedBox(height: 18),
                Text('Connexion interrompue', style: G.title.copyWith(fontSize: 20)),
                const SizedBox(height: 10),
                Text(message, textAlign: TextAlign.center, style: G.callout),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: GlassButton(label: 'Retour', onTap: onBack),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GlassButton(
                        label: 'Réessayer',
                        icon: Icons.refresh_rounded,
                        prominent: true,
                        onTap: onRetry,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Small warning shown only when the connection degrades (hidden when all is well).
class _QualityBadge extends StatelessWidget {
  const _QualityBadge({required this.poor});

  final bool poor;

  @override
  Widget build(BuildContext context) {
    final color = poor ? G.red : const Color(0xFFFFD60A);
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: Color.alphaBlend(color.withValues(alpha: 0.18), Colors.black.withValues(alpha: 0.55)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(poor ? Icons.signal_wifi_bad_rounded : Icons.network_wifi_2_bar_rounded, size: 15, color: color),
            const SizedBox(width: 5),
            Text(poor ? 'Connexion faible' : 'Connexion moyenne', style: G.caption.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}
