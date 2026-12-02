// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../ui/glass.dart';

class StatsOverlay extends StatelessWidget {
  const StatsOverlay({super.key, required this.stats, this.dataBytes = 0});

  final StreamStats stats;

  /// Data received since the start of the session (estimate).
  final double dataBytes;

  static String formatData(double bytes) {
    final mb = bytes / 1e6;
    if (mb < 1000) return '${mb.toStringAsFixed(0)} Mo';
    return '${(mb / 1000).toStringAsFixed(2).replaceAll('.', ',')} Go';
  }

  Widget _item(String label, String value, {Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: G.headline.copyWith(
            fontSize: 15,
            color: color ?? G.label,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(label, style: G.caption.copyWith(fontSize: 10.5, color: G.tertiary)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final rttColor = stats.rttMs < 30 ? G.green : (stats.rttMs < 70 ? G.orange : G.red);
    return GlassPanel(
      radius: 22,
      blur: 16,
      shadow: false,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _item('RÉSOLUTION', '${stats.height == 1088 ? 1080 : stats.height}p'),
          _item('IMAGES/S', stats.fps.toStringAsFixed(0)),
          _item('DÉBIT', '${stats.bitrateMbps.toStringAsFixed(1)} Mb/s'),
          _item('LATENCE', '${stats.rttMs.toStringAsFixed(0)} ms', color: rttColor),
          _item('AUDIO', '${stats.audioLatencyMs.toStringAsFixed(0)} ms'),
          _item('DONNÉES', formatData(dataBytes)),
          _item('PERDUES', '${stats.framesLost}', color: stats.framesLost > 0 ? G.orange : null),
        ],
      ),
    );
  }
}
