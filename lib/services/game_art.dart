// SPDX-License-Identifier: AGPL-3.0-only
//
// Artwork of the game running / last played on a console, used as background
// (console cards, home screen, connection screen).
//
// Sources, in order:
//   1. PlayStation catalog (wide key art) – needs the PSN session token
//   2. PS4 title metadata service (TMDB, square cover) – public, PS4 only
// Results (URLs) are cached in memory and in shared preferences.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GameInfo {
  const GameInfo({required this.titleId, required this.name, this.imageUrl, this.coverUrl, this.playedAt});

  factory GameInfo.fromJson(Map<String, dynamic> j) => GameInfo(
    titleId: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    imageUrl: j['image'] as String?,
    coverUrl: j['cover'] as String?,
    playedAt: DateTime.tryParse(j['played'] as String? ?? ''),
  );

  /// e.g. PPSA01284 or CUSA00419
  final String titleId;
  final String name;

  /// Wide key art (16:9), preferred for backgrounds.
  final String? imageUrl;

  /// Square cover / icon.
  final String? coverUrl;
  final DateTime? playedAt;

  String? get bestImage => imageUrl ?? coverUrl;

  GameInfo copyWith({String? name, String? imageUrl, String? coverUrl, DateTime? playedAt}) => GameInfo(
    titleId: titleId,
    name: name ?? this.name,
    imageUrl: imageUrl ?? this.imageUrl,
    coverUrl: coverUrl ?? this.coverUrl,
    playedAt: playedAt ?? this.playedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': titleId,
    'name': name,
    'image': imageUrl,
    'cover': coverUrl,
    'played': playedAt?.toIso8601String(),
  };
}

abstract final class GameArt {
  static const _prefsKey = 'game_art_v1';
  static final Map<String, GameInfo?> _cache = {};
  static final Map<String, Future<GameInfo?>> _pending = {};
  static bool _loaded = false;

  // Public key used by the PS4 to sign title metadata URLs.
  static const _tmdbKey =
      'F5DE66D2680E255B2DF79E74F890EBF349262F618BCAE2A9ACCDEE5156CE8DF2CDF2D48C71173CDC2594465B87405D197CF1AED3B7E9671EEB56CA6753C2E6B0';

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
      final map = <String, dynamic>{};
      _cache.forEach((k, v) {
        if (v != null && v.bestImage != null) map[k] = v.toJson();
      });
      await prefs.setString(_prefsKey, jsonEncode(map));
    } catch (_) {}
  }

  static String _npTitleId(String titleId) => titleId.contains('_') ? titleId : '${titleId}_00';

  /// Resolves the artwork of a title. [name] is the name reported by the console.
  static Future<GameInfo?> lookup(String titleId, {String? name, String? psnToken}) async {
    if (titleId.isEmpty) return null;
    await _load();
    final cached = _cache[titleId];
    if (cached != null && cached.bestImage != null) return cached;
    return _pending[titleId] ??= _resolve(titleId, name, psnToken).whenComplete(() => _pending.remove(titleId));
  }

  static Future<GameInfo?> _resolve(String titleId, String? name, String? psnToken) async {
    var info = GameInfo(titleId: titleId, name: name ?? '');
    if (psnToken != null) {
      final c = await _fromCatalog(titleId, psnToken);
      if (c != null) {
        info = info.copyWith(name: info.name.isEmpty ? c.name : null, imageUrl: c.imageUrl, coverUrl: c.coverUrl);
      }
    }
    if (info.coverUrl == null && titleId.startsWith('CUSA')) {
      final t = await _fromTmdb(titleId);
      if (t != null) info = info.copyWith(name: info.name.isEmpty ? t.name : null, coverUrl: t.coverUrl);
    }
    _cache[titleId] = info;
    if (info.bestImage != null) await _save();
    return info;
  }

  static Future<Map<String, dynamic>?> _getJson(Uri uri, {String? bearer}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri);
      if (bearer != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body);
      return json is Map<String, dynamic> ? json : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String _country() {
    final locale = Platform.localeName; // fr_FR, en_US…
    final parts = locale.split(RegExp('[_.-]'));
    return parts.length > 1 ? parts[1].toUpperCase() : 'FR';
  }

  static String _language() {
    final parts = Platform.localeName.split(RegExp('[_.-]'));
    return parts.length > 1 ? '${parts[0]}-${parts[1].toUpperCase()}' : 'fr-FR';
  }

  /// PlayStation catalog: wide key art + cover.
  static Future<GameInfo?> _fromCatalog(String titleId, String token) async {
    final uri = Uri.parse(
      'https://m.np.playstation.com/api/catalog/v2/titles/${_npTitleId(titleId)}/concepts'
      '?country=${_country()}&language=${_language()}',
    );
    final j = await _getJson(uri, bearer: token);
    if (j == null) return null;
    final images = <String, String>{};
    final media = j['media'];
    final list = media is Map ? media['images'] : j['images'];
    if (list is List) {
      for (final img in list) {
        if (img is Map && img['type'] is String && img['url'] is String) {
          images[img['type'] as String] = img['url'] as String;
        }
      }
    }
    String? pick(List<String> types) {
      for (final t in types) {
        if (images[t] != null) return images[t];
      }
      return null;
    }

    final wide = pick(['GAMEHUB_COVER_ART', 'BACKGROUND', 'HERO_CHARACTER', 'SCREENSHOT']);
    final cover = pick(['MASTER', 'PORTRAIT_BANNER', 'FOUR_BY_THREE_BANNER', 'LOGO']);
    if (wide == null && cover == null) return null;
    return GameInfo(titleId: titleId, name: j['name'] as String? ?? '', imageUrl: wide, coverUrl: cover);
  }

  /// PS4 title metadata (square icon), signed with the public TMDB key.
  static Future<GameInfo?> _fromTmdb(String titleId) async {
    final np = _npTitleId(titleId);
    final key = List<int>.generate(
      _tmdbKey.length ~/ 2,
      (i) => int.parse(_tmdbKey.substring(i * 2, i * 2 + 2), radix: 16),
    );
    final hash = Hmac(sha1, key).convert(utf8.encode(np)).toString().toUpperCase();
    final j = await _getJson(Uri.parse('https://tmdb.np.dl.playstation.net/tmdb2/${np}_$hash/$np.json'));
    if (j == null) return null;
    String? icon;
    final icons = j['icons'];
    if (icons is List && icons.isNotEmpty) {
      final big = icons.whereType<Map>().where((i) => '${i['type']}'.contains('512')).toList();
      icon = (big.isNotEmpty ? big.first : icons.first as Map)['icon'] as String?;
    }
    String name = '';
    final names = j['names'];
    if (names is List && names.isNotEmpty && names.first is Map) name = (names.first as Map)['name'] as String? ?? '';
    return icon == null ? null : GameInfo(titleId: titleId, name: name, coverUrl: icon);
  }

  /// Last game played on the PSN account (works away from home, console off).
  static Future<GameInfo?> lastPlayedOnAccount(String token) async {
    final j = await _getJson(
      Uri.parse(
        'https://m.np.playstation.com/api/gamelist/v2/users/me/titles'
        '?categories=ps4_game,ps5_native_game&limit=1&offset=0',
      ),
      bearer: token,
    );
    final titles = j?['titles'];
    if (titles is! List || titles.isEmpty || titles.first is! Map) return null;
    final t = titles.first as Map;
    final id = t['titleId'] as String? ?? '';
    final base = GameInfo(
      titleId: id,
      name: t['name'] as String? ?? '',
      coverUrl: t['imageUrl'] as String?,
      playedAt: DateTime.tryParse(t['lastPlayedDateTime'] as String? ?? ''),
    );
    final full = await lookup(id, name: base.name, psnToken: token);
    return (full ?? base).copyWith(coverUrl: base.coverUrl, playedAt: base.playedAt);
  }
}
