// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';

import '../models/settings.dart';
import '../services/app_state.dart';
import '../services/updater.dart';
import '../ui/glass.dart';
import '../widgets/stats_overlay.dart';
import '../util/bytes.dart';
import '../widgets/psn_account_card.dart';
import '../widgets/lens.dart';
import 'consoles_screen.dart';
import 'lens_preview_screen.dart';
import 'remap_screen.dart';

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

  Widget _value(String text) => Text(text, style: G.body.copyWith(color: G.secondary));

  Widget _segmentRow<T>(
    String title,
    T value,
    List<T> values,
    String Function(T) label,
    ValueChanged<T> onChanged, {
    String? subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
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
    final bitrate = s.effectiveBitrate;
    final accountOk = parsePsnAccountId(_account.text) != null;
    return GlassPage(
      title: 'Réglages',
      children: [
        GlassSection(
          children: [
            GlassRow(
              icon: Icons.add_to_queue_rounded,
              iconColor: G.accent,
              title: 'Consoles',
              subtitle: 'Ajouter une PS5 ou une PS4, consoles du compte PlayStation',
              trailing: const Icon(Icons.chevron_right_rounded, color: G.tertiary),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConsolesScreen())),
            ),
          ],
        ),
        GlassSection(
          header: 'Vidéo',
          footer:
              'La console diffuse au maximum en 1080p (limite de Sony) : la super résolution l\'adapte ensuite à votre écran. '
              '1080p nécessite une PS5 ou une PS4 Pro. H.265 offre une meilleure image à débit égal (PS5).',
          children: [
            _segmentRow<Resolution>('Résolution', s.resolution, Resolution.values, (r) => r.label, (r) {
              _update(() {
                s.resolution = r;
                s.bitrateKbps = 0;
              });
            }),
            _segmentRow<int>(
              'Fréquence d\'images',
              s.fps,
              const [30, 60],
              (v) => '$v i/s',
              (v) => _update(() => s.fps = v),
            ),
            GlassRow(
              icon: Icons.speed_rounded,
              iconColor: const Color(0xFF5E5CE6),
              title: 'Débit vidéo',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _value('${(bitrate / 1000).toStringAsFixed(1)} Mb/s'),
                  if (s.bitrateKbps != 0) ...[
                    const SizedBox(width: 6),
                    Pressable(
                      onTap: () => _update(() => s.bitrateKbps = 0),
                      child: const Icon(Icons.restart_alt_rounded, size: 20, color: G.accent),
                    ),
                  ],
                ],
              ),
            ),
            GlassSlider(
              min: 1000,
              max: 100000,
              divisions: 99,
              value: bitrate.toDouble().clamp(1000, 100000),
              onChanged: (v) => _update(() => s.bitrateKbps = v.round()),
            ),
            _segmentRow<VideoCodec>(
              'Codec',
              s.codec == VideoCodec.h265Hdr ? VideoCodec.h265 : s.codec,
              const [VideoCodec.h264, VideoCodec.h265],
              (c) => c == VideoCodec.h264 ? 'H.264' : 'H.265 (HEVC)',
              (c) => _update(() => s.codec = c),
            ),
            _segmentRow<bool>(
              'Mise à l\'échelle',
              s.superRes > 0,
              const [false, true],
              (v) => v ? (Platform.isWindows ? 'FSR' : 'Super résolution') : 'Désactivée',
              (v) => _update(() => s.superRes = v ? 2 : 0),
              subtitle: Platform.isWindows
                  ? 'FSR comme PXPlay : la carte graphique agrandit l\'image à la taille de la fenêtre (1440p, 4K) puis l\'affine (RCAS).'
                  : 'Agrandit et affine l\'image en temps réel à la résolution de votre écran (1440p, 4K).',
            ),
            if (s.superRes > 0)
              _segmentRow<int>(
                'Netteté',
                s.superRes,
                const [1, 2, 3],
                (v) => AppSettings.superResLabels[v],
                (v) => _update(() => s.superRes = v),
              ),
            _segmentRow<bool>(
              'Affichage des images',
              s.lowLatency,
              const [false, true],
              (v) => v ? 'Latence minimale' : 'Fluide',
              (v) => _update(() => s.lowLatency = v),
              subtitle: s.lowLatency
                  ? 'Chaque image est montrée dès qu\'elle arrive : réaction la plus rapide, saccades possibles en Wi-Fi'
                  : 'Images espacées régulièrement même quand le réseau hoquette (jusqu\'à 1 image de retard)',
            ),
            GlassRow(
              icon: Icons.gradient_rounded,
              iconColor: const Color(0xFF64D2FF),
              title: 'Anti-banding',
              subtitle: 'Dégradés lisses (ciel, ombres, fondus) : supprime les marches de la compression et ajoute '
                  'un tramage invisible.',
              trailing: GlassSwitch(value: s.deband, onChanged: (v) => _update(() => s.deband = v)),
            ),
            if (Platform.isWindows || Platform.isIOS)
              GlassRow(
                icon: Icons.animation_rounded,
                iconColor: const Color(0xFF5E5CE6),
                title: 'Génération d\'images',
                subtitle: Platform.isWindows
                    ? 'Flux optique : la carte graphique crée une image entre chaque image reçue, '
                        '60 → 120 i/s sur un écran 120 Hz ou plus. Ajoute ~8 ms. Rendu GPU requis.'
                    : 'Flux optique : une image créée entre chaque image reçue, 60 → 120 i/s sur les écrans '
                        'ProMotion 120 Hz (iPhone Pro, iPad Pro). Ajoute ~8 ms.',
                trailing: GlassSwitch(value: s.frameGen, onChanged: (v) => _update(() => s.frameGen = v)),
              ),
            GlassRow(
              icon: Icons.hdr_on_rounded,
              iconColor: const Color(0xFFFF9F0A),
              title: 'HDR',
              subtitle: 'PS5 · H.265 10 bits · expérimental',
              trailing: GlassSwitch(value: s.hdr, onChanged: (v) => _update(() => s.hdr = v)),
            ),
            GlassRow(
              icon: Icons.signal_cellular_alt_rounded,
              iconColor: G.green,
              title: 'Profil données mobiles',
              subtitle: 'En 4G/5G : ${s.mobileResolution.label} max et ${(s.mobileBitrateKbps / 1000).toStringAsFixed(0)} Mbps '
                  '(≈ ${(s.mobileBitrateKbps * 0.45 / 1000).toStringAsFixed(1).replaceAll('.', ',')} Go/h)',
              trailing: GlassSwitch(value: s.mobileProfile, onChanged: (v) => _update(() => s.mobileProfile = v)),
            ),
            if (s.mobileProfile)
              _segmentRow<Resolution>('Résolution en 4G/5G', s.mobileResolution,
                  const [Resolution.p540, Resolution.p720, Resolution.p1080], (r) => r.label,
                  (r) => _update(() => s.mobileResolution = r)),
            if (s.mobileProfile)
              GlassSlider(
                min: 2000,
                max: 20000,
                divisions: 18,
                value: s.mobileBitrateKbps.toDouble(),
                onChanged: (v) => _update(() => s.mobileBitrateKbps = v.round()),
              ),
            _segmentRow<Resolution>('Jeu via Internet', s.internetResolution,
                const [Resolution.p540, Resolution.p720, Resolution.p1080], (r) => r.label,
                (r) => _update(() => s.internetResolution = r),
                subtitle: '${s.internetResolution.label} max et ${(s.internetBitrateKbps / 1000).toStringAsFixed(0)} Mbps · baissez si l\'image saccade'),
            GlassSlider(
              min: 2000,
              max: 20000,
              divisions: 18,
              value: s.internetBitrateKbps.toDouble(),
              onChanged: (v) => _update(() => s.internetBitrateKbps = v.round()),
            ),
            _segmentRow<int>('Limite données mobiles / mois', s.dataLimitGb, const [0, 10, 20, 50, 100],
                (g) => g == 0 ? 'Aucune' : '$g Go', (g) => _update(() => s.dataLimitGb = g),
                subtitle: s.dataLimitGb == 0
                    ? 'Alerte et qualité réduite à l\'approche de la limite'
                    : 'Alerte à 80 % puis qualité réduite (540p · 3 Mbps) jusqu\'à la fin du mois'),
            Builder(builder: (context) {
              final u = AppState.instance.dataUsageThisMonth;
              return GlassRow(
                icon: Icons.data_usage_rounded,
                iconColor: G.green,
                title: 'Données utilisées ce mois-ci',
                subtitle: '${StatsOverlay.formatData(u.mobile + u.other)} au total · '
                    '${StatsOverlay.formatData(u.mobile)} en données mobiles'
                    '${s.dataLimitGb > 0 ? ' (${(u.mobile / (s.dataLimitGb * 1e9) * 100).round()} % de la limite)' : ''}'
                    ' · estimation',
                trailing: GlassIconButton(
                  icon: Icons.restart_alt_rounded,
                  size: 40,
                  tooltip: 'Remettre à zéro',
                  onTap: () => setState(AppState.instance.resetDataUsage),
                ),
              );
            }),
            GlassRow(
              icon: Icons.memory_rounded,
              iconColor: G.green,
              title: 'Décodage matériel',
              subtitle: 'D3D11VA / VAAPI sur PC · toujours actif sur Android',
              trailing: GlassSwitch(value: s.hardwareDecode, onChanged: (v) => _update(() => s.hardwareDecode = v)),
            ),
            if (Platform.isWindows)
              GlassRow(
                icon: Icons.developer_board_rounded,
                iconColor: G.accent,
                title: 'Rendu par la carte graphique',
                subtitle: s.gpuRender
                    ? 'D3D11 : l\'image ne passe pas par le processeur · désactivez si l\'écran reste noir'
                    : 'Mode compatibilité : copie par le processeur, plus lent',
                trailing: GlassSwitch(value: s.gpuRender, onChanged: (v) => _update(() => s.gpuRender = v)),
              ),
            GlassRow(
              icon: Icons.aspect_ratio_rounded,
              iconColor: G.orange,
              title: 'Remplir l\'écran',
              subtitle: 'Étire l\'image au lieu de garder le 16:9',
              trailing: GlassSwitch(value: s.stretch, onChanged: (v) => _update(() => s.stretch = v)),
            ),
            GlassRow(
              icon: Icons.auto_graph_rounded,
              iconColor: G.green,
              title: 'Qualité automatique',
              subtitle: 'Baisse la résolution si la connexion reste faible',
              trailing: GlassSwitch(value: s.autoQuality, onChanged: (v) => _update(() => s.autoQuality = v)),
            ),
            GlassRow(
              icon: Icons.insights_rounded,
              iconColor: const Color(0xFF64D2FF),
              title: 'Statistiques en jeu',
              trailing: GlassSwitch(value: s.showStats, onChanged: (v) => _update(() => s.showStats = v)),
            ),
          ],
        ),
        GlassSection(
          header: 'Son',
          footer: 'Un tampon plus court réduit la latence ; augmentez-le si le son grésille.',
          children: [
            GlassRow(
              icon: Icons.volume_up_rounded,
              iconColor: G.red,
              title: 'Son',
              trailing: GlassSwitch(value: s.audioEnabled, onChanged: (v) => _update(() => s.audioEnabled = v)),
            ),
            GlassRow(title: 'Volume', trailing: _value('${(s.volume * 100).round()} %')),
            GlassSlider(value: s.volume, onChanged: (v) => _update(() => s.volume = v)),
            if (Platform.isIOS)
              GlassRow(
                title: 'Spatial Audio',
                subtitle: 'Son en 3D avec suivi de la tête (AirPods, Beats). '
                    'Pour un son stéréo, activez aussi « Spatialiser la stéréo » dans le Centre de contrôle. '
                    'Coupé pendant le micro.',
                trailing: GlassSwitch(value: s.spatialAudio, onChanged: (v) => _update(() => s.spatialAudio = v)),
              ),
            GlassRow(
              icon: Icons.bedtime_rounded,
              iconColor: const Color(0xFF5E5CE6),
              title: 'Mode repos en quittant',
              subtitle: '« Quitter la partie » met aussi la console en mode repos',
              trailing: GlassSwitch(value: s.sleepOnExit, onChanged: (v) => _update(() => s.sleepOnExit = v)),
            ),
            if (Platform.isAndroid)
              _segmentRow<int>(
                'Partie en arrière-plan',
                s.backgroundMinutes,
                AppSettings.backgroundChoices,
                (m) => m == 0 ? 'Non' : '$m min',
                (v) => _update(() => s.backgroundMinutes = v),
                subtitle: 'La session reste ouverte quand vous quittez l\'appli, '
                    'avec le temps restant dans la notification',
              ),
            GlassRow(
              title: 'Tampon audio maximum',
              subtitle: 'Le son démarre plus bas et ne monte jusqu\'ici qu\'en cas de coupure',
              trailing: _value('${s.audioBufferMs} ms'),
            ),
            GlassSlider(
              min: 20,
              max: 200,
              divisions: 18,
              value: s.audioBufferMs.toDouble(),
              onChanged: (v) => _update(() => s.audioBufferMs = v.round()),
            ),
          ],
        ),
        ListenableBuilder(
          listenable: state,
          builder: (context, _) => GlassSection(
            header: 'Manettes',
            footer:
                'DualSense, DualShock 4, Xbox, Switch Pro, Backbone, Kishi… en USB ou Bluetooth. '
                'La manette tactile se masque automatiquement quand une manette est connectée.',
            children: [
              if (state.gamepads.isEmpty)
                const GlassRow(
                  icon: Icons.gamepad_outlined,
                  iconColor: G.grey,
                  title: 'Aucune manette détectée',
                  subtitle: 'Branchez-la en USB ou appairez-la en Bluetooth',
                )
              else
                for (final name in state.gamepads.values)
                  GlassRow(
                    icon: Icons.sports_esports_rounded,
                    iconColor: G.green,
                    title: name,
                    trailing: const StatusPill(label: 'Connectée', color: G.green),
                  ),
            ],
          ),
        ),
        GlassSection(
          header: 'Commandes',
          footer: state.isMobile
              ? null
              : 'Clavier : ZQSD stick gauche · flèches croix directionnelle · Entrée Croix · Retour arrière Rond · R Carré · F Triangle · '
                    'A L1 · E R1 · 1 L2 · 3 R2 · IJKL stick droit · Tab OPTIONS · Origine PS · Échap menu · F11 plein écran.',
          children: [
            if (state.isMobile)
              _segmentRow<int>(
                'Orientation en jeu',
                s.orientation,
                const [0, 1, 2],
                (v) => AppSettings.orientationLabels[v],
                (v) => _update(() => s.orientation = v),
                subtitle: 'Vertical : l\'image en haut, pratique avec une manette sous l\'écran. '
                    'Auto : suit le téléphone (debout = vertical, tourné = paysage).',
              ),
            _segmentRow<bool?>(
              'Manette tactile',
              s.touchControls,
              const [null, true, false],
              (v) => v == null ? 'Auto' : (v ? 'Toujours' : 'Jamais'),
              (v) => _update(() => s.touchControls = v),
            ),
            _segmentRow<int>(
              'Disposition',
              s.touchPreset,
              const [0, 1],
              (v) => AppSettings.touchPresetLabels[v],
              (v) => _update(() => s.touchPreset = v),
            ),
            _segmentRow<int>(
              'Style',
              s.touchStyle,
              const [0, 1, 2],
              (v) => AppSettings.touchStyleLabels[v],
              (v) => _update(() => s.touchStyle = v),
            ),
            GlassRow(title: 'Opacité de la manette tactile', trailing: _value('${(s.touchOpacity * 100).round()} %')),
            GlassSlider(min: 0.15, max: 1, value: s.touchOpacity, onChanged: (v) => _update(() => s.touchOpacity = v)),
            GlassRow(title: 'Taille des boutons', trailing: _value('${(s.touchScale * 100).round()} %')),
            GlassSlider(
              min: 0.7,
              max: 1.4,
              divisions: 14,
              value: s.touchScale,
              onChanged: (v) => _update(() => s.touchScale = v),
            ),
            GlassRow(
              icon: Icons.touch_app_rounded,
              iconColor: G.orange,
              title: 'Toucher pour masquer',
              subtitle: 'Un toucher dans le vide masque ou affiche la manette',
              trailing: GlassSwitch(value: s.touchTapToggle, onChanged: (v) => _update(() => s.touchTapToggle = v)),
            ),
            GlassRow(
              icon: Icons.control_camera_rounded,
              iconColor: G.green,
              title: 'Joystick gauche flottant',
              subtitle: 'Le joystick apparaît sous le pouce, où qu\'il se pose',
              trailing: GlassSwitch(
                value: s.touchFloatingStick,
                onChanged: (v) => _update(() => s.touchFloatingStick = v),
              ),
            ),
            _segmentRow<int>('Réponse des joysticks', s.touchResponse, const [0, 1, 2],
                (v) => AppSettings.touchResponseLabels[v], (v) => _update(() => s.touchResponse = v)),
            GlassRow(title: 'Zone morte des joysticks', trailing: _value('${(s.touchDeadzone * 100).round()} %')),
            GlassSlider(min: 0, max: 0.3, value: s.touchDeadzone, onChanged: (v) => _update(() => s.touchDeadzone = v)),
            GlassRow(
              icon: Icons.vibration_rounded,
              iconColor: const Color(0xFF64D2FF),
              title: 'Retour haptique des boutons',
              trailing: GlassSwitch(value: s.touchHaptics, onChanged: (v) => _update(() => s.touchHaptics = v)),
            ),
            if (s.touchLayout.isNotEmpty)
              GlassRow(
                icon: Icons.restart_alt_rounded,
                iconColor: G.red,
                title: 'Disposition personnalisée',
                subtitle: 'Modifiable en jeu (menu › Personnaliser la manette)',
                trailing: GlassButton(label: 'Réinitialiser', onTap: () => _update(() => s.touchLayout.clear())),
              ),
            if (state.isMobile) ...[
              _segmentRow<int>(
                'Gyroscope du téléphone',
                s.gyroMode,
                const [0, 1, 2, 3],
                (v) => AppSettings.gyroModeLabels[v],
                (v) => _update(() => s.gyroMode = v),
              ),
              if (s.gyroMode == 1 || s.gyroMode == 2) ...[
                GlassRow(title: 'Sensibilité de la visée', trailing: _value('${(s.gyroSensitivity * 100).round()} %')),
                GlassSlider(
                  min: 0.3,
                  max: 3,
                  divisions: 27,
                  value: s.gyroSensitivity,
                  onChanged: (v) => _update(() => s.gyroSensitivity = v),
                ),
              ],
            ],
            GlassRow(
              icon: Icons.tune_rounded,
              iconColor: const Color(0xFFFF9F0A),
              title: 'Remappage des boutons',
              subtitle: s.remap == null && s.stickFlags == 0 ? 'Disposition d’origine' : 'Personnalisé',
              trailing: const Icon(Icons.chevron_right_rounded, color: G.tertiary),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RemapScreen()));
                if (mounted) setState(() {});
              },
            ),
            GlassRow(
              icon: Icons.keyboard_command_key_rounded,
              iconColor: G.grey,
              title: 'SHARE + OPTIONS = bouton PS',
              subtitle: 'Pour les manettes sans bouton PS (Backbone, Kishi…)',
              trailing: GlassSwitch(value: s.comboShortcuts, onChanged: (v) => _update(() => s.comboShortcuts = v)),
            ),
            GlassRow(
              icon: Icons.vibration_rounded,
              iconColor: const Color(0xFFBF5AF2),
              title: 'Vibrations',
              subtitle: 'Y compris le retour haptique des jeux PS5',
              trailing: GlassSwitch(value: s.rumble, onChanged: (v) => _update(() => s.rumble = v)),
            ),
            if (Platform.isAndroid || Platform.isIOS)
              GlassRow(
                icon: Icons.smartphone_rounded,
                iconColor: const Color(0xFFBF5AF2),
                title: 'Vibrations du téléphone',
                subtitle: 'Avec la manette tactile, le téléphone vibre comme une manette',
                trailing: GlassSwitch(value: s.phoneHaptics, onChanged: (v) => _update(() => s.phoneHaptics = v)),
              ),
            if (!Platform.isAndroid)
              GlassRow(
                icon: Icons.compress_rounded,
                iconColor: const Color(0xFF5E5CE6),
                title: 'Gâchettes adaptatives',
                subtitle: 'Résistance de L2 / R2 sur DualSense',
                trailing: GlassSwitch(value: s.triggers, onChanged: (v) => _update(() => s.triggers = v)),
              ),
            GlassRow(
              icon: Icons.swap_horiz_rounded,
              iconColor: const Color(0xFFFF375F),
              title: 'Inverser Croix et Rond',
              subtitle: 'Manettes de type Nintendo',
              trailing: GlassSwitch(value: s.swapConfirm, onChanged: (v) => _update(() => s.swapConfirm = v)),
            ),
            GlassRow(
              icon: Icons.sports_esports_rounded,
              iconColor: G.accent,
              title: 'Fonctions DualSense',
              subtitle: 'Gâchettes et retour haptique sur PS5',
              trailing: GlassSwitch(value: s.dualSense, onChanged: (v) => _update(() => s.dualSense = v)),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('COMPTE', style: G.sectionHeader),
        ),
        PsnAccountCard(onChanged: () => setState(() => _account.text = s.psnAccountId)),
        const SizedBox(height: 14),
        GlassSection(
          footer:
              'ID de compte PSN utilisé pour l\'appairage (rempli automatiquement après connexion). '
              'Saisie manuelle possible : Base64 (ex. AbCdEfGhIjk=) ou nombre décimal.',
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: GlassTextField(
                controller: _account,
                label: 'ID de compte PSN',
                icon: accountOk ? Icons.verified_rounded : Icons.badge_rounded,
                helper: _account.text.isEmpty ? null : (accountOk ? 'ID valide' : 'Format invalide'),
                onChanged: (v) => _update(() => s.psnAccountId = v.trim()),
              ),
            ),
            GlassRow(
              icon: Icons.power_settings_new_rounded,
              iconColor: G.green,
              title: 'Réveil automatique',
              subtitle: 'Sort la console du mode repos avant de jouer',
              trailing: GlassSwitch(value: s.autoWake, onChanged: (v) => _update(() => s.autoWake = v)),
            ),
            GlassRow(
              icon: Icons.play_circle_fill_rounded,
              iconColor: G.accent,
              title: 'Reprendre au lancement',
              subtitle: 'Se connecte directement à la dernière console, comme le PS Portal',
              trailing: GlassSwitch(value: s.autoResume, onChanged: (v) => _update(() => s.autoResume = v)),
            ),
          ],
        ),
        GlassSection(
          header: 'Carte (loupe)',
          footer: state.isMobile
              ? 'Agrandit la mini-carte du jeu en temps réel pendant que vous jouez.'
              : 'Double écran : le jeu sur un écran, la carte agrandie en direct sur l’autre.',
          children: [
            _segmentRow<int>(
              'Affichage',
              s.lensMode,
              [0, 1, 2],
              (m) => m == 2 && state.isMobile ? 'Écran partagé' : AppSettings.lensModeLabels[m],
              (m) => _update(() => s.lensMode = m),
            ),
            _segmentRow<int>(
              'Zone agrandie',
              LensPreset.all.indexWhere(
                (p) =>
                    (p.region.left - s.lensRegion[0]).abs() < 0.002 && (p.region.top - s.lensRegion[1]).abs() < 0.002,
              ),
              [for (var i = 0; i < LensPreset.all.length; i++) i],
              (i) => const ['Bas G.', 'Bas D.', 'Haut G.', 'Haut D.', 'Centre'][i],
              (i) => _update(() {
                final r = LensPreset.all[i].region;
                s.lensRegion = [r.left, r.top, r.width, r.height];
              }),
            ),
            GlassRow(
              icon: Icons.map_rounded,
              iconColor: G.green,
              title: 'Tester l’affichage',
              subtitle: 'Aperçu avec une image de démonstration, zone réglable',
              trailing: const Icon(Icons.chevron_right_rounded, color: G.tertiary),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LensPreviewScreen())),
            ),
          ],
        ),
        GlassSection(
          header: 'Apparence',
          children: [
            _segmentRow<int>(
              'Fond d\'accueil',
              s.homeStyle,
              const [0, 1, 2],
              (v) => AppSettings.homeStyleLabels[v],
              (v) => _update(() {
                s.homeStyle = v;
                G.background.value = v;
              }),
              subtitle: 'Animé : couleurs et jaquette du dernier jeu en mouvement lent. '
                  'Classique : fond sombre uni, sans jaquette.',
            ),
          ],
        ),
        GlassSection(
          header: 'PS Cloud',
          footer: 'Jeux PlayStation Plus Premium lancés sur les serveurs de Sony (onglet PS Cloud de l\'accueil). '
              'Les jeux PS5 passent en H.265.',
          children: [
            _segmentRow<int>(
              'Définition',
              s.cloudResolution,
              AppSettings.cloudResolutions,
              (v) => v == 2160 ? '4K' : '${v}p',
              (v) => _update(() => s.cloudResolution = v),
            ),
            _segmentRow<int>(
              'Débit',
              s.cloudBitrateKbps,
              const [8000, 15000, 25000, 40000],
              (v) => '${v ~/ 1000} Mb/s',
              (v) => _update(() => s.cloudBitrateKbps = v),
            ),
          ],
        ),
        GlassSection(
          header: 'Icône de l\'application',
          footer: Platform.isIOS
              ? 'iPhone : une confirmation s\'affiche au changement.'
              : (Platform.isAndroid ? 'Android : l\'icône change sur l\'écran d\'accueil après quelques secondes.' : null),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
              child: Row(
                children: [
                  for (final v in AppSettings.appIcons)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () async {
                          if (s.appIcon == v) return;
                          _update(() => s.appIcon = v);
                          await state.core.setAppIcon(v);
                        },
                        child: Column(
                          children: [
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(color: s.appIcon == v ? G.accent : Colors.transparent, width: 3),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(18),
                                child: Image.asset('assets/icon/app_icon_$v.png', width: 76, height: 76),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(AppSettings.appIconLabels[v]!,
                                style: G.caption.copyWith(color: s.appIcon == v ? G.accent : G.secondary)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        GlassSection(
          header: 'Avancé',
          children: [
            if (state.isMobile)
              GlassRow(
                icon: Icons.auto_awesome_rounded,
                iconColor: const Color(0xFFBF5AF2),
                title: 'Effets visuels avancés',
                subtitle:
                    'Flou en temps réel derrière le verre. Plus beau, mais plus gourmand. Effet au prochain lancement.',
                trailing: GlassSwitch(value: s.fullEffects, onChanged: (v) => _update(() => s.fullEffects = v)),
              ),
            GlassRow(
              icon: Icons.bug_report_rounded,
              iconColor: G.grey,
              title: 'Journal détaillé',
              trailing: GlassSwitch(value: s.verboseLogs, onChanged: (v) => _update(() => s.verboseLogs = v)),
            ),
            if (Updater.supported)
              ListenableBuilder(
                listenable: Updater.instance,
                builder: (context, _) {
                  final u = Updater.instance;
                  return GlassRow(
                    icon: Icons.system_update_rounded,
                    iconColor: G.accent,
                    title: u.available != null ? 'Mise à jour : build ${u.available}' : 'Rechercher une mise à jour',
                    subtitle: u.progress != null
                        ? 'Téléchargement ${(u.progress! * 100).round()} %'
                        : (u.message ?? 'Vérifiée chaque jour, jamais installée pendant une partie'),
                    trailing: u.checking
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : null,
                    onTap: u.available != null ? u.install : () => u.check(force: true),
                  );
                },
              ),
            GlassRow(
              icon: Icons.info_rounded,
              iconColor: G.grey,
              title: 'À propos et licences',
              subtitle: 'Version ${const String.fromEnvironment('PS_BUILD', defaultValue: 'dev')} · moteur ${state.core.version} · protocole chiaki-ng (AGPL-3.0)',
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'PulseStream',
                applicationLegalese:
                    'Logiciel libre sous licence AGPL-3.0.\n'
                    'Protocole Remote Play : libchiaki (projet chiaki-ng).\n'
                    'Non affilié à Sony Interactive Entertainment.',
              ),
            ),
          ],
        ),
      ],
    );
  }
}
