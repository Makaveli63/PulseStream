// SPDX-License-Identifier: AGPL-3.0-only
import 'package:playbridge_core/playbridge_core.dart';

enum Resolution {
  p360(640, 360, '360p'),
  p540(960, 540, '540p'),
  p720(1280, 720, '720p'),
  p1080(1920, 1080, '1080p');

  const Resolution(this.width, this.height, this.label);
  final int width;
  final int height;
  final String label;

  /// Default bitrate (kbps) used by the console for this preset.
  int get defaultBitrate => switch (this) {
    Resolution.p360 => 2000,
    Resolution.p540 => 6000,
    Resolution.p720 => 10000,
    Resolution.p1080 => 15000,
  };
}

class AppSettings {
  AppSettings();

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    final s = AppSettings();
    s.resolution = Resolution.values.firstWhere((r) => r.name == j['resolution'], orElse: () => Resolution.p720);
    s.fps = j['fps'] as int? ?? 60;
    s.bitrateKbps = j['bitrate'] as int? ?? 0;
    // H.265 like PXPlay on PS5 (better picture for the same bitrate). Older
    // settings saved the former H.264 default: switch them once.
    s.codec = j['codec_v2'] == true
        ? VideoCodec.values.firstWhere((c) => c.name == j['codec'], orElse: () => VideoCodec.h265)
        : (j['codec'] == VideoCodec.h265Hdr.name ? VideoCodec.h265Hdr : VideoCodec.h265);
    s.hardwareDecode = j['hw_decode'] as bool? ?? true;
    s.gpuRender = j['gpu_render'] as bool? ?? true;
    final icon = j['app_icon'] as String?;
    s.appIcon = appIcons.contains(icon) ? icon! : 'light';
    // The former 'sunset' icon no longer exists: put the phone back on the default one
    s.legacyIcon = icon == 'sunset';
    s.audioEnabled = j['audio'] as bool? ?? true;
    s.volume = (j['volume'] as num?)?.toDouble() ?? 1.0;
    s.audioBufferMs = j['audio_buffer'] as int? ?? 60;
    s.spatialAudio = j['spatial_audio'] as bool? ?? true;
    s.backgroundMinutes = j['background_minutes'] as int? ?? 5;
    s.homeStyle = j['home_style'] as int? ?? 0;
    s.homeTab = j['home_tab'] as int? ?? 0;
    s.cloudResolution = j['cloud_resolution'] as int? ?? 1080;
    s.cloudBitrateKbps = j['cloud_bitrate'] as int? ?? 15000;
    s.lowLatency = j['low_latency'] as bool? ?? false;
    s.sleepOnExit = j['sleep_on_exit'] as bool? ?? false;
    s.touchControls = j['touch_controls'] as bool?;
    s.touchOpacity = (j['touch_opacity'] as num?)?.toDouble() ?? 0.55;
    s.rumble = j['rumble'] as bool? ?? true;
    s.triggers = j['triggers'] as bool? ?? true;
    s.phoneHaptics = j['phone_haptics'] as bool? ?? true;
    s.swapConfirm = j['swap_confirm'] as bool? ?? false;
    s.showStats = j['show_stats'] as bool? ?? false;
    s.dualSense = j['dualsense'] as bool? ?? true;
    s.psnAccountId = j['psn_account_id'] as String? ?? '';
    s.psnOnlineId = j['psn_online_id'] as String?;
    s.verboseLogs = j['verbose_logs'] as bool? ?? false;
    s.autoWake = j['auto_wake'] as bool? ?? true;
    s.stretch = j['stretch'] as bool? ?? false;
    s.orientation = j['orientation'] as int? ?? 0;
    s.superRes = j['super_res'] as int? ?? 0;
    s.frameGen = j['frame_gen'] as bool? ?? false;
    s.deband = j['deband'] as bool? ?? true;
    s.hdr = j['hdr'] as bool? ?? false;
    s.mobileProfile = j['mobile_profile'] as bool? ?? true;
    s.mobileResolution = Resolution.values.firstWhere(
      (r) => r.name == j['mobile_resolution'],
      orElse: () => Resolution.p720,
    );
    s.mobileBitrateKbps = j['mobile_bitrate'] as int? ?? 8000;
    s.dataLimitGb = j['data_limit_gb'] as int? ?? 0;
    s.internetResolution = Resolution.values.firstWhere((r) => r.name == j['internet_resolution'], orElse: () => Resolution.p720);
    s.internetBitrateKbps = j['internet_bitrate'] as int? ?? 8000;
    s.fullEffects = j['full_effects'] as bool? ?? false;
    s.autoResume = j['auto_resume'] as bool? ?? false;
    s.touchStyle = j['touch_style'] as int? ?? 0;
    s.touchPreset = j['touch_preset'] as int? ?? 0;
    s.touchHaptics = j['touch_haptics'] as bool? ?? true;
    s.touchTapToggle = j['touch_tap_toggle'] as bool? ?? true;
    s.touchScale = (j['touch_scale'] as num?)?.toDouble() ?? 1.0;
    s.touchFloatingStick = j['touch_floating_stick'] as bool? ?? true;
    s.touchDeadzone = (j['touch_deadzone'] as num?)?.toDouble() ?? 0.08;
    s.touchResponse = j['touch_response'] as int? ?? 1;
    final layout = j['touch_layout'];
    if (layout is Map) {
      s.touchLayout = {
        for (final e in layout.entries)
          if (e.value is List && (e.value as List).length == 3)
            e.key as String: [for (final v in e.value as List) (v as num).toDouble()],
      };
    }
    s.gyroMode = j['gyro_mode'] as int? ?? 0;
    s.gyroSensitivity = (j['gyro_sens'] as num?)?.toDouble() ?? 1.0;
    final remap = j['remap'];
    if (remap is List && remap.length == 18) s.remap = [for (final v in remap) v as int];
    s.stickFlags = j['stick_flags'] as int? ?? 0;
    s.comboShortcuts = j['combo_shortcuts'] as bool? ?? true;
    // Like PXPlay: the resolution never drops by itself (old default was on).
    s.autoQuality = j['auto_quality_v2'] == true && (j['auto_quality'] as bool? ?? false);
    s.lensMode = j['lens_mode'] as int? ?? 0;
    final lr = j['lens_region'];
    if (lr is List && lr.length == 4) s.lensRegion = [for (final v in lr) (v as num).toDouble()];
    final lo = j['lens_overlay'];
    if (lo is List && lo.length == 3) s.lensOverlay = [for (final v in lo) (v as num).toDouble()];
    s.lastConsoleMac = j['last_console'] as String?;
    return s;
  }

  Resolution resolution = Resolution.p720;
  int fps = 60;

  /// 0 = default for the resolution
  int bitrateKbps = 0;
  VideoCodec codec = VideoCodec.h265;
  bool hardwareDecode = true;

  /// Windows: frames stay on the graphics card (D3D11), like PXPlay.
  bool gpuRender = true;

  /// App icon: 'light' (white controller), 'sunset' (black), 'dark' (night).
  String appIcon = 'light';
  bool legacyIcon = false;
  static const appIcons = ['light', 'dark'];
  static const appIconLabels = {'light': 'Claire', 'dark': 'Sombre'};
  bool audioEnabled = true;
  double volume = 1.0;
  int audioBufferMs = 60;

  /// iPhone/iPad: Spatial Audio with AirPods / Beats (head tracking).
  bool spatialAudio = true;

  /// Android: minutes the session stays alive in the background (0 = off).
  int backgroundMinutes = 5;
  static const backgroundChoices = [0, 1, 3, 5, 10, 15, 30];

  /// Home background: 0 animated (drifting aurora + moving artwork),
  /// 1 still, 2 classic (plain dark, no artwork).
  int homeStyle = 0;

  /// Home tab: 0 = Remote Play, 1 = PS Cloud.
  int homeTab = 0;

  /// PS Cloud stream: height (720 / 1080 / 1440 / 2160) and bitrate.
  int cloudResolution = 1080;
  int cloudBitrateKbps = 15000;
  static const cloudResolutions = [720, 1080, 1440, 2160];

  /// Presentation: newest frame at once (true) or evenly paced (false).
  bool lowLatency = false;

  /// "Quitter la partie" also puts the console in rest mode.
  bool sleepOnExit = false;
  static const homeStyleLabels = ['Animé', 'Statique', 'Classique'];

  /// null = automatic (on for phones/tablets, off on desktop)
  bool? touchControls;
  double touchOpacity = 0.55;
  bool rumble = true;
  /// DualSense adaptive triggers (resistance / vibration in L2 and R2).
  bool triggers = true;
  /// The phone vibrates itself when playing with the touch controls.
  bool phoneHaptics = true;
  bool swapConfirm = false;
  bool showStats = false;
  bool dualSense = true;

  /// Base64 or decimal PSN account id (required for PS4 >= 7.0 and PS5).
  String psnAccountId = '';

  /// PSN name shown when signed in through PlayStation Network.
  String? psnOnlineId;
  bool verboseLogs = false;
  bool autoWake = true;
  bool stretch = false;

  /// Phone orientation in game: 0 auto (landscape; also upright when a
  /// controller is connected, e.g. a pad clipped under the screen),
  /// 1 landscape, 2 upright (portrait).
  int orientation = 0;
  static const orientationLabels = ['Auto', 'Paysage', 'Vertical'];

  /// Super résolution (adaptive sharpening shader): 0 off, 1 light, 2 balanced, 3 max.
  int superRes = 0;

  /// Windows: in-between frames on 120 Hz+ screens (60 -> 120 fps).
  bool frameGen = false;

  /// Anti-banding + dithering (smooth gradients: skies, shadows, fades).
  bool deband = true;

  /// Live blur + animated background on phones/tablets (heavy on the GPU).
  bool fullEffects = false;

  /// Labels of the sharpness levels used with "Super résolution 2x".
  static const superResLabels = ['Désactivée', 'Faible', 'Moyenne', 'Forte'];

  /// HDR (PS5, H.265 10 bits). Experimental: depends on the screen and decoder.
  bool hdr = false;

  /// On mobile data (4G/5G, metered network): cap the stream to save data and
  /// keep it smooth, like Asobi away from home.
  bool mobileProfile = true;
  /// Highest resolution on 4G/5G with the mobile profile.
  Resolution mobileResolution = Resolution.p720;
  int mobileBitrateKbps = 8000;
  /// Monthly mobile data allowance for PulseStream, in GB (0 = no limit).
  /// Warns at 80 % / 100 % and lowers the quality past 80 %.
  int dataLimitGb = 0;

  /// Playing through PlayStation Network (away from the console): the stream
  /// crosses the Internet, so it is capped like chiaki-ng's remote profile.
  Resolution internetResolution = Resolution.p720;
  int internetBitrateKbps = 8000;
  static const superResStrength = [0.0, 0.35, 0.65, 1.0];

  /// Opens the last console played on straight away at launch (like the PS Portal).
  bool autoResume = false;
  String? lastConsoleMac;

  // ---- on-screen controller
  /// 0 = glass, 1 = honeycomb (hexagons), 2 = transparent (outlines only)
  int touchStyle = 0;
  static const touchStyleLabels = ['Verre', 'Nid d’abeille', 'Transparent'];
  bool touchHaptics = true;

  /// 0 = left stick high and d-pad low (swapped), 1 = PlayStation.
  int touchPreset = 0;
  static const touchPresetLabels = ['Joystick en haut', 'Croix en haut'];

  /// Tap an empty area of the screen to show / hide the controls.
  bool touchTapToggle = true;
  double touchScale = 1.0;
  /// Left stick appears under the thumb wherever it lands in its zone.
  bool touchFloatingStick = true;
  /// Stick dead zone (0..0.3) and response: 0 precise, 1 normal, 2 fast.
  double touchDeadzone = 0.08;
  int touchResponse = 1;
  static const touchResponseLabels = ['Précise', 'Normale', 'Rapide'];

  /// Custom layout: element id -> [centre x (0..1), centre y (0..1), scale].
  Map<String, List<double>> touchLayout = {};

  // ---- phone gyroscope
  /// 0 off, 1 aim (right stick), 2 aim while L2 is held, 3 DualSense motion
  int gyroMode = 0;
  static const gyroModeLabels = ['Désactivé', 'Visée', 'Visée avec L2', 'Gyro manette'];
  double gyroSensitivity = 1.0;

  // ---- remapping
  /// Target of each button (index = source, see [remapNames]); null = default.
  List<int>? remap;
  static const remapNames = [
    'Croix',
    'Rond',
    'Carré',
    'Triangle',
    'Gauche',
    'Droite',
    'Haut',
    'Bas',
    'L1',
    'R1',
    'L3',
    'R3',
    'Options',
    'Share',
    'Pavé tactile',
    'PS',
    'L2',
    'R2',
  ];
  int stickFlags = 0;

  /// SHARE + OPTIONS together = PS button (controllers without one).
  bool comboShortcuts = true;

  /// Lowers the resolution by itself when the connection stays poor.
  bool autoQuality = false;

  // ---- map / lens (zoomed part of the picture, e.g. the GTA mini-map)
  /// 0 off, 1 floating over the game, 2 dual screen (PC: second monitor)
  int lensMode = 0;
  static const lensModeLabels = ['Désactivée', 'Incrustée', 'Double écran'];

  /// Region of the picture to enlarge: left, top, width, height (0..1).
  List<double> lensRegion = [0.012, 0.745, 0.17, 0.235];

  /// Floating lens: centre x, centre y (0..1 of the screen), width (0..1).
  List<double> lensOverlay = [0.82, 0.3, 0.3];

  int get effectiveBitrate => bitrateKbps > 0 ? bitrateKbps : resolution.defaultBitrate;

  Map<String, dynamic> toJson() => {
    'resolution': resolution.name,
    'fps': fps,
    'frame_gen': frameGen,
    'deband': deband,
    'bitrate': bitrateKbps,
    'codec': codec.name,
    'codec_v2': true,
    'hw_decode': hardwareDecode,
    'gpu_render': gpuRender,
    'app_icon': appIcon,
    'audio': audioEnabled,
    'volume': volume,
    'audio_buffer': audioBufferMs,
    'spatial_audio': spatialAudio,
    'background_minutes': backgroundMinutes,
    'home_style': homeStyle,
    'home_tab': homeTab,
    'cloud_resolution': cloudResolution,
    'cloud_bitrate': cloudBitrateKbps,
    'low_latency': lowLatency,
    'sleep_on_exit': sleepOnExit,
    'touch_controls': touchControls,
    'touch_opacity': touchOpacity,
    'rumble': rumble,
    'triggers': triggers,
    'phone_haptics': phoneHaptics,
    'swap_confirm': swapConfirm,
    'show_stats': showStats,
    'dualsense': dualSense,
    'psn_account_id': psnAccountId,
    'psn_online_id': psnOnlineId,
    'verbose_logs': verboseLogs,
    'auto_wake': autoWake,
    'stretch': stretch,
    'orientation': orientation,
    'super_res': superRes,
    'hdr': hdr,
    'mobile_profile': mobileProfile,
    'mobile_resolution': mobileResolution.name,
    'mobile_bitrate': mobileBitrateKbps,
    'data_limit_gb': dataLimitGb,
    'internet_resolution': internetResolution.name,
    'internet_bitrate': internetBitrateKbps,
    'full_effects': fullEffects,
    'auto_resume': autoResume,
    'touch_style': touchStyle,
    'touch_preset': touchPreset,
    'touch_haptics': touchHaptics,
    'touch_tap_toggle': touchTapToggle,
    'touch_scale': touchScale,
    'touch_floating_stick': touchFloatingStick,
    'touch_deadzone': touchDeadzone,
    'touch_response': touchResponse,
    'touch_layout': touchLayout,
    'gyro_mode': gyroMode,
    'gyro_sens': gyroSensitivity,
    'remap': remap,
    'stick_flags': stickFlags,
    'combo_shortcuts': comboShortcuts,
    'auto_quality': autoQuality,
    'auto_quality_v2': true,
    'lens_mode': lensMode,
    'lens_region': lensRegion,
    'lens_overlay': lensOverlay,
    'last_console': lastConsoleMac,
  };
}
