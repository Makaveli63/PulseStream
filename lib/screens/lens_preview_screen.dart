// SPDX-License-Identifier: AGPL-3.0-only
//
// Preview of the map lens without a console: a demo game picture, the region
// editor and, on PC, the real dual-screen layout over every monitor.

import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../services/app_state.dart';
import '../ui/glass.dart';
import '../widgets/lens.dart';

class LensPreviewScreen extends StatefulWidget {
  const LensPreviewScreen({super.key});

  @override
  State<LensPreviewScreen> createState() => _LensPreviewScreenState();
}

class _LensPreviewScreenState extends State<LensPreviewScreen> {
  final state = AppState.instance;
  List<Rect> _screens = const [];
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _dual(true);
  }

  Future<void> _dual(bool on) async {
    if (state.isMobile) return;
    final screens = await PulseStreamCore.instance.setDualScreen(on && state.settings.lensMode == 2);
    if (mounted) setState(() => _screens = screens);
  }

  @override
  void dispose() {
    if (_screens.isNotEmpty) PulseStreamCore.instance.setDualScreen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = state.settings;
    return Scaffold(
      backgroundColor: Colors.black,
      body: LensStage(
        video: () => const DemoGameView(),
        settings: s,
        screens: _screens,
        editing: _editing,
        onChanged: state.saveSettings,
        overlay: SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: GlassPanel(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _editing
                          ? 'Placez le cadre sur la mini-carte'
                          : (s.lensMode == 2 && _screens.length < 2
                                ? 'Un seul écran détecté : carte affichée à côté'
                                : 'Aperçu de la carte'),
                      style: G.body,
                    ),
                    const SizedBox(width: 12),
                    GlassButton(
                      label: _editing ? 'Terminé' : 'Zone',
                      onTap: () => setState(() => _editing = !_editing),
                    ),
                    const SizedBox(width: 8),
                    GlassButton(label: 'Fermer', onTap: () => Navigator.pop(context)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
