// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:app_links/app_links.dart';
import 'package:playbridge_core/playbridge_core.dart';
import 'package:quick_actions/quick_actions.dart';

import '../models/console.dart';
import '../services/app_state.dart';
import '../services/game_art.dart';
import '../services/updater.dart';
import '../ui/glass.dart';
import '../widgets/stats_overlay.dart';
import '../widgets/cloud_view.dart';
import '../widgets/console_card.dart';
import '../widgets/game_backdrop.dart';
import 'logs_screen.dart';
import 'consoles_screen.dart';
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
    _setupLinks();
    state.updateHomeWidget();
    Updater.instance.check();
  }

  // pulsestream://play (iPhone widget): start the last console
  StreamSubscription<Uri>? _links;

  void _setupLinks() {
    if (!(Platform.isIOS || Platform.isAndroid)) return;
    final links = AppLinks();
    void handle(Uri? u) {
      if (u == null || u.scheme != 'pulsestream' || u.host != 'play') return;
      if (!mounted || _allConsoles().isEmpty || _inStream) return;
      _resumed = true;
      _play(_lastConsole());
    }
    links.getInitialLink().then(handle).catchError((_) {});
    _links = links.uriLinkStream.listen(handle, onError: (_) {});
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
    _links?.cancel();
    state.stopDiscovery();
    super.dispose();
  }

  Future<void> _play(RegisteredConsole c) {
    state.settings.lastConsoleMac = c.mac;
    state.saveSettings();
    final psn = _psnCards[c.mac];
    if (psn != null) return _stream(StreamScreen(psnDevice: psn));
    return _stream(StreamScreen(console: c));
  }

  static bool _resumed = false; // only once per app launch

  void _autoResume() {
    if (_resumed) return;
    _resumed = true;
    final mac = state.settings.lastConsoleMac;
    if (!state.settings.autoResume || mac == null) return;
    final c = _allConsoles().where((e) => e.mac == mac).firstOrNull;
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
      // PS5: PSN cloud wake without starting a game; else start Remote Play
      showGlassToast(context, 'Réveil de ${c.nickname} via Internet…', icon: Icons.public_rounded);
      if (c.ps5) {
        state.wakeViaPsn(c.duidHex!).then((ok) {
          if (!mounted) return;
          showGlassToast(context, ok ? 'Réveil envoyé : ${c.nickname} démarre' : 'Réveil via Internet impossible',
              icon: ok ? Icons.power_settings_new_rounded : Icons.error_rounded);
        });
      } else {
        _play(c);
      }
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
        final all = _allConsoles();
        final n = all.length;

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
          title: '',
          showBack: false,
          maxWidth: 1240,
          leading: const _DataBanner(),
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
          children: [
            const _UpdateBanner(),
            HomeModeTabs(
              value: state.settings.homeTab,
              onChanged: (t) {
                state.settings.homeTab = t;
                state.saveSettings();
                setState(() {});
              },
            ),
            const SizedBox(height: 18),
            if (state.settings.homeTab == 1)
              CloudView(onPlay: (g) => _stream(StreamScreen(cloudGame: g)))
            else if (n == 0) ...[
              const _EmptyState(),
              const SizedBox(height: 16),
              Center(
                child: GlassButton(
                  label: 'Ajouter une console',
                  icon: Icons.add_rounded,
                  prominent: true,
                  height: 54,
                  onTap: () => _push(const ConsolesScreen()),
                ),
              ),
            ] else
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
                  final c = all[i];
                  final viaPsn = _psnCards.containsKey(c.mac);
                  return ConsoleCard(
                    console: c,
                    discovered: viaPsn ? null : state.discoveredFor(c),
                    onPlay: () => _play(c),
                    onWake: () => viaPsn ? _play(c) : _wake(c),
                    onEdit: () => viaPsn ? _push(const ConsolesScreen()) : _editConsole(c),
                  );
                },
              ),
            if (state.settings.homeTab == 0 && n > 0 && state.recentGames.isNotEmpty) ...[
              const SizedBox(height: 18),
              _RecentGames(
                games: state.recentGames,
                columns: width > 1180 ? 8 : (width > 700 ? 6 : 4),
                onTap: (g) {
                  // the game becomes the backdrop of the connection screen;
                  // Remote Play opens on the console's home, the game is
                  // one press of ✕ away there
                  state.pickedGame = g;
                  _play(_lastConsole());
                },
              ),
            ],
          ],
        );
      },
    );
  }

  RegisteredConsole _lastConsole() {
    final all = _allConsoles();
    final mac = state.settings.lastConsoleMac;
    return all.where((c) => c.mac == mac).firstOrNull ?? all.first;
  }

  /// Paired consoles, then the PSN account consoles not paired on this
  /// device yet (played via Internet, paired automatically on first play).
  final Map<String, PsnDevice> _psnCards = {};

  List<RegisteredConsole> _allConsoles() {
    final list = [...state.consoles];
    // Like the iPhone: a single console on the home screen. With no paired
    // console, show the account console last played (else the first one,
    // the account's main console); the others stay in Consoles.
    final psn = state.unpairedPsnDevices.where((d) => d.remotePlayEnabled).toList();
    final last = state.settings.lastConsoleMac;
    final pick = psn.where((d) => 'psn:${d.duidHex.toLowerCase()}' == last).firstOrNull ?? psn.firstOrNull;
    final shown = list.isEmpty && pick != null ? [pick] : <PsnDevice>[];
    for (final d in state.unpairedPsnDevices) {
      _psnCards['psn:${d.duidHex.toLowerCase()}'] = d;
    }
    for (final d in shown) {
      final mac = 'psn:${d.duidHex.toLowerCase()}';
      _psnCards[mac] = d;
      list.add(RegisteredConsole(
        mac: mac,
        nickname: d.name,
        host: '',
        ps5: d.ps5,
        target: 0,
        registKeyHex: '',
        morningHex: '',
        duidHex: d.duidHex,
      ));
    }
    return list;
  }
}

/// Recently played games of the PSN account, under the console card.
class _RecentGames extends StatelessWidget {
  const _RecentGames({required this.games, required this.columns, required this.onTap});
  final List<GameInfo> games;
  final int columns;
  final ValueChanged<GameInfo> onTap;

  static String? _ago(DateTime? t) {
    if (t == null) return null;
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 60) return 'À l\'instant';
    if (d.inHours < 24) return 'Il y a ${d.inHours} h';
    if (d.inDays == 1) return 'Hier';
    if (d.inDays < 30) return 'Il y a ${d.inDays} jours';
    if (d.inDays < 365) return 'Il y a ${d.inDays ~/ 30} mois';
    return 'Il y a plus d\'un an';
  }

  @override
  Widget build(BuildContext context) {
    final shown = games.where((g) => g.coverUrl != null || g.bestImage != null).take(12).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    // card width: a few covers per screen width, bigger on large windows
    final cardW = columns >= 8 ? 168.0 : (columns >= 6 ? 150.0 : 124.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
          child: Row(
            children: [
              Text('Joués récemment', style: G.title.copyWith(fontSize: 20)),
              const Spacer(),
              Text('Toucher pour jouer', style: G.caption),
            ],
          ),
        ),
        SizedBox(
          height: cardW + 62,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            itemCount: shown.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) {
              final g = shown[i];
              final sub = [_ago(g.playedAt), g.playTimeLabel].whereType<String>().join(' · ');
              return SizedBox(
                width: cardW,
                child: Pressable(
                  onTap: () => onTap(g),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: cardW,
                        height: cardW,
                        decoration: ShapeDecoration(
                          shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(22)),
                          shadows: const [BoxShadow(color: Color(0x66000000), blurRadius: 18, offset: Offset(0, 8))],
                        ),
                        child: ClipRSuperellipse(
                          borderRadius: BorderRadius.circular(22),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(color: Colors.white.withValues(alpha: 0.08)),
                              Image(
                                image: ResizeImage.resizeIfNeeded(
                                    (cardW * 2).round(), null, gameImageProvider(g.coverUrl ?? g.bestImage!)),
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(g.name, style: G.caption, textAlign: TextAlign.center, maxLines: 3),
                                  ),
                                ),
                              ),
                              if (i == 0)
                                Positioned(
                                  left: 8,
                                  top: 8,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: ShapeDecoration(
                                      shape: const StadiumBorder(),
                                      color: Colors.black.withValues(alpha: 0.55),
                                    ),
                                    child: Text('Dernier joué', style: G.caption.copyWith(color: G.label, fontSize: 11)),
                                  ),
                                ),
                              Positioned(
                                right: 8,
                                bottom: 8,
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: const ShapeDecoration(shape: CircleBorder(), color: G.accent),
                                  child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(g.name, style: G.body.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (sub.isNotEmpty)
                        Text(sub, style: G.caption.copyWith(fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// "Mise à jour disponible" card (Android, checked once a day).
class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner();

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        if (u.available == null) return const SizedBox.shrink();
        final p = u.progress;
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: GlassPanel(
            padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
            child: Row(
              children: [
                const Icon(Icons.system_update_rounded, color: G.accent, size: 28),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Nouvelle version disponible (build ${u.available})', style: G.body),
                      const SizedBox(height: 2),
                      if (p != null) ...[
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: p, minHeight: 4, borderRadius: BorderRadius.circular(2)),
                        const SizedBox(height: 4),
                        Text('Téléchargement ${(p * 100).round()} %', style: G.caption),
                      ] else
                        Text(u.message ?? 'Vous avez la build ${Updater.current}', style: G.caption),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                p != null
                    ? GlassButton(label: 'Annuler', onTap: u.cancel)
                    : GlassButton(label: 'Installer', prominent: true, onTap: u.install),
              ],
            ),
          ),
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

/// Data used this month (estimate), in place of the old tips banner.
class _DataBanner extends StatelessWidget {
  const _DataBanner();

  @override
  Widget build(BuildContext context) {
    final state = AppState.instance;
    final u = state.dataUsageThisMonth;
    final limitGb = state.settings.dataLimitGb;
    final total = u.mobile + u.other;
    final pct = limitGb > 0 ? (u.mobile / (limitGb * 1e9) * 100).round() : null;
    final warn = pct != null && pct >= 80;
    // Compact, on the same line as the Journal and Réglages buttons.
    return Align(
      alignment: Alignment.centerLeft,
      child: GlassPanel(
        radius: 26,
        shadow: false,
        padding: const EdgeInsets.fromLTRB(12, 7, 16, 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.data_usage_rounded, color: warn ? G.orange : G.green, size: 22),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${StatsOverlay.formatData(total)} ce mois-ci',
                    style: G.callout.copyWith(color: G.label, fontWeight: FontWeight.w600, fontSize: 14.5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    pct != null
                        ? '$pct % de $limitGb Go · ${StatsOverlay.formatData(u.mobile)} mobile'
                        : '${StatsOverlay.formatData(u.mobile)} mobile · ${StatsOverlay.formatData(u.other)} wifi',
                    style: G.caption.copyWith(color: warn ? G.orange : G.secondary, fontSize: 12, fontWeight: FontWeight.w400),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
