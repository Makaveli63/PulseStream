// SPDX-License-Identifier: AGPL-3.0-only
//
// "Réglages du flux": quick stream settings sheet (Annuler / Terminé), like
// Asobi. Edits a copy of the settings and saves it on "Terminé".

import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../models/settings.dart';
import '../services/app_state.dart';
import '../ui/glass.dart';

Future<void> showStreamSettingsSheet(BuildContext context, {String? consoleName}) {
  return showGlassSheet<void>(
    context: context,
    builder: (ctx) => _StreamSettingsSheet(consoleName: consoleName),
  );
}

class _StreamSettingsSheet extends StatefulWidget {
  const _StreamSettingsSheet({this.consoleName});
  final String? consoleName;

  @override
  State<_StreamSettingsSheet> createState() => _StreamSettingsSheetState();
}

class _StreamSettingsSheetState extends State<_StreamSettingsSheet> {
  final state = AppState.instance;
  late final AppSettings s = AppSettings.fromJson(state.settings.toJson());

  Future<void> _done() async {
    state.settings = s;
    await state.saveSettings();
    if (mounted) Navigator.of(context).pop();
  }

  Widget _row(String title, Widget trailing, {String? subtitle}) =>
      GlassRow(title: title, subtitle: subtitle, trailing: trailing);

  Widget _segment<T>(
    String title,
    T value,
    List<T> values,
    String Function(T) label,
    ValueChanged<T> onChanged, {
    String? subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: G.body),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle, style: G.caption.copyWith(fontWeight: FontWeight.w400)),
          ],
          const SizedBox(height: 10),
          GlassSegmented<T>(value: value, values: values, label: label, onChanged: onChanged),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final manualBitrate = s.bitrateKbps > 0;
    final upscale = s.superRes > 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // header: Annuler · Réglages du flux · Terminé
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 14),
            child: Row(
              children: [
                GlassButton(label: 'Annuler', height: 44, onTap: () => Navigator.of(context).pop()),
                Expanded(
                  child: Column(
                    children: [
                      Text('Réglages du flux', style: G.headline, textAlign: TextAlign.center),
                      if (widget.consoleName != null) Text(widget.consoleName!, style: G.caption),
                    ],
                  ),
                ),
                GlassButton(label: 'Terminé', height: 44, prominent: true, onTap: _done),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Text('VIDÉO', style: G.sectionHeader),
          ),
          _segment<Resolution>(
            'Résolution',
            s.resolution,
            Resolution.values,
            (r) => r.label,
            (r) => setState(() {
              s.resolution = r;
              if (s.bitrateKbps == 0) return;
              s.bitrateKbps = s.bitrateKbps.clamp(1000, r == Resolution.p1080 ? 100000 : 30000);
            }),
          ),
          _segment<int>(
            'Fréquence d\'images',
            s.fps,
            const [30, 60],
            (v) => '$v FPS',
            (v) => setState(() => s.fps = v),
          ),
          _row(
            'HDR',
            GlassSwitch(value: s.hdr, onChanged: (v) => setState(() => s.hdr = v)),
            subtitle: 'PS5 uniquement · expérimental',
          ),
          _segment<bool>(
            'Débit',
            manualBitrate,
            const [false, true],
            (v) => v ? 'Manuel' : 'Auto',
            (v) => setState(() => s.bitrateKbps = v ? s.resolution.defaultBitrate : 0),
            subtitle: '${(s.effectiveBitrate / 1000).toStringAsFixed(0)} Mbps${manualBitrate ? ' (Manuel)' : ''}',
          ),
          if (manualBitrate)
            GlassSlider(
              min: 1000,
              max: 100000,
              divisions: 99,
              value: s.bitrateKbps.toDouble().clamp(1000, 100000),
              onChanged: (v) => setState(() => s.bitrateKbps = v.round()),
            ),
          _segment<bool>(
            'Mise à l\'échelle',
            upscale,
            const [false, true],
            (v) => v ? 'Super résolution 2x' : 'Désactivée',
            (v) => setState(() => s.superRes = v ? 1 : 0),
          ),
          if (upscale)
            _segment<int>(
              'Netteté',
              s.superRes,
              const [1, 2, 3],
              (v) => AppSettings.superResLabels[v],
              (v) => setState(() => s.superRes = v),
            ),
          if (s.hdr == false)
            _segment<VideoCodec>(
              'Codec',
              s.codec == VideoCodec.h265Hdr ? VideoCodec.h265 : s.codec,
              const [VideoCodec.h264, VideoCodec.h265],
              (c) => c == VideoCodec.h264 ? 'H.264' : 'H.265 (HEVC)',
              (c) => setState(() => s.codec = c),
            ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
            child: Text('HORS DE CHEZ SOI', style: G.sectionHeader),
          ),
          _row(
            'Profil données mobiles',
            GlassSwitch(value: s.mobileProfile, onChanged: (v) => setState(() => s.mobileProfile = v)),
            subtitle: 'En 4G/5G : 720p max et ${(s.mobileBitrateKbps / 1000).toStringAsFixed(0)} Mbps',
          ),
          if (s.mobileProfile)
            GlassSlider(
              min: 2000,
              max: 20000,
              divisions: 18,
              value: s.mobileBitrateKbps.toDouble(),
              onChanged: (v) => setState(() => s.mobileBitrateKbps = v.round()),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
