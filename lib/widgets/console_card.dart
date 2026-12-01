// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../app.dart';
import '../models/console.dart';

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
      'ready' => ('Allumée', PBColors.ready),
      'standby' => ('En veille', PBColors.standby),
      _ => (console.manualHost ? 'Distante' : 'Hors ligne', PBColors.offline),
    };
    final app = d?.runningAppName;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              console.ps5 ? const Color(0xFF1B2A4A) : const Color(0xFF1A2440),
              PBColors.surface,
            ],
          ),
        ),
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(console.ps5 ? 'PS5' : 'PS4',
                    style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.2)),
              ),
              const Spacer(),
              Icon(Icons.circle, size: 10, color: color),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: onEdit,
                tooltip: 'Modifier',
              ),
            ]),
            const Spacer(),
            Text(
              console.nickname,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              app != null && app.isNotEmpty ? 'En cours : $app' : console.host,
              style: const TextStyle(color: Colors.white54),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onPlay,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Jouer'),
                ),
              ),
              if (d == null || d.isStandby) ...[
                const SizedBox(width: 10),
                IconButton.filledTonal(
                  onPressed: onWake,
                  tooltip: 'Réveiller',
                  icon: const Icon(Icons.power_settings_new_rounded),
                ),
              ],
            ]),
          ],
        ),
      ),
    );
  }
}
