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
    s.codec = VideoCodec.values.firstWhere((c) => c.name == j['codec'], orElse: () => VideoCodec.h264);
    s.hardwareDecode = j['hw_decode'] as bool? ?? true;
    s.audioEnabled = j['audio'] as bool? ?? true;
    s.volume = (j['volume'] as num?)?.toDouble() ?? 1.0;
    s.audioBufferMs = j['audio_buffer'] as int? ?? 60;
    s.touchControls = j['touch_controls'] as bool?;
    s.touchOpacity = (j['touch_opacity'] as num?)?.toDouble() ?? 0.55;
    s.rumble = j['rumble'] as bool? ?? true;
    s.swapConfirm = j['swap_confirm'] as bool? ?? false;
    s.showStats = j['show_stats'] as bool? ?? false;
    s.dualSense = j['dualsense'] as bool? ?? true;
    s.psnAccountId = j['psn_account_id'] as String? ?? '';
    s.psnOnlineId = j['psn_online_id'] as String?;
    s.verboseLogs = j['verbose_logs'] as bool? ?? false;
    s.autoWake = j['auto_wake'] as bool? ?? true;
    s.stretch = j['stretch'] as bool? ?? false;
    s.superRes = j['super_res'] as int? ?? 0;
    s.hdr = j['hdr'] as bool? ?? false;
    s.mobileProfile = j['mobile_profile'] as bool? ?? true;
    s.mobileBitrateKbps = j['mobile_bitrate'] as int? ?? 8000;
    s.fullEffects = j['full_effects'] as bool? ?? false;
    s.autoResume = j['auto_resume'] as bool? ?? false;
    s.lastConsoleMac = j['last_console'] as String?;
    return s;
  }

  Resolution resolution = Resolution.p720;
  int fps = 60;

  /// 0 = default for the resolution
  int bitrateKbps = 0;
  VideoCodec codec = VideoCodec.h264;
  bool hardwareDecode = true;
  bool audioEnabled = true;
  double volume = 1.0;
  int audioBufferMs = 60;

  /// null = automatic (on for phones/tablets, off on desktop)
  bool? touchControls;
  double touchOpacity = 0.55;
  bool rumble = true;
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

  /// Super résolution (adaptive sharpening shader): 0 off, 1 light, 2 balanced, 3 max.
  int superRes = 0;

  /// Live blur + animated background on phones/tablets (heavy on the GPU).
  bool fullEffects = false;

  /// Labels of the sharpness levels used with "Super résolution 2x".
  static const superResLabels = ['Désactivée', 'Faible', 'Moyenne', 'Forte'];

  /// HDR (PS5, H.265 10 bits). Experimental: depends on the screen and decoder.
  bool hdr = false;

  /// On mobile data (4G/5G, metered network): cap the stream to save data and
  /// keep it smooth, like Asobi away from home.
  bool mobileProfile = true;
  int mobileBitrateKbps = 8000;
  static const superResStrength = [0.0, 0.35, 0.65, 1.0];

  /// Opens the last console played on straight away at launch (like the PS Portal).
  bool autoResume = false;
  String? lastConsoleMac;

  int get effectiveBitrate => bitrateKbps > 0 ? bitrateKbps : resolution.defaultBitrate;

  Map<String, dynamic> toJson() => {
    'resolution': resolution.name,
    'fps': fps,
    'bitrate': bitrateKbps,
    'codec': codec.name,
    'hw_decode': hardwareDecode,
    'audio': audioEnabled,
    'volume': volume,
    'audio_buffer': audioBufferMs,
    'touch_controls': touchControls,
    'touch_opacity': touchOpacity,
    'rumble': rumble,
    'swap_confirm': swapConfirm,
    'show_stats': showStats,
    'dualsense': dualSense,
    'psn_account_id': psnAccountId,
    'psn_online_id': psnOnlineId,
    'verbose_logs': verboseLogs,
    'auto_wake': autoWake,
    'stretch': stretch,
    'super_res': superRes,
    'hdr': hdr,
    'mobile_profile': mobileProfile,
    'mobile_bitrate': mobileBitrateKbps,
    'full_effects': fullEffects,
    'auto_resume': autoResume,
    'last_console': lastConsoleMac,
  };
}
