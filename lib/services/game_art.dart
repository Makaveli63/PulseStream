// SPDX-License-Identifier: AGPL-3.0-only
//
// Artwork of the game running / last played on a console, used as background
// (console cards, home screen, connection screen), like the PS5 home screen,
// Asobi or PXPlay.
//
// Source: the public PlayStation catalog (no sign-in needed). For a title id
// (PPSA01284, CUSA00900…) it returns the PS5 home "hero" art, the game logo
// and the cover. The last game of the account comes from the PSN game list
// (needs the PlayStation App session, see PsnAuth).
// Results are cached in memory and in shared preferences.

import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

class GameInfo {
  const GameInfo({
    required this.titleId,
    required this.name,
    this.imageUrl,
    this.coverUrl,
    this.logoUrl,
    this.playedAt,
    this.playMinutes,
  });

  factory GameInfo.fromJson(Map<String, dynamic> j) => GameInfo(
    titleId: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    imageUrl: j['image'] as String?,
    coverUrl: j['cover'] as String?,
    logoUrl: j['logo'] as String?,
    playedAt: DateTime.tryParse(j['played'] as String? ?? ''),
    playMinutes: j['minutes'] as int?,
  );

  /// e.g. PPSA01284 or CUSA00900
  final String titleId;
  final String name;

  /// Wide key art (16:9, the PS5 home screen art), preferred for backgrounds.
  final String? imageUrl;

  /// Square cover / icon.
  final String? coverUrl;

  /// Transparent game logo, drawn over the art.
  final String? logoUrl;
  final DateTime? playedAt;

  /// Total play time on the PSN account (PlayStation App figure), minutes.
  final int? playMinutes;

  /// "61 h de jeu" / "45 min de jeu".
  String? get playTimeLabel {
    final m = playMinutes;
    if (m == null || m <= 0) return null;
    return m >= 60 ? '${m ~/ 60} h de jeu' : '$m min de jeu';
  }

  String? get bestImage => imageUrl ?? coverUrl;

  GameInfo copyWith({
    String? name,
    String? imageUrl,
    String? coverUrl,
    String? logoUrl,
    DateTime? playedAt,
    int? playMinutes,
  }) =>
      GameInfo(
        titleId: titleId,
        name: name ?? this.name,
        imageUrl: imageUrl ?? this.imageUrl,
        coverUrl: coverUrl ?? this.coverUrl,
        logoUrl: logoUrl ?? this.logoUrl,
        playedAt: playedAt ?? this.playedAt,
        playMinutes: playMinutes ?? this.playMinutes,
      );

  Map<String, dynamic> toJson() => {
    'id': titleId,
    'name': name,
    'image': imageUrl,
    'cover': coverUrl,
    'logo': logoUrl,
    'played': playedAt?.toIso8601String(),
    if (playMinutes != null) 'minutes': playMinutes,
  };
}

abstract final class GameArt {
  static const _prefsKey = 'game_art_v2';
  static final Map<String, GameInfo> _cache = {};
  static final Map<String, Future<GameInfo?>> _pending = {};
  static bool _loaded = false;

  /// Requested image widths (the image CDN resizes on the fly: a 4K key art
  /// is 1.4 MB, 1920 px wide is ~250 KB).
  static int get _wideWidth => (Platform.isAndroid || Platform.isIOS) ? 1280 : 1920;

  static Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      map.forEach((k, v) => _cache[k] = GameInfo.fromJson(v as Map<String, dynamic>));
    } catch (_) {}
  }

  static Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(_cache.map((k, v) => MapEntry(k, v.toJson()))));
    } catch (_) {}
  }

  static String _npTitleId(String titleId) => titleId.contains('_') ? titleId : '${titleId}_00';
  static String _bareTitleId(String titleId) => titleId.split('_').first;

  static ({String country, String language}) _locale() {
    final parts = Platform.localeName.split(RegExp('[_.-]'));
    final lang = parts.isNotEmpty && parts[0].length == 2 ? parts[0].toLowerCase() : 'fr';
    final country = parts.length > 1 && parts[1].length == 2 ? parts[1].toUpperCase() : 'FR';
    return (country: country, language: '$lang-$country');
  }

  /// Resolves the artwork of a title. [name] is the name reported by the console.
  static Future<GameInfo?> lookup(String titleId, {String? name}) async {
    if (titleId.isEmpty) return null;
    final id = _bareTitleId(titleId);
    await _load();
    final cached = _cache[id];
    if (cached != null && cached.bestImage != null) return cached;
    return _pending[id] ??= _resolve(id, name).whenComplete(() {
      _pending.remove(id); // must not return the removed future (it would wait for itself)
    });
  }

  static Future<GameInfo?> _resolve(String titleId, String? name) async {
    final c = await _fromCatalog(titleId);
    if (c == null) return name == null || name.isEmpty ? null : GameInfo(titleId: titleId, name: name);
    final info = c.copyWith(name: c.name.isEmpty ? name : null);
    _cache[titleId] = info;
    await _save();
    return info;
  }

  static Future<dynamic> _getJson(Uri uri, {String? bearer}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri);
      if (bearer != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      return jsonDecode(await res.transform(utf8.decoder).join());
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Public PlayStation catalog. The answer is a list of "concepts"; the
  /// country, language and age parameters must be given together.
  static Future<GameInfo?> _fromCatalog(String titleId) async {
    final loc = _locale();
    Future<dynamic> query(String country, String language) => _getJson(
      Uri.parse(
        'https://m.np.playstation.com/api/catalog/v2/titles/${_npTitleId(titleId)}/concepts'
        '?country=$country&language=$language&age=99',
      ),
    );
    var j = await query(loc.country, loc.language);
    if (!_hasConcept(j)) j = await query('US', 'en-US'); // title not sold in this store
    if (!_hasConcept(j)) return null;
    final concept = (j as List).first as Map<String, dynamic>;
    final images = <String, String>{};
    final list = (concept['media'] as Map?)?['images'];
    if (list is List) {
      for (final img in list) {
        if (img is Map && img['type'] is String && img['url'] is String) {
          images[img['type'] as String] = img['url'] as String;
        }
      }
    }
    String? pick(List<String> types, int width) {
      for (final t in types) {
        final u = images[t];
        if (u != null) return '$u?w=$width';
      }
      return null;
    }

    return GameInfo(
      titleId: titleId,
      name: concept['name'] as String? ?? '',
      imageUrl: pick(['GAMEHUB_COVER_ART', 'BACKGROUND_LAYER_ART', 'FOUR_BY_THREE_BANNER'], _wideWidth),
      coverUrl: pick(['MASTER', 'PORTRAIT_BANNER'], 512),
      logoUrl: pick(['LOGO'], 720),
    );
  }

  static bool _hasConcept(dynamic j) =>
      j is List &&
      j.isNotEmpty &&
      j.first is Map &&
      (j.first as Map)['errorCode'] == null &&
      (j.first as Map)['media'] != null;

  /// Most recently played game of the PSN account (works away from home and
  /// with the console off). Needs the PlayStation App access token.
  static Future<GameInfo?> lastPlayedOnAccount(String mobileToken) async {
    final j = await _getJson(
      Uri.parse(
        'https://m.np.playstation.com/api/gamelist/v2/users/me/titles'
        '?categories=ps4_game,ps5_native_game&limit=1&offset=0',
      ),
      bearer: mobileToken,
    );
    final titles = j is Map ? j['titles'] : null;
    if (titles is! List || titles.isEmpty || titles.first is! Map) return null;
    final t = titles.first as Map;
    final id = _bareTitleId(t['titleId'] as String? ?? '');
    final played = DateTime.tryParse(t['lastPlayedDateTime'] as String? ?? '');
    final full = await lookup(id, name: t['name'] as String?);
    final base = GameInfo(titleId: id, name: t['name'] as String? ?? '', coverUrl: t['imageUrl'] as String?);
    return (full ?? base).copyWith(playedAt: played, playMinutes: parseDurationMinutes(t['playDuration']));
  }

  /// Recently played games of the PSN account (newest first), with their
  /// square cover art: the home screen's "Derniers jeux" grid.
  static Future<List<GameInfo>> recentOnAccount(String mobileToken, {int limit = 12}) async {
    final j = await _getJson(
      Uri.parse(
        'https://m.np.playstation.com/api/gamelist/v2/users/me/titles'
        '?categories=ps4_game,ps5_native_game&limit=$limit&offset=0',
      ),
      bearer: mobileToken,
    );
    final titles = j is Map ? j['titles'] : null;
    if (titles is! List) return const [];
    final out = <GameInfo>[];
    final seen = <String>{};
    for (final t in titles.whereType<Map>()) {
      final id = _bareTitleId(t['titleId'] as String? ?? '');
      final name = t['name'] as String? ?? '';
      final cover = t['imageUrl'] as String?;
      if (cover == null || cover.isEmpty || !seen.add(name.isEmpty ? id : name)) continue;
      out.add(GameInfo(
        titleId: id,
        name: name,
        coverUrl: cover,
        playedAt: DateTime.tryParse(t['lastPlayedDateTime'] as String? ?? ''),
        playMinutes: parseDurationMinutes(t['playDuration']),
      ));
    }
    return out;
  }

  /// ISO 8601 duration of the PSN game list ("PT61H23M10S", "P2DT3H") in
  /// minutes, or null.
  static int? parseDurationMinutes(Object? v) {
    if (v is! String) return null;
    final m = RegExp(r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:[\d.]+S)?)?$').firstMatch(v);
    if (m == null) return null;
    int g(int i) => int.tryParse(m.group(i) ?? '') ?? 0;
    return g(1) * 1440 + g(2) * 60 + g(3);
  }
}
