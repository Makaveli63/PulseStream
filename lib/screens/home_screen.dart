// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:quick_actions/quick_actions.dart';

import '../models/console.dart';
import '../services/app_state.dart';
import '../ui/glass.dart';
import '../widgets/stats_overlay.dart';
import '../widgets/console_card.dart';
import '../widgets/psn_account_card.dart';
import 'logs_screen.dart';
import 'register_screen.dart';
import 'settings_screen.dart';
import 'stream_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final state = AppState.instance;

  @override
  void initState() {
    super.initState();
    state.startDiscovery();
    state.refreshPsnDevices();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _autoResume();
    });
    _setupShortcuts();
  }

  // Home-screen shortcuts (long press on the app icon): "Jouer" on each
  // console, most recently used first.
  void _setupShortcuts() {
    if (!(Platform.isAndroid || Platform.isIOS)) return;
    const qa = QuickActions();
    qa.initialize((type) {
      if (!mounted || !type.startsWith('play:')) return;
      _resumed = true;
      final c = state.consoles.where((e) => e.mac == type.substring(5)).firstOrNull;
      if (c != null && !_inStream) _play(c);
    });
    _refreshShortcuts();
  }

  void _refreshShortcuts() {
    if (!(Platform.isAndroid || Platform.isIOS)) return;
    const qa = QuickActions();
    final last = state.settings.lastConsoleMac;
    final list = [...state.consoles]..sort((a, b) => (b.mac == last ? 1 : 0) - (a.mac == last ? 1 : 0));
    qa.setShortcutItems([
      for (final c in list.take(3))
        ShortcutItem(type: 'play:${c.mac}', localizedTitle: list.length == 1 ? 'Jouer' : 'Jouer · ${c.nickname}'),
    ]).catchError((_) {});
  }

  static bool _inStream = false;

  @override
  void dispose() {
    state.stopDiscovery();
    super.dispose();
  }

  Future<void> _play(RegisteredConsole c) {
    state.settings.lastConsoleMac = c.mac;
    state.saveSettings();
    return _stream(StreamScreen(console: c));
  }

  static bool _resumed = false; // only once per app launch

  void _autoResume() {
    if (_resumed) return;
    _resumed = true;
    final mac = state.settings.lastConsoleMac;
    if (!state.settings.autoResume || mac == null) return;
    final c = state.consoles.where((e) => e.mac == mac).firstOrNull;
    if (c != null) _play(c);
  }

  Future<void> _stream(Widget screen) async {
    if (_inStream) return;
    _inStream = true;
    state.stopDiscovery();
    try {
      await _pushStream(screen);
    } finally {
      _inStream = false;
    }
    if (mounted) _refreshShortcuts();
  }

  Future<void> _pushStream(Widget screen) async {
    await Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 450),
        pageBuilder: (_, _, _) => screen,
        transitionsBuilder: (_, anim, _, child) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween(begin: 0.92, end: 1.0).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );
    if (mounted) state.startDiscovery();
    final used = state.lastSessionData;
    state.lastSessionData = null;
    if (used != null && used >= 1e6 && mounted) {
      showGlassToast(
        context,
        'Session terminée · ${StatsOverlay.formatData(used)} utilisés${state.lastSessionMobile ? ' en données mobiles' : ''}',
        icon: Icons.data_usage_rounded,
      );
    }
  }

  void _wake(RegisteredConsole c) {
    // Away from home the local wake packet can't reach the console: a PSN
    // session wakes a PS5 from rest mode (like Remote Play), so start one.
    final away = state.discoveredFor(c) == null;
    if (away && (c.duidHex?.isNotEmpty ?? false) && state.psnSignedIn) {
      showGlassToast(context, 'Réveil de ${c.nickname} via Internet…', icon: Icons.public_rounded);
      _play(c);
      return;
    }
    try {
      state.core.wakeup(c.host, c.registKey, ps5: c.ps5);
      showGlassToast(context, 'Réveil de ${c.nickname} envoyé', icon: Icons.power_settings_new_rounded);
    } catch (e) {
      showGlassToast(context, 'Réveil impossible', icon: Icons.error_rounded);
    }
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  Future<void> _editConsole(RegisteredConsole c) async {
    final nameCtrl = TextEditingController(text: c.nickname);
    final hostCtrl = TextEditingController(text: c.host);
    var manual = c.manualHost;
    final result = await showGlassDialog<String>(
      context: context,
      title: c.nickname,
      content: StatefulBuilder(
        builder: (ctx, setD) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlassTextField(controller: nameCtrl, label: 'Nom', icon: Icons.label_rounded),
            const SizedBox(height: 12),
            GlassTextField(controller: hostCtrl, label: 'Adresse IP ou nom d\'hôte', icon: Icons.lan_rounded),
            const SizedBox(height: 8),
            GlassRow(
              title: 'Console à distance',
              subtitle: 'VPN ou redirection de ports',
              trailing: GlassSwitch(value: manual, onChanged: (v) => setD(() => manual = v)),
            ),
            Pressable(
              onTap: () => Navigator.pop(ctx, 'delete'),
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Supprimer la console', style: G.body.copyWith(color: G.red)),
              ),
            ),
          ],
        ),
      ),
      actions: (ctx) => [
        GlassButton(label: 'Annuler', onTap: () => Navigator.pop(ctx)),
        GlassButton(label: 'Enregistrer', prominent: true, onTap: () => Navigator.pop(ctx, 'save')),
      ],
    );
    if (result == 'save') {
      c.nickname = nameCtrl.text.trim().isEmpty ? c.nickname : nameCtrl.text.trim();
      c.host = hostCtrl.text.trim();
      c.manualHost = manual;
      await state.addConsole(c); // saves + refreshes unicast probes
    } else if (result == 'delete' && mounted) {
      final ok = await showGlassDialog<bool>(
        context: context,
        title: 'Supprimer ${c.nickname} ?',
        content: Text(
          'Il faudra appairer de nouveau la console pour jouer.',
          style: G.callout,
          textAlign: TextAlign.center,
        ),
        actions: (ctx) => [
          GlassButton(label: 'Annuler', onTap: () => Navigator.pop(ctx, false)),
          GlassButton(label: 'Supprimer', prominent: true, color: G.red, onTap: () => Navigator.pop(ctx, true)),
        ],
      );
      if (ok == true) await state.removeConsole(c);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final width = MediaQuery.sizeOf(context).width;
        final columns = width > 1180 ? 3 : (width > 700 ? 2 : 1);
        final unpaired = state.unpairedHosts;
        final n = state.consoles.length;

        if (state.initError != null) {
          return GlassPage(
            title: 'PulseStream',
            showBack: false,
            children: [
              GlassPanel(
                padding: const EdgeInsets.all(24),
                child: Text('Le moteur natif n\'a pas pu démarrer :\n${state.initError}', style: G.body),
              ),
            ],
          );
        }

        return GlassPage(
          title: 'Consoles',
          subtitle: n == 0
              ? 'Jouez à votre PS5 ou PS4 sur cet appareil'
              : '$n console${n > 1 ? 's' : ''} appairée${n > 1 ? 's' : ''}',
          showBack: false,
          maxWidth: 1240,
          actions: [
            GlassIconButton(
              icon: Icons.receipt_long_rounded,
              tooltip: 'Journal',
              onTap: () => _push(const LogsScreen()),
            ),
            GlassIconButton(
              icon: Icons.settings_rounded,
              tooltip: 'Réglages',
              onTap: () => _push(const SettingsScreen()),
            ),
          ],
          floating: GlassButton(
            label: 'Ajouter une console',
            icon: Icons.add_rounded,
            prominent: true,
            height: 56,
            onTap: () => _push(const RegisterScreen()),
          ),
          children: [
            const _TipsBanner(),
            const SizedBox(height: 18),
            if (n == 0)
              const _EmptyState()
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: 18,
                  crossAxisSpacing: 18,
                  mainAxisExtent: 262,
                ),
                itemCount: n,
                itemBuilder: (context, i) {
                  final c = state.consoles[i];
                  return ConsoleCard(
                    console: c,
                    discovered: state.discoveredFor(c),
                    onPlay: () => _play(c),
                    onWake: () => _wake(c),
                    onEdit: () => _editConsole(c),
                  );
                },
              ),
            const SizedBox(height: 30),
            if (!state.psnSignedIn) ...[
              PsnAccountCard(onChanged: state.refreshPsnDevices),
              const SizedBox(height: 26),
            ] else if (state.unpairedPsnDevices.isNotEmpty || state.psnDevicesLoading || state.psnDevicesError != null)
              GlassSection(
                header: 'Sur votre compte PlayStation',
                footer:
                    state.psnDevicesError ??
                    'Jouez depuis n\'importe où, sans code ni configuration : la console est appairée automatiquement.',
                children: [
                  if (state.psnDevicesLoading && state.psnDevices.isEmpty)
                    const GlassRow(
                      icon: Icons.cloud_sync_rounded,
                      iconColor: G.grey,
                      title: 'Récupération de vos consoles…',
                      trailing: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: G.secondary),
                      ),
                    ),
                  for (final d in state.unpairedPsnDevices)
                    GlassRow(
                      icon: Icons.public_rounded,
                      iconColor: d.ps5 ? G.accent : const Color(0xFF5E5CE6),
                      title: d.name,
                      subtitle: d.remotePlayEnabled
                          ? '${d.ps5 ? 'PS5' : 'PS4'} · via Internet'
                          : '${d.ps5 ? 'PS5' : 'PS4'} · Lecture à distance désactivée sur la console',
                      trailing: GlassButton(
                        label: 'Jouer',
                        icon: Icons.play_arrow_rounded,
                        prominent: true,
                        height: 40,
                        onTap: d.remotePlayEnabled ? () => _stream(StreamScreen(psnDevice: d)) : null,
                      ),
                    ),
                ],
              ),
            GlassSection(
              header: 'Sur votre réseau',
              footer: unpaired.isEmpty
                  ? 'Recherche des consoles allumées ou en mode repos…'
                  : 'Touchez une console pour l\'appairer avec cet appareil.',
              children: [
                if (unpaired.isEmpty)
                  const GlassRow(
                    icon: Icons.wifi_find_rounded,
                    iconColor: G.grey,
                    title: 'Aucune nouvelle console détectée',
                  )
                else
                  for (final h in unpaired)
                    GlassRow(
                      icon: Icons.sports_esports_rounded,
                      iconColor: h.ps5 ? G.accent : const Color(0xFF5E5CE6),
                      title: h.name,
                      subtitle: '${h.ps5 ? 'PS5' : 'PS4'} • ${h.address}',
                      trailing: StatusPill(
                        label: h.isReady ? 'Allumée' : 'En veille',
                        color: h.isReady ? G.green : G.orange,
                      ),
                      onTap: () => _push(RegisterScreen(host: h)),
                    ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) => GlassPanel(
    padding: const EdgeInsets.fromLTRB(28, 36, 28, 32),
    child: Column(
      children: [
        Container(
          width: 96,
          height: 96,
          decoration: ShapeDecoration(
            shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(30)),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF3A8DFF), Color(0xFF6E3BFF)],
            ),
            shadows: [BoxShadow(color: G.accent.withValues(alpha: 0.5), blurRadius: 40, offset: const Offset(0, 12))],
          ),
          child: const Icon(Icons.sports_esports_rounded, size: 52, color: Colors.white),
        ),
        const SizedBox(height: 26),
        Text('Aucune console appairée', style: G.title, textAlign: TextAlign.center),
        const SizedBox(height: 10),
        Text(
          'Allumez votre PS5 ou PS4, activez la Lecture à distance dans ses paramètres, '
          'puis touchez « Ajouter une console ».',
          style: G.callout,
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}

/// Rotating tips, like Asobi's banner.
class _TipsBanner extends StatefulWidget {
  const _TipsBanner();

  @override
  State<_TipsBanner> createState() => _TipsBannerState();
}

class _TipsBannerState extends State<_TipsBanner> {
  static const _tips = [
    'Pour ouvrir le menu pendant le jeu, appuyez simultanément sur L3 + OPTIONS de votre manette.',
    'Hors de chez vous, connectez-vous à PlayStation Network : la connexion passe automatiquement par Internet.',
    'Touchez l\'icône de réglages d\'une console pour changer la résolution, le débit ou la super résolution.',
    'Une manette Bluetooth masque automatiquement la manette tactile.',
    'Sur PC, Échap ouvre le menu et F11 passe en plein écran.',
  ];
  int _i = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 9), (_) => setState(() => _i = (_i + 1) % _tips.length));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GlassPanel(
    radius: 22,
    shadow: false,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
    child: Row(
      children: [
        const Icon(Icons.lightbulb_rounded, color: Color(0xFFFFD60A), size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 500),
            // fade out, then in: the two tips never overlap (slow tablets)
            switchInCurve: const Interval(0.5, 1, curve: Curves.easeOut),
            switchOutCurve: const Interval(0.5, 1, curve: Curves.easeIn),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.centerLeft,
              children: [...previous, ?current],
            ),
            child: Text(
              _tips[_i],
              key: ValueKey(_i),
              style: G.callout.copyWith(color: G.label),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    ),
  );
}
