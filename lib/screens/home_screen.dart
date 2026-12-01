// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../app.dart';
import '../models/console.dart';
import '../services/app_state.dart';
import '../widgets/console_card.dart';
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
  }

  @override
  void dispose() {
    state.stopDiscovery();
    super.dispose();
  }

  Future<void> _play(RegisteredConsole c) async {
    state.stopDiscovery();
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StreamScreen(console: c)));
    if (mounted) state.startDiscovery();
  }

  void _wake(RegisteredConsole c) {
    try {
      state.core.wakeup(c.host, c.registKey, ps5: c.ps5);
      _snack('Signal de réveil envoyé à ${c.nickname}');
    } catch (e) {
      _snack('Réveil impossible : $e');
    }
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));

  Future<void> _addConsole({DiscoveredHost? host}) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RegisterScreen(host: host)));
  }

  Future<void> _editConsole(RegisteredConsole c) async {
    final nameCtrl = TextEditingController(text: c.nickname);
    final hostCtrl = TextEditingController(text: c.host);
    var manual = c.manualHost;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Modifier la console'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nom')),
              const SizedBox(height: 12),
              TextField(controller: hostCtrl, decoration: const InputDecoration(labelText: 'Adresse IP / hôte')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: manual,
                onChanged: (v) => setD(() => manual = v),
                title: const Text('Adresse fixe (réseau distant)'),
                subtitle: const Text('Pour jouer hors de chez soi via VPN ou redirection de ports'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, 'delete'), child: const Text('Supprimer')),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    if (result == 'save') {
      c.nickname = nameCtrl.text.trim().isEmpty ? c.nickname : nameCtrl.text.trim();
      c.host = hostCtrl.text.trim();
      c.manualHost = manual;
      await state.addConsole(c); // saves + refreshes unicast probes
    } else if (result == 'delete' && mounted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Supprimer ${c.nickname} ?'),
          content: const Text('Il faudra appairer de nouveau la console pour jouer.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer')),
          ],
        ),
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
        final columns = width > 1200 ? 3 : (width > 720 ? 2 : 1);
        final unpaired = state.unpairedHosts;
        return Scaffold(
          appBar: AppBar(
            title: const Row(children: [
              Icon(Icons.sports_esports_rounded, color: PBColors.primary),
              SizedBox(width: 10),
              Text('PlayBridge', style: TextStyle(fontWeight: FontWeight.w700)),
            ]),
            actions: [
              IconButton(
                tooltip: 'Journal',
                icon: const Icon(Icons.receipt_long_rounded),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LogsScreen())),
              ),
              IconButton(
                tooltip: 'Réglages',
                icon: const Icon(Icons.settings_rounded),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
              ),
              const SizedBox(width: 8),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _addConsole(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Ajouter une console'),
          ),
          body: state.initError != null
              ? _InitError(error: state.initError!)
              : CustomScrollView(
                  slivers: [
                    if (state.consoles.isEmpty)
                      const SliverToBoxAdapter(child: _EmptyState())
                    else ...[
                      const _SectionTitle('Mes consoles'),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverGrid(
                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                            mainAxisSpacing: 16,
                            crossAxisSpacing: 16,
                            mainAxisExtent: 230,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, i) {
                              final c = state.consoles[i];
                              return ConsoleCard(
                                console: c,
                                discovered: state.discoveredFor(c),
                                onPlay: () => _play(c),
                                onWake: () => _wake(c),
                                onEdit: () => _editConsole(c),
                              );
                            },
                            childCount: state.consoles.length,
                          ),
                        ),
                      ),
                    ],
                    if (unpaired.isNotEmpty) ...[
                      const _SectionTitle('Consoles détectées sur le réseau'),
                      SliverList.builder(
                        itemCount: unpaired.length,
                        itemBuilder: (context, i) {
                          final h = unpaired[i];
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                            child: Card(
                              child: ListTile(
                                leading: Icon(h.ps5 ? Icons.videogame_asset_rounded : Icons.gamepad_rounded),
                                title: Text(h.name),
                                subtitle: Text('${h.ps5 ? 'PS5' : 'PS4'} • ${h.address} • '
                                    '${h.isReady ? 'allumée' : 'en veille'}'),
                                trailing: FilledButton.tonal(
                                  onPressed: () => _addConsole(host: h),
                                  child: const Text('Appairer'),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                    const SliverToBoxAdapter(child: SizedBox(height: 100)),
                  ],
                ),
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Text(text,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Colors.white70,
                    fontWeight: FontWeight.w600,
                  )),
        ),
      );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
        child: Column(children: [
          Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(color: PBColors.surface, borderRadius: BorderRadius.circular(40)),
            child: const Icon(Icons.connected_tv_rounded, size: 64, color: PBColors.primary),
          ),
          const SizedBox(height: 24),
          Text('Aucune console appairée', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          const Text(
            'Allumez votre PS4 ou PS5, activez la Lecture à distance dans ses paramètres, '
            'puis appuyez sur « Ajouter une console ».',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white60),
          ),
        ]),
      );
}

class _InitError extends StatelessWidget {
  const _InitError({required this.error});
  final String error;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Le moteur natif n\'a pas pu démarrer :\n$error', textAlign: TextAlign.center),
        ),
      );
}
