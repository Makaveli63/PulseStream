// SPDX-License-Identifier: AGPL-3.0-only
//
// PS Cloud (PlayStation Plus Premium): catalog of the games that can be
// streamed from Sony's servers, loaded by libpscloud (Pylux's chiaki).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:playbridge_core/playbridge_core.dart';

import 'app_state.dart';

class CloudGame {
  CloudGame(this.json);

  final Map<String, dynamic> json;

  String _s(String k) => json[k] as String? ?? '';
  String get productId => _s('productId');
  String get name => _s('name');
  String get imageUrl {
    final u = _s('imageUrl').isNotEmpty ? _s('imageUrl') : _image(const [10, 1, 2, 5]);
    return u.isNotEmpty ? _https(u) : storeImage;
  }

  /// PlayStation Store cover from the product id (public), when the
  /// catalog has no picture.
  String get storeImage {
    final re = RegExp(r'^[A-Z]{2}\d{4}-[A-Z]{4}\d{5}_00-[A-Z0-9]{16}$');
    final id = [productId, _s('storeProductId'), _s('catalogProductId'), streamIdentifier, entitlementId]
        .firstWhere(re.hasMatch, orElse: () => '');
    if (id.isEmpty) return '';
    final cat = CloudCatalog.instance;
    final lang = (cat.language.split('-').first).toLowerCase();
    return 'https://store.playstation.com/store/api/chihiro/00_09_000/container/'
        '${cat.storeCountry}/${lang.isEmpty ? 'fr' : lang}/999/$id/image?w=480&h=480';
  }
  String get landscapeUrl =>
      _https(_s('landscapeImageUrl').isNotEmpty ? _s('landscapeImageUrl') : _image(const [12, 13, 3]));

  /// iOS refuses plain http images (App Transport Security).
  static String _https(String u) => u.startsWith('http://') ? 'https://${u.substring(7)}' : u;
  bool get unverified => json['streamUnverified'] == true;

  /// Sony's "images" list: {type, url}; 10 = cover, 12/13 = landscape.
  String _image(List<int> types) {
    final list = json['images'] ?? (json['media'] is Map ? (json['media'] as Map)['images'] : null);
    if (list is! List) return '';
    String any = '';
    for (final t in types) {
      for (final im in list) {
        if (im is! Map) continue;
        final u = (im['url'] as String?) ?? '';
        if (u.isEmpty) continue;
        if (any.isEmpty) any = u;
        if (im['type'] == t || '${im['type']}' == '$t') return u;
      }
    }
    return any;
  }
  String get category => _s('category'); // owned | streamable | purchaseable
  String get platform => _s('platform'); // ps3 | ps4 | ps5
  bool get owned => json['isOwned'] == true;
  bool get plus => json['plusCatalog'] == true;
  String get streamServiceType => _s('streamServiceType').isEmpty ? _s('serviceType') : _s('streamServiceType');
  String get streamIdentifier => _s('streamIdentifier').isEmpty ? productId : _s('streamIdentifier');
  String get entitlementId => _s('entitlementId');
  bool get playable => category != 'purchaseable';
  String get platformLabel => platform.toUpperCase();
}

enum CloudFilter { all, ps5, ps4, ps3, owned }

class CloudCatalog extends ChangeNotifier {
  CloudCatalog._();
  static final CloudCatalog instance = CloudCatalog._();

  final _state = AppState.instance;
  PulseStreamCore get _core => _state.core;

  List<CloudGame> games = const [];
  bool loading = false;
  String? error;
  String? warning;
  String settledLocale = '';
  String storeLang = '';
  String region = '';
  bool foreign = false;
  DateTime? loadedAt;
  StreamSubscription<Map<String, dynamic>>? _sub;

  bool get available => _state.initError == null && _core.isReady && _core.cloudAvailable;
  bool get signedIn => _state.psnNpsso != null;

  String get _cacheDir {
    final d = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}pscloud-cache');
    try {
      d.createSync(recursive: true);
    } catch (_) {}
    return d.path;
  }

  String get _locale {
    final l = Platform.localeName.replaceAll('_', '-').split('.').first;
    return l.contains('-') ? l : 'fr-FR';
  }

  /// Loads the catalog (from the library's cache when fresh).
  void load({bool force = false}) {
    if (!available || loading) return;
    final npsso = _state.psnNpsso;
    if (npsso == null) {
      error = null;
      notifyListeners();
      return;
    }
    if (!force && games.isNotEmpty && loadedAt != null && DateTime.now().difference(loadedAt!).inHours < 6) return;
    _sub ??= _core.cloudEvents.listen(_onEvent);
    loading = true;
    error = null;
    notifyListeners();
    if (!_core.fetchCloudCatalog(npsso: npsso, locale: _locale, cacheDir: _cacheDir, force: force)) {
      loading = false;
      error = 'Le catalogue n\'a pas pu être chargé.';
      notifyListeners();
    }
  }

  void _onEvent(Map<String, dynamic> e) {
    switch (e['type']) {
      case 'catalog':
        final data = e['data'] as Map<String, dynamic>? ?? const {};
        games = [
          for (final g in data['games'] as List? ?? const [])
            if (g is Map<String, dynamic>) CloudGame(g),
        ];
        final w = data['warning'] as String? ?? '';
        warning = w.isEmpty ? null : w;
        settledLocale = data['settledLocale'] as String? ?? '';
        storeLang = data['resolvedStoreLang'] as String? ?? '';
        region = data['fallbackRegion'] as String? ?? '';
        foreign = data['nativeMode'] == false && region.isNotEmpty;
        loadedAt = DateTime.now();
        loading = false;
        _logImages();
        notifyListeners();
      case 'catalog_error':
        loading = false;
        error = e['error'] as String? ?? 'Erreur inconnue';
        notifyListeners();
    }
  }

  /// Journal: how many covers the catalog has, with one sample, to
  /// diagnose empty cards.
  void _logImages() {
    final withImg = games.where((g) => g.imageUrl.isNotEmpty || g.landscapeUrl.isNotEmpty).toList();
    final sample = withImg.isNotEmpty ? withImg.first.imageUrl : '';
    var keys = '';
    if (withImg.isEmpty && games.isNotEmpty) keys = ' · champs : ${games.first.json.keys.take(30).join(', ')}';
    _state.logs.add(LogLine(3, 'PS Cloud : ${games.length} jeux, ${withImg.length} avec jaquette'
        '${sample.isEmpty ? '' : ' (ex. $sample)'}$keys'));
  }

  int _imageErrors = 0;

  /// Journal: the first cover that fails to load.
  void imageFailed(String url, Object error) {
    if (_imageErrors++ >= 2) return;
    _state.logs.add(LogLine(2, 'PS Cloud : jaquette non chargée $url ($error)'));
  }

  List<CloudGame> filtered(CloudFilter f, String query) {
    final q = query.trim().toLowerCase();
    return games.where((g) {
      if (q.isNotEmpty && !g.name.toLowerCase().contains(q)) return false;
      return switch (f) {
        CloudFilter.all => g.playable,
        CloudFilter.ps5 => g.playable && g.platform == 'ps5',
        CloudFilter.ps4 => g.playable && g.platform == 'ps4',
        CloudFilter.ps3 => g.playable && g.platform == 'ps3',
        CloudFilter.owned => g.owned,
      };
    }).toList();
  }

  /// Store country for the stream allocation ("fr-FR" -> "FR").
  String get storeCountry {
    final l = settledLocale.isNotEmpty ? settledLocale : _locale;
    final parts = l.split('-');
    return parts.length > 1 ? parts[1].toUpperCase() : 'US';
  }

  String get language => settledLocale.isNotEmpty ? settledLocale : _locale;
}
