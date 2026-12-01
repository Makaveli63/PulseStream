// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

class StatsOverlay extends StatelessWidget {
  const StatsOverlay({super.key, required this.stats});

  final StreamStats stats;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontFamily: 'monospace', fontSize: 12, color: Colors.white, height: 1.4);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
      child: Text(
        'Vidéo   ${stats.width}x${stats.height} @ ${stats.fps.toStringAsFixed(0)} i/s\n'
        'Débit   ${stats.bitrateMbps.toStringAsFixed(1)} Mb/s\n'
        'RTT     ${stats.rttMs.toStringAsFixed(0)} ms\n'
        'Audio   ${stats.audioLatencyMs.toStringAsFixed(0)} ms\n'
        'Perdues ${stats.framesLost}',
        style: style,
      ),
    );
  }
}
