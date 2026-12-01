// SPDX-License-Identifier: AGPL-3.0-only
import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../app.dart';
import '../models/settings.dart';
import '../services/app_state.dart';
import '../util/bytes.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final state = AppState.instance;
  late final TextEditingController _account;

  AppSettings get s => state.settings;

  @override
  void initState() {
    super.initState();
    _account = TextEditingController(text: s.psnAccountId);
  }

  @override
  void dispose() {
    _account.dispose();
    super.dispose();
  }

  void _update(void Function() fn) {
    setState(fn);
    state.saveSettings();
  }

  @override
  Widget build(BuildContext context) {
    final bitrate = s.effectiveBitrate;
    return Scaffold(
      appBar: AppBar(title: const Text('Réglages')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              const _Header('Vidéo'),
              _Segmented<Resolution>(
                title: 'Résolution',
                subtitle: '1080p nécessite une PS5 ou une PS4 Pro',
                value: s.resolution,
                values: Resolution.values,
                label: (r) => r.label,
                onChanged: (r) => _update(() {
                  s.resolution = r;
                  s.bitrateKbps = 0;
                }),
              ),
              _Segmented<int>(
                title: 'Images par seconde',
                value: s.fps,
                values: const [30, 60],
                label: (v) => '$v fps',
                onChanged: (v) => _update(() => s.fps = v),
              ),
              ListTile(
                title: const Text('Débit vidéo'),
                subtitle: Text('${(bitrate / 1000).toStringAsFixed(1)} Mb/s'
                    '${s.bitrateKbps == 0 ? ' (par défaut)' : ''}'),
                trailing: s.bitrateKbps == 0
                    ? null
                    : TextButton(onPressed: () => _update(() => s.bitrateKbps = 0), child: const Text('Défaut')),
              ),
              Slider(
                min: 1000,
                max: 50000,
                divisions: 49,
                value: bitrate.toDouble().clamp(1000, 50000),
                label: '${(bitrate / 1000).toStringAsFixed(0)} Mb/s',
                onChanged: (v) => _update(() => s.bitrateKbps = v.round()),
              ),
              _Segmented<VideoCodec>(
                title: 'Codec',
                subtitle: 'H.265 (HEVC) : meilleure qualité à débit égal, PS5 uniquement',
                value: s.codec == VideoCodec.h265Hdr ? VideoCodec.h265 : s.codec,
                values: const [VideoCodec.h264, VideoCodec.h265],
                label: (c) => c == VideoCodec.h264 ? 'H.264' : 'H.265',
                onChanged: (c) => _update(() => s.codec = c),
              ),
              SwitchListTile(
                title: const Text('Décodage matériel'),
                subtitle: const Text('D3D11VA / VAAPI sur PC (toujours actif sur Android)'),
                value: s.hardwareDecode,
                onChanged: (v) => _update(() => s.hardwareDecode = v),
              ),
              SwitchListTile(
                title: const Text('Étirer l\'image'),
                subtitle: const Text('Remplit l\'écran au lieu de conserver le format 16:9'),
                value: s.stretch,
                onChanged: (v) => _update(() => s.stretch = v),
              ),
              SwitchListTile(
                title: const Text('Afficher les statistiques'),
                subtitle: const Text('Débit, images/s, latence réseau'),
                value: s.showStats,
                onChanged: (v) => _update(() => s.showStats = v),
              ),
              const _Header('Audio'),
              SwitchListTile(
                title: const Text('Son'),
                value: s.audioEnabled,
                onChanged: (v) => _update(() => s.audioEnabled = v),
              ),
              ListTile(title: const Text('Volume'), trailing: Text('${(s.volume * 100).round()} %')),
              Slider(value: s.volume, onChanged: (v) => _update(() => s.volume = v)),
              ListTile(
                title: const Text('Tampon audio'),
                subtitle: const Text('Plus bas = moins de latence, plus haut = moins de coupures'),
                trailing: Text('${s.audioBufferMs} ms'),
              ),
              Slider(
                min: 20,
                max: 200,
                divisions: 18,
                value: s.audioBufferMs.toDouble(),
                onChanged: (v) => _update(() => s.audioBufferMs = v.round()),
              ),
              const _Header('Commandes'),
              _Segmented<bool?>(
                title: 'Commandes tactiles',
                value: s.touchControls,
                values: const [null, true, false],
                label: (v) => v == null ? 'Auto' : (v ? 'Oui' : 'Non'),
                onChanged: (v) => _update(() => s.touchControls = v),
              ),
              ListTile(
                title: const Text('Opacité des commandes tactiles'),
                trailing: Text('${(s.touchOpacity * 100).round()} %'),
              ),
              Slider(min: 0.15, max: 1, value: s.touchOpacity, onChanged: (v) => _update(() => s.touchOpacity = v)),
              SwitchListTile(
                title: const Text('Vibrations de la manette'),
                value: s.rumble,
                onChanged: (v) => _update(() => s.rumble = v),
              ),
              SwitchListTile(
                title: const Text('Inverser ✕ et ○'),
                subtitle: const Text('Pour les manettes type Nintendo (A/B inversés)'),
                value: s.swapConfirm,
                onChanged: (v) => _update(() => s.swapConfirm = v),
              ),
              SwitchListTile(
                title: const Text('Fonctions DualSense'),
                subtitle: const Text('Annonce une DualSense à la PS5 (gâchettes, haptique)'),
                value: s.dualSense,
                onChanged: (v) => _update(() => s.dualSense = v),
              ),
              if (!state.isMobile)
                const ListTile(
                  leading: Icon(Icons.keyboard_rounded),
                  title: Text('Clavier'),
                  subtitle: Text(
                    'Stick gauche ZQSD/WASD • Croix directionnelle : flèches • ✕ Entrée/Espace • ○ Retour arrière • '
                    '□ R • △ F • L1 A/Q • R1 E • L2 1 • R2 3 • Stick droit IJKL • L3 Maj • R3 V • '
                    'OPTIONS Tab • SHARE P • PS Origine • Pavé tactile T • Menu Échap • Plein écran F11 • Stats F3',
                  ),
                ),
              const _Header('Connexion'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: TextField(
                  controller: _account,
                  decoration: InputDecoration(
                    labelText: 'ID de compte PSN par défaut',
                    helperText: _account.text.isEmpty
                        ? 'Utilisé pour appairer PS5 et PS4 ≥ 7.0'
                        : (parsePsnAccountId(_account.text) == null ? 'Format invalide' : 'Valide'),
                  ),
                  onChanged: (v) => _update(() => s.psnAccountId = v.trim()),
                ),
              ),
              SwitchListTile(
                title: const Text('Réveiller automatiquement'),
                subtitle: const Text('Sort la console du mode veille avant de lancer le stream'),
                value: s.autoWake,
                onChanged: (v) => _update(() => s.autoWake = v),
              ),
              const _Header('Avancé'),
              SwitchListTile(
                title: const Text('Journal détaillé'),
                value: s.verboseLogs,
                onChanged: (v) => _update(() => s.verboseLogs = v),
              ),
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('À propos'),
                subtitle: Text('PlayBridge • moteur ${state.core.version} • protocole : chiaki-ng (AGPL-3.0)'),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'PlayBridge',
                  applicationLegalese: 'Logiciel libre sous licence AGPL-3.0.\n'
                      'Protocole Remote Play implémenté par libchiaki (projet chiaki-ng).\n'
                      'Non affilié à Sony Interactive Entertainment.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
        child: Text(text.toUpperCase(),
            style: const TextStyle(color: PBColors.primary, fontWeight: FontWeight.w700, letterSpacing: 1.4)),
      );
}

class _Segmented<T> extends StatelessWidget {
  const _Segmented({
    required this.title,
    required this.value,
    required this.values,
    required this.label,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final T value;
  final List<T> values;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (subtitle != null) Text(subtitle!, style: const TextStyle(color: Colors.white54, fontSize: 13)),
          const SizedBox(height: 8),
          SegmentedButton<T>(
            showSelectedIcon: false,
            segments: [for (final v in values) ButtonSegment(value: v, label: Text(label(v)))],
            selected: {value},
            onSelectionChanged: (sel) => onChanged(sel.first),
          ),
        ]),
      );
}
