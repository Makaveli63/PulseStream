// SPDX-License-Identifier: AGPL-3.0-only
//
// Button remapping (any button to any other, or disabled) and stick options.
// Applied in the native core to every controller: physical, touch, keyboard.

import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../models/settings.dart';
import '../services/app_state.dart';
import '../ui/glass.dart';

class RemapScreen extends StatefulWidget {
  const RemapScreen({super.key});

  @override
  State<RemapScreen> createState() => _RemapScreenState();
}

class _RemapScreenState extends State<RemapScreen> {
  AppSettings get s => AppState.instance.settings;

  List<int> get _map => s.remap ?? List<int>.generate(AppSettings.remapNames.length, (i) => i);

  String _target(int t) => t < 0 ? 'Désactivé' : AppSettings.remapNames[t];

  void _save() {
    final m = s.remap;
    // back to null when everything is at its default
    if (m != null && List<int>.generate(m.length, (i) => i).asMap().entries.every((e) => m[e.key] == e.value)) {
      s.remap = null;
    }
    setState(() {});
    AppState.instance.saveSettings();
  }

  Future<void> _pick(int source) async {
    final names = AppSettings.remapNames;
    final current = _map[source];
    final picked = await showGlassSheet<int>(
      context: context,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 12),
                child: Text('${names[source]} envoie…', style: G.title),
              ),
              for (var t = -1; t < names.length; t++)
                GlassRow(
                  title: _target(t),
                  trailing: t == current ? const Icon(Icons.check_rounded, color: G.accent) : null,
                  onTap: () => Navigator.pop(ctx, t),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    final m = List<int>.of(_map);
    m[source] = picked;
    s.remap = m;
    _save();
  }

  Widget _flag(String title, int bit, {String? subtitle, IconData? icon}) => GlassRow(
    icon: icon,
    iconColor: G.accent,
    title: title,
    subtitle: subtitle,
    trailing: GlassSwitch(
      value: s.stickFlags & bit != 0,
      onChanged: (v) {
        s.stickFlags = v ? (s.stickFlags | bit) : (s.stickFlags & ~bit);
        _save();
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final map = _map;
    final names = AppSettings.remapNames;
    return GlassPage(
      title: 'Remappage',
      actions: [
        if (s.remap != null || s.stickFlags != 0)
          GlassButton(
            label: 'Par défaut',
            onTap: () {
              s.remap = null;
              s.stickFlags = 0;
              _save();
            },
          ),
      ],
      children: [
        GlassSection(
          header: 'Joysticks',
          children: [
            _flag('Inverser les joysticks', PBStick.swap, icon: Icons.swap_horiz_rounded, subtitle: 'Gauche ↔ droit'),
            _flag(
              'Inverser l’axe vertical droit',
              PBStick.invertRightY,
              icon: Icons.swap_vert_rounded,
              subtitle: 'Caméra / visée',
            ),
            _flag('Inverser l’axe horizontal droit', PBStick.invertRightX, icon: Icons.swap_horiz_rounded),
            _flag('Inverser l’axe vertical gauche', PBStick.invertLeftY, icon: Icons.swap_vert_rounded),
          ],
        ),
        GlassSection(
          header: 'Boutons',
          footer: 'S’applique à toutes les manettes : physique, tactile et clavier.',
          children: [
            for (var i = 0; i < names.length; i++)
              GlassRow(
                title: names[i],
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_target(map[i]), style: G.body.copyWith(color: map[i] == i ? G.secondary : G.accent)),
                    const Icon(Icons.chevron_right_rounded, color: G.tertiary),
                  ],
                ),
                onTap: () => _pick(i),
              ),
          ],
        ),
      ],
    );
  }
}
