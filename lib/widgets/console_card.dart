// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../models/console.dart';
import '../services/app_state.dart';
import '../ui/glass.dart';

class ConsoleCard extends StatelessWidget {
  const ConsoleCard({
    super.key,
    required this.console,
    required this.discovered,
    required this.onPlay,
    required this.onWake,
    required this.onEdit,
  });

  final RegisteredConsole console;
  final DiscoveredHost? discovered;
  final VoidCallback onPlay;
  final VoidCallback onWake;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final d = discovered;
    final (label, color) = switch (d?.state) {
      'ready' => ('Allumée', G.green),
      'standby' => ('En veille', G.orange),
      _ when console.duidHex != null && AppState.instance.psnSignedIn => ('Via Internet', G.accent),
      _ => (console.manualHost ? 'À distance' : 'Hors ligne', G.grey),
    };
    final app = d?.runningAppName;
    final glow = console.ps5 ? G.accent : const Color(0xFF5E5CE6);

    return GlassPanel(
      radius: 34,
      tint: glow,
      tintStrength: 0.12,
      padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
      child: Stack(
        children: [
          // big translucent model glyph
          Positioned(
            right: -6,
            top: 26,
            child: Text(
              console.ps5 ? 'PS5' : 'PS4',
              style: G.largeTitle.copyWith(
                fontSize: 76,
                fontWeight: FontWeight.w800,
                color: Colors.white.withValues(alpha: 0.06),
                letterSpacing: -3,
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StatusPill(label: label, color: color),
                  const Spacer(),
                  GlassIconButton(icon: Icons.more_horiz_rounded, size: 36, tooltip: 'Modifier', onTap: onEdit),
                ],
              ),
              const Spacer(),
              Text(
                console.nickname,
                style: G.title.copyWith(fontSize: 24),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(
                    app != null && app.isNotEmpty ? Icons.play_circle_fill_rounded : Icons.lan_rounded,
                    size: 15,
                    color: G.secondary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      app != null && app.isNotEmpty ? app : (console.host.isEmpty ? '—' : console.host),
                      style: G.callout,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: GlassButton(
                      label: 'Jouer',
                      icon: Icons.play_arrow_rounded,
                      prominent: true,
                      expand: true,
                      onTap: onPlay,
                    ),
                  ),
                  if ((d == null && console.host.isNotEmpty) || (d?.isStandby ?? false)) ...[
                    const SizedBox(width: 10),
                    GlassIconButton(
                      icon: Icons.power_settings_new_rounded,
                      size: 52,
                      tooltip: 'Réveiller',
                      onTap: onWake,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
