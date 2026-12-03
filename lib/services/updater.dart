// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:playbridge_core/playbridge_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android: checks the latest GitHub release once a day, downloads the APK
/// with progress and hands it to Android's installer (the user confirms).
/// Never during a game: the home screen only shows the offer.
class Updater extends ChangeNotifier {
  Updater._();
  static final instance = Updater._();

  static const _repo = 'Makaveli63/PulseStream';
  static const _kChecked = 'update_checked_ms';
  static final int current = int.tryParse(const String.fromEnvironment('PS_BUILD')) ?? 0;

  static bool get supported => Platform.isAndroid && current > 0;

  /// Newer build number on GitHub, null if up to date / unknown.
  int? available;
  String? _apkUrl;

  /// 0..1 while downloading, null otherwise.
  double? progress;
  String? message;
  bool checking = false;
  HttpClient? _client;

  Future<void> check({bool force = false}) async {
    if (!supported || checking || progress != null) return;
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - (prefs.getInt(_kChecked) ?? 0) < const Duration(hours: 20).inMilliseconds) return;
    checking = true;
    message = null;
    notifyListeners();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse('https://api.github.com/repos/$_repo/releases/latest'));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'PulseStream');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) throw 'GitHub ${res.statusCode}';
      final j = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      // tag "build-<run number>-<attempt>"
      final m = RegExp(r'build-(\d+)').firstMatch(j['tag_name'] as String? ?? '');
      final build = int.tryParse(m?.group(1) ?? '');
      final asset = (j['assets'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .where((a) => a['name'] == 'PulseStream.apk')
          .firstOrNull;
      await prefs.setInt(_kChecked, now);
      if (build != null && build > current && asset != null) {
        available = build;
        _apkUrl = asset['browser_download_url'] as String?;
      } else {
        available = null;
        if (force) message = 'PulseStream est à jour (build $current)';
      }
    } catch (e) {
      if (force) message = 'Vérification impossible : $e';
    } finally {
      client.close(force: true);
      checking = false;
      notifyListeners();
    }
  }

  void cancel() {
    _client?.close(force: true);
    _client = null;
  }

  Future<void> install() async {
    final url = _apkUrl;
    if (url == null || progress != null) return;
    progress = 0;
    message = null;
    notifyListeners();
    final client = _client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final file = File('${Directory.systemTemp.path}/PulseStream-update.apk');
    try {
      final res = await (await client.getUrl(Uri.parse(url))).close();
      if (res.statusCode != 200) throw 'téléchargement ${res.statusCode}';
      final total = res.contentLength;
      var got = 0;
      final sink = file.openWrite();
      try {
        await for (final chunk in res) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) {
            final p = got / total;
            if (p - (progress ?? 0) > 0.01 || p == 1) {
              progress = p;
              notifyListeners();
            }
          }
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) throw 'fichier incomplet';
      progress = null;
      final r = await PulseStreamCore.instance.installApk(file.path, onStatus: (s) {
        message = s == 'ok' ? null : 'Installation : $s';
        notifyListeners();
      });
      message = switch (r) {
        'ok' => null,
        'permission' => 'Autorisez PulseStream à installer des applis, puis touchez de nouveau Installer',
        _ => 'Installation : $r',
      };
    } catch (e) {
      message = _client == null ? 'Téléchargement annulé' : 'Échec : $e';
    } finally {
      _client = null;
      progress = null;
      client.close(force: true);
      notifyListeners();
    }
  }
}
