// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../app.dart';
import '../input/keyboard_input.dart';
import '../models/console.dart';
import '../services/app_state.dart';
import '../widgets/stats_overlay.dart';
import '../widgets/touch_controls.dart';

enum _Phase { waking, connecting, streaming, ended }

class StreamScreen extends StatefulWidget {
  const StreamScreen({super.key, required this.console});

  final RegisteredConsole console;

  @override
  State<StreamScreen> createState() => _StreamScreenState();
}

class _StreamScreenState extends State<StreamScreen> {
  final state = AppState.instance;
  final _keyboard = KeyboardInput();
  final _focus = FocusNode();

  PlayBridgeCore get core => state.core;

  _Phase _phase = _Phase.connecting;
  String _status = 'Connexion…';
  String? _error;
  int? _textureId;
  StreamSubscription<SessionEvent>? _sub;
  Timer? _statsTimer;
  StreamStats _stats = const StreamStats();
  bool _showStats = false;
  bool _showTouch = false;
  bool _fullscreen = false;
  bool _sessionRunning = false;
  bool _pinDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _showStats = state.settings.showStats;
    _showTouch = state.touchControlsEnabled;
    _enterStreamMode();
    _start();
  }

  Future<void> _enterStreamMode() async {
    if (state.isMobile) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    }
    await core.setKeepScreenOn(true);
    await core.setGamepadCapture(true);
  }

  Future<void> _leaveStreamMode() async {
    await core.setGamepadCapture(false);
    await core.setKeepScreenOn(false);
    if (_fullscreen) await core.setFullscreen(false);
    if (state.isMobile) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations([]);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _statsTimer?.cancel();
    _keyboard.reset();
    if (_sessionRunning) core.stopSession();
    core.disposeVideoTexture();
    _leaveStreamMode();
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ flow

  Future<void> _start() async {
    setState(() {
      _error = null;
      _phase = _Phase.connecting;
      _status = 'Connexion…';
    });
    final c = widget.console;

    if (state.settings.autoWake && c.host.isNotEmpty) {
      final ok = await _wakeIfNeeded(c);
      if (!mounted) return;
      if (!ok) {
        _fail('La console ne répond pas. Vérifiez qu\'elle est allumée ou en mode repos '
            'avec « Rester connecté à Internet » activé.');
        return;
      }
    }

    final s = state.settings;
    try {
      _textureId = await core.createVideoTexture(s.resolution.width, s.resolution.height);
      if (!mounted) return;
      _sub?.cancel();
      _sub = core.sessionEvents.listen(_onEvent);
      core.startSession(SessionConfig(
        host: c.host,
        ps5: c.ps5,
        registKey: c.registKey,
        morning: c.morning,
        width: s.resolution.width,
        height: s.resolution.height,
        fps: s.fps,
        bitrateKbps: s.bitrateKbps,
        codec: c.ps5 ? s.codec : VideoCodec.h264,
        dualSense: s.dualSense,
        hardwareDecode: s.hardwareDecode,
        audio: s.audioEnabled,
        audioBufferMs: s.audioBufferMs,
      ));
      _sessionRunning = true;
      setState(() => _status = 'Ouverture de la session sur ${c.nickname}…');
    } catch (e) {
      _fail('Impossible de démarrer le stream : $e');
    }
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
        setState(() => _phase = _Phase.streaming);
        _statsTimer?.cancel();
        _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted && _showStats) setState(() => _stats = core.stats());
        });
        _focus.requestFocus();
      case 'login_pin':
        _askLoginPin(e.get<bool>('incorrect') ?? false);
      case 'quit':
        _statsTimer?.cancel();
        core.stopSession();
        _sessionRunning = false;
        if (e.get<bool>('error') ?? true) {
          final remote = e.get<String>('remote_str');
          _fail(_quitMessage(e.get<String>('reason_str') ?? 'Session terminée', remote));
        } else if (mounted) {
          Navigator.of(context).pop();
        }
      case 'keyboard_open':
        _openKeyboard();
      case 'nickname':
        final name = e.get<String>('name');
        if (name != null && name.isNotEmpty && name != widget.console.nickname) {
          widget.console.nickname = name;
          state.saveConsoles();
        }
    }
  }

  String _quitMessage(String reason, String? remote) {
    if (reason.contains('In Use')) return 'La console est déjà utilisée par une autre session Remote Play.';
    if (reason.contains('Crash')) return 'Le service Remote Play de la console a planté. Redémarrez la console.';
    if (reason.contains('Version')) return 'Version du protocole non prise en charge par la console.';
    if (reason.contains('Connection Refused')) {
      return 'Connexion refusée. La Lecture à distance est-elle activée et la console appairée ?';
    }
    return remote != null && remote.isNotEmpty ? '$reason ($remote)' : reason;
  }

  Future<void> _askLoginPin(bool incorrect) async {
    if (_pinDialogOpen) return;
    _pinDialogOpen = true;
    final ctrl = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Code de connexion'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(incorrect ? 'Code incorrect, réessayez.' : 'Saisissez le code de connexion de votre compte PSN.'),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 4,
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Valider')),
        ],
      ),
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
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clavier'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onChanged: core.keyboardSetText,
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Envoyer')),
        ],
      ),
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

  Future<void> _openMenu() async {
    _keyboard.reset();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: PBColors.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.home_rounded),
              title: const Text('Écran d\'accueil PlayStation'),
              onTap: () {
                Navigator.pop(ctx);
                core.goHome();
              },
            ),
            ListTile(
              leading: const Icon(Icons.keyboard_rounded),
              title: const Text('Envoyer du texte'),
              onTap: () {
                Navigator.pop(ctx);
                _openKeyboard();
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.touch_app_rounded),
              title: const Text('Commandes tactiles'),
              value: _showTouch,
              onChanged: (v) {
                setState(() => _showTouch = v);
                Navigator.pop(ctx);
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.speed_rounded),
              title: const Text('Statistiques'),
              value: _showStats,
              onChanged: (v) {
                setState(() => _showStats = v);
                Navigator.pop(ctx);
              },
            ),
            if (!state.isMobile)
              SwitchListTile(
                secondary: const Icon(Icons.fullscreen_rounded),
                title: const Text('Plein écran (F11)'),
                value: _fullscreen,
                onChanged: (_) {
                  Navigator.pop(ctx);
                  _toggleFullscreen();
                },
              ),
            ListTile(
              leading: const Icon(Icons.bedtime_rounded),
              title: const Text('Mettre la console en mode repos'),
              onTap: () {
                Navigator.pop(ctx);
                core.sleepConsole();
              },
            ),
            ListTile(
              leading: const Icon(Icons.logout_rounded, color: PBColors.circle),
              title: const Text('Quitter le stream'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).pop();
              },
            ),
          ]),
        ),
      ),
    );
    _focus.requestFocus();
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final stretch = state.settings.stretch;
    final texture = _textureId == null ? const SizedBox.shrink() : Texture(textureId: _textureId!);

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
          body: Stack(fit: StackFit.expand, children: [
            if (_phase == _Phase.streaming)
              stretch
                  ? SizedBox.expand(child: texture)
                  : Center(child: AspectRatio(aspectRatio: 16 / 9, child: texture)),
            if (_phase == _Phase.connecting || _phase == _Phase.waking) _Connecting(status: _status, waking: _phase == _Phase.waking),
            if (_phase == _Phase.ended)
              _Ended(
                message: _error ?? 'Session terminée',
                onRetry: _start,
                onBack: () => Navigator.of(context).pop(),
              ),
            if (_phase == _Phase.streaming && _showTouch)
              TouchControls(opacity: state.settings.touchOpacity),
            if (_phase == _Phase.streaming && _showStats)
              Positioned(left: 12, top: 12, child: StatsOverlay(stats: _stats)),
            if (_phase != _Phase.ended)
              Positioned(
                top: 6,
                left: 0,
                right: 0,
                child: Center(
                  child: IconButton(
                    tooltip: 'Menu (Échap)',
                    style: IconButton.styleFrom(backgroundColor: Colors.black38),
                    icon: const Icon(Icons.more_horiz_rounded, color: Colors.white70),
                    onPressed: _openMenu,
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class _Connecting extends StatelessWidget {
  const _Connecting({required this.status, required this.waking});
  final String status;
  final bool waking;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(waking ? Icons.power_settings_new_rounded : Icons.cast_connected_rounded,
              size: 56, color: PBColors.primary),
          const SizedBox(height: 24),
          const SizedBox(width: 220, child: LinearProgressIndicator()),
          const SizedBox(height: 16),
          Text(status, style: const TextStyle(color: Colors.white70)),
          if (Platform.isAndroid) ...[
            const SizedBox(height: 8),
            const Text('Astuce : connectez une manette Bluetooth pour une meilleure expérience',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
          ],
        ]),
      );
}

class _Ended extends StatelessWidget {
  const _Ended({required this.message, required this.onRetry, required this.onBack});
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.link_off_rounded, size: 48, color: PBColors.circle),
                const SizedBox(height: 16),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  OutlinedButton(onPressed: onBack, child: const Text('Retour')),
                  const SizedBox(width: 12),
                  FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer')),
                ]),
              ]),
            ),
          ),
        ),
      );
}
