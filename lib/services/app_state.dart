// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter/services.dart';
import 'package:playbridge_core/playbridge_core.dart';
import 'package:home_widget/home_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/console.dart';
import '../models/settings.dart';
import '../ui/glass.dart';
import 'game_art.dart';
import 'psn_auth.dart';
import 'tls_chain.dart';
import '../util/bytes.dart';

class _SeenHost {
  _SeenHost(this.host) : lastSeen = DateTime.now();
  DiscoveredHost host;
  DateTime lastSeen;
}

/// Global application state: paired consoles, settings, discovery, logs.
class AppState extends ChangeNotifier {
  AppState._();

  static final AppState instance = AppState._();

  static const _kConsoles = 'consoles_v1';
  static const _kSettings = 'settings_v1';
  static const _kPsn = 'psn_v1';
  static const _kPsnApp = 'psn_app_v1';
  static const _kPsnNpsso = 'psn_npsso_v1';
  static const _kPsnDuid = 'psn_duid_v1';
  static const _kData = 'data_usage_v1';
  static const _kRecent = 'recent_games_v1';
  static const _kCloudPlayed = 'cloud_played_v1';

  final core = PulseStreamCore.instance;
  late SharedPreferences _prefs;

  final List<RegisteredConsole> consoles = [];
  AppSettings settings = AppSettings();
  String? initError;

  /// PSN session (null when signed out).
  PsnTokens? psnTokens;

  /// PlayStation App session: game list / last played game.
  PsnTokens? psnAppTokens;
  bool get psnSignedIn => psnTokens != null && settings.psnAccountId.isNotEmpty;

  final Map<String, _SeenHost> _seen = {};
  final List<LogLine> logs = [];
  Timer? _pruneTimer;
  final Map<String, DateTime> _lastLogged = {};
  StreamSubscription<List<DiscoveredHost>>? _discoverySub;
  StreamSubscription<LogLine>? _logSub;
  bool _discovering = false;

  bool get isMobile => Platform.isAndroid || Platform.isIOS;

  /// Auto mode: on-screen controls on phones/tablets, unless a real
  /// controller is connected.
  bool get touchControlsEnabled => settings.touchControls ?? (isMobile && gamepads.isEmpty);

  // --------------------------------------------------------------- gamepads

  /// Connected physical controllers (id -> name).
  final Map<String, String> gamepads = {};
  Timer? _padPoll;
  StreamSubscription<SessionEvent>? _padSub;

  /// Last connection change, for the "Manette connectée" notification.
  final _padEvents = StreamController<(bool connected, String name)>.broadcast();
  Stream<(bool connected, String name)> get gamepadEvents => _padEvents.stream;

  void _startGamepadWatch() {
    // Desktop: SDL reports controllers through session events.
    _padSub = core.sessionEvents.where((e) => e.type == 'gamepad').listen((e) {
      final id = '${e.get<int>('id')}';
      final name = e.get<String>('name') ?? 'Manette';
      if (e.get<bool>('connected') ?? false) {
        gamepads[id] = name;
      } else {
        gamepads.remove(id);
      }
      _padEvents.add((e.get<bool>('connected') ?? false, name));
      notifyListeners();
    });
    // Phones: poll the connected pads (cheap) to follow Bluetooth pads.
    if (Platform.isAndroid || Platform.isIOS) {
      Future<void> poll() async {
        final names = await core.connectedGamepads();
        final before = gamepads.values.toSet();
        final now = names.toSet();
        if (before.length == now.length && before.containsAll(now)) return;
        for (final n in now.difference(before)) {
          _padEvents.add((true, n));
        }
        for (final n in before.difference(now)) {
          _padEvents.add((false, n));
        }
        gamepads
          ..clear()
          ..addEntries(names.asMap().entries.map((e) => MapEntry('${e.key}', e.value)));
        notifyListeners();
      }

      poll();
      _padPoll = Timer.periodic(const Duration(seconds: 2), (_) => poll());
    }
  }

  AppLifecycleListener? _life;

  Future<void> load() async {
    // iOS widget via the local server (Sideloadly): refresh it as the user
    // leaves the app, while the app can still answer (kept awake ~25 s)
    if (Platform.isIOS) {
      _life ??= AppLifecycleListener(
        onHide: () => HomeWidget.updateWidget(iOSName: 'PulseStreamWidget').catchError((_) => false),
      );
    }
    _prefs = await SharedPreferences.getInstance();
    try {
      recentGames = (jsonDecode(_prefs.getString(_kRecent) ?? '[]') as List)
          .map((e) => GameInfo.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {}
    final raw = _prefs.getString(_kConsoles);
    if (raw != null) {
      try {
        consoles
          ..clear()
          ..addAll((jsonDecode(raw) as List).map((e) => RegisteredConsole.fromJson(e as Map<String, dynamic>)));
      } catch (_) {}
    }
    final rawSettings = _prefs.getString(_kSettings);
    if (rawSettings != null) {
      try {
        settings = AppSettings.fromJson(jsonDecode(rawSettings) as Map<String, dynamic>);
      } catch (_) {}
    }
    // Windows / Linux: the window icon is set at each start (phones keep it)
    if (Platform.isWindows || Platform.isLinux || settings.legacyIcon) core.setAppIcon(settings.appIcon);

    if (isMobile) G.lite = !settings.fullEffects;
    G.background.value = settings.homeStyle;

    final rawPsn = _prefs.getString(_kPsn);
    if (rawPsn != null) {
      try {
        final j = jsonDecode(rawPsn) as Map<String, dynamic>;
        psnTokens = PsnTokens(j['access'] as String, j['refresh'] as String, DateTime.parse(j['expires'] as String));
      } catch (_) {}
    }
    final rawApp = _prefs.getString(_kPsnApp);
    if (rawApp != null) {
      try {
        final j = jsonDecode(rawApp) as Map<String, dynamic>;
        psnAppTokens = PsnTokens(j['access'] as String, j['refresh'] as String, DateTime.parse(j['expires'] as String));
      } catch (_) {}
    }

    try {
      core.init(verbose: settings.verboseLogs);
    } catch (e) {
      initError = e.toString();
    }
    // artwork of the last games (public catalog, no sign-in needed)
    for (final c in consoles) {
      _resolveArt(c);
    }
    if (core.isReady) {
      if (isMobile) {
        await _installCaBundle();
        unawaited(repairPsnChain());
      }
      _startGamepadWatch();
      // Phones: controllers are read by the app all the time (menu navigation).
      if (isMobile) unawaited(core.setGamepadCapture(true).catchError((_) {}));
      _logSub = core.logs.listen((l) {
        // The same error repeated every second (e.g. local discovery without
        // network access) would bury everything else: once a minute is enough.
        final seen = _lastLogged[l.message];
        if (seen != null && l.time.difference(seen) < const Duration(minutes: 1)) return;
        if (_lastLogged.length > 200) _lastLogged.clear();
        _lastLogged[l.message] = l.time;
        logs.add(l);
        if (logs.length > 1000) logs.removeRange(0, logs.length - 1000);
      });
      core.setVolume(settings.volume);
      core.setRumbleEnabled(settings.rumble);
      core.setTriggersEnabled(settings.triggers);
      core.phoneHaptics = settings.phoneHaptics;
      core.setSwapConfirm(settings.swapConfirm);
      _applyRemap();
    }
    notifyListeners();
  }

  /// libcurl (PSN requests in the native core) has no usable system CA store
  /// on Android / iOS: give it the Mozilla bundle shipped with the app.
  Future<void> _installCaBundle() async {
    try {
      final data = await rootBundle.load('assets/certs/cacert.pem');
      final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}pulsestream_cacert.pem');
      final out = BytesBuilder(copy: false)..add(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      if (Platform.isAndroid) {
        // Add the phone's own root certificates: the engine then trusts what
        // Android trusts (some Sony servers use roots no longer in the bundle).
        for (final dir in ['/apex/com.android.conscrypt/cacerts', '/system/etc/security/cacerts']) {
          try {
            final d = Directory(dir);
            if (!d.existsSync()) continue;
            for (final f in d.listSync().whereType<File>()) {
              final String text;
              try {
                text = f.readAsStringSync();
              } catch (_) {
                continue;
              }
              final start = text.indexOf('-----BEGIN CERTIFICATE-----');
              final end = text.indexOf('-----END CERTIFICATE-----');
              if (start < 0 || end < start) continue;
              out.add(utf8.encode('\n${text.substring(start, end + 25)}\n'));
            }
            break; // the APEX store replaces the system one when present
          } catch (_) {}
        }
      }
      final extra = _prefs.getString(_kPsnChain) ?? '';
      if (extra.isNotEmpty) out.add(utf8.encode('\n$extra\n'));
      _caBase = out.toBytes();
      await file.writeAsBytes(out.takeBytes(), flush: true);
      core.setCaFile(file.path);
    } catch (e) {
      debugPrint('CA bundle: $e');
    }
  }

  static const _kPsnChain = 'psn_chain_pem';
  List<int>? _caBase;
  int _caGen = 0;

  /// Some Sony servers (Remote Play push server) don't send their
  /// intermediate certificate. Windows fetches it by itself; OpenSSL on
  /// phones doesn't, so the connection fails ("SSL peer certificate … was
  /// not OK"). Fetch it from the address written in the server certificate
  /// (Authority Information Access) and add it to the engine's trust file.
  Future<void> repairPsnChain() async {
    if (!(Platform.isAndroid || Platform.isIOS) || _caBase == null) return;
    const hosts = ['mobile-pushcl.np.communication.playstation.net', 'web.np.playstation.com'];
    final known = _prefs.getString(_kPsnChain) ?? '';
    final pems = <String>[];
    for (final host in hosts) {
      try {
        X509Certificate? leaf;
        var trusted = true;
        // Checked against the engine's own trust file only (not the phone's
        // store, which may know the intermediate when curl doesn't).
        final sock = await SecureSocket.connect(host, 443, context: _engineContext(), timeout: const Duration(seconds: 6), onBadCertificate: (c) {
          leaf = c;
          trusted = false;
          return true;
        });
        leaf ??= sock.peerCertificate;
        sock.destroy();
        if (leaf == null) {
          logs.add(LogLine(3, 'Certificats : $host sans certificat'));
          continue;
        }
        // Even when this connection was trusted, fetch the intermediate: Sony's
        // servers don't all send the same chain (one may include the
        // intermediate, the next one not), so the engine can fail just after.
        logs.add(LogLine(trusted ? 3 : 2, 'Certificats : $host ${trusted ? 'reconnu' : 'non reconnu (émetteur ${leaf!.issuer})'}'));
        // The chain the servers send (several tries: they don't all send it).
        // Self-signed roots are never added: only the phone's roots are trusted.
        var haveInter = false;
        for (var attempt = 0; attempt < 4 && !haveInter; attempt++) {
          try {
            final chain = await fetchTlsChain(host);
            for (final der in chain.skip(1)) {
              if (_selfSigned(der)) continue;
              haveInter = true;
              final pem = _derToPem(der);
              if (known.contains(pem.split('\n')[1]) || pems.contains(pem)) continue;
              pems.add(pem);
              logs.add(LogLine(3, 'Certificats : intermédiaire de $host ajouté (chaîne du serveur)'));
            }
          } catch (_) {}
        }
        if (haveInter) continue;
        // Otherwise follow the address written in the certificate (intermediate,
        // then its own issuer…).
        var der = leaf!.der as List<int>;
        for (var hop = 0; hop < 3; hop++) {
          final url = _aiaIssuerUrl(der);
          if (url == null) {
            logs.add(LogLine(2, 'Certificats : pas d\'adresse d\'émetteur dans le certificat ($host)'));
            break;
          }
          final got = await _download(url);
          if (got == null) {
            logs.add(LogLine(2, 'Certificats : téléchargement impossible $url'));
            break;
          }
          if (got.length > 10 && utf8.decode(got.sublist(0, 10), allowMalformed: true).startsWith('-----BEGIN')) {
            der = base64.decode(utf8.decode(got).split('-----')[2].replaceAll(RegExp(r'\s'), ''));
          } else {
            der = got;
          }
          if (der.isEmpty || der[0] != 0x30) {
            logs.add(LogLine(2, 'Certificats : format non reconnu $url'));
            break;
          }
          if (_selfSigned(der)) break;
          final pem = _derToPem(der);
          if (known.contains(pem.split('\n')[1]) || pems.contains(pem)) continue;
          pems.add(pem);
          logs.add(LogLine(3, 'Certificats : intermédiaire de $host ajouté ($url)'));
        }
      } catch (e) {
        logs.add(LogLine(2, 'Certificats ($host) : $e'));
      }
    }
    if (pems.isEmpty) return;
    final all = [known, ...pems].where((e) => e.isNotEmpty).join('\n');
    await _prefs.setString(_kPsnChain, all);
    // new file name: curl may cache the trust store per file
    final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}pulsestream_cacert_${++_caGen}.pem');
    await file.writeAsBytes([..._caBase!, ...utf8.encode('\n${pems.join('\n')}\n')], flush: true);
    _caBase = await file.readAsBytes();
    core.setCaFile(file.path);
  }

  SecurityContext? _engineContext({bool withSystem = false}) {
    final base = _caBase;
    if (base == null) return withSystem ? null : SecurityContext(withTrustedRoots: false);
    try {
      return SecurityContext(withTrustedRoots: withSystem)..setTrustedCertificatesBytes(base);
    } catch (e) {
      logs.add(LogLine(2, 'Certificats : fichier illisible ($e)'));
      return withSystem ? null : SecurityContext(withTrustedRoots: false);
    }
  }

  static Future<List<int>?> _download(String url) async {
    final candidates = [if (url.startsWith('http://')) url.replaceFirst('http://', 'https://'), url];
    for (final u in candidates) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
      try {
        final res = await (await client.getUrl(Uri.parse(u))).close().timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) continue;
        final b = BytesBuilder(copy: false);
        await for (final c in res) {
          b.add(c);
        }
        return b.takeBytes();
      } catch (_) {
        // next candidate
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }

  /// Same subject and issuer: a root certificate (compares the two DER names).
  static bool _selfSigned(List<int> der) {
    try {
      // Certificate > TBSCertificate > [version] serial sigAlg issuer validity subject
      int len(int at, void Function(int start, int end) f) {
        var l = der[at + 1];
        var h = 2;
        if (l & 0x80 != 0) {
          final n = l & 0x7f;
          l = 0;
          for (var i = 0; i < n; i++) {
            l = (l << 8) | der[at + 2 + i];
          }
          h += n;
        }
        f(at + h, at + h + l);
        return at + h + l;
      }
      var tbs = 0;
      len(0, (st, _) => tbs = st);
      var p = 0;
      len(tbs, (st, _) => p = st);
      if (der[p] == 0xA0) p = len(p, (_, __) {});
      p = len(p, (_, __) {}); // serial
      p = len(p, (_, __) {}); // signature algorithm
      final issuerStart = p;
      p = len(p, (_, __) {});
      final issuer = der.sublist(issuerStart, p);
      p = len(p, (_, __) {}); // validity
      final subjectStart = p;
      p = len(p, (_, __) {});
      final subject = der.sublist(subjectStart, p);
      if (issuer.length != subject.length) return false;
      for (var i = 0; i < issuer.length; i++) {
        if (issuer[i] != subject[i]) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// "CA Issuers" URL (OID 1.3.6.1.5.5.7.48.2) of a DER certificate.
  static String? _aiaIssuerUrl(List<int> der) {
    const oid = [0x06, 0x08, 0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x30, 0x02];
    outer:
    for (var i = 0; i + oid.length + 2 < der.length; i++) {
      for (var j = 0; j < oid.length; j++) {
        if (der[i + j] != oid[j]) continue outer;
      }
      var k = i + oid.length;
      if (der[k] != 0x86) continue; // [6] uniformResourceIdentifier
      var len = der[k + 1];
      k += 2;
      if (len & 0x80 != 0) {
        final n = len & 0x7f;
        len = 0;
        for (var m = 0; m < n; m++) {
          len = (len << 8) | der[k + m];
        }
        k += n;
      }
      if (k + len > der.length) return null;
      return String.fromCharCodes(der.sublist(k, k + len));
    }
    return null;
  }

  static String _derToPem(List<int> der) {
    // a PKCS#7 (.p7c) answer would need unpacking: only plain DER/PEM here
    final asText = String.fromCharCodes(der);
    if (asText.contains('-----BEGIN CERTIFICATE-----')) return asText.trim();
    final b64 = base64.encode(der);
    final lines = [for (var i = 0; i < b64.length; i += 64) b64.substring(i, math.min(i + 64, b64.length))];
    return '-----BEGIN CERTIFICATE-----\n${lines.join('\n')}\n-----END CERTIFICATE-----';
  }

  void _applyRemap() {
    final flags = settings.stickFlags | (settings.comboShortcuts ? PBStick.comboShortcuts : 0);
    core.setRemap(settings.remap, stickFlags: flags);
  }

  // ------------------------------------------------------------- persistence

  Future<void> saveConsoles() async {
    await _prefs.setString(_kConsoles, jsonEncode(consoles.map((c) => c.toJson()).toList()));
    notifyListeners();
    updateHomeWidget();
  }

  // ------------------------------------------------------------ home widget

  String? _widgetSig;

  /// iPhone home-screen widget: console, last game, play time, key art
  /// (shared through the app group, read by the PulseStreamWidget extension).
  Future<void> updateHomeWidget() async {
    if (!Platform.isIOS) return;
    final mac = settings.lastConsoleMac;
    final c = consoles.where((e) => e.mac == mac).firstOrNull ?? consoles.firstOrNull;
    final own = c?.lastGame;
    // Same picture as the app: a game with key art first (a console's last
    // game known only by its id must not hide the account's game).
    bool art(GameInfo? x) => (x?.bestImage ?? '').startsWith('http');
    final g = [own, accountLastGame, heroGame, ...recentGames].firstWhere(art, orElse: () => null) ??
        own ?? accountLastGame ?? recentGames.firstOrNull;
    final minutes = playMinutesFor(g);
    final hours = minutes == null || minutes <= 0
        ? ''
        : (minutes >= 60 ? '${minutes ~/ 60} h de jeu' : '$minutes min de jeu');
    var image = g?.bestImage ?? '';
    if (!image.startsWith('http')) image = '';
    final data = {
      'console': c?.nickname ?? 'PlayStation',
      'game': g?.name ?? '',
      'hours': hours,
      'image': image,
      'logo': (g?.logoUrl ?? '').startsWith('http') ? g!.logoUrl! : '',
    };
    final sig = jsonEncode(data);
    if (sig == _widgetSig) return;
    _widgetSig = sig;
    try {
      final report = await core.widgetSave(data);
      logs.add(LogLine(report != null && report.contains('OK') ? 3 : 1, 'Widget : $report'));
      final group = await core.appGroupId() ?? 'group.com.pulsestream.app';
      await HomeWidget.setAppGroupId(group);
      await HomeWidget.updateWidget(iOSName: 'PulseStreamWidget');
    } catch (e) {
      logs.add(LogLine(1, 'Widget : $e'));
    }
  }

  Future<void> saveSettings() async {
    await _prefs.setString(_kSettings, jsonEncode(settings.toJson()));
    if (core.isReady) {
      core.setVolume(settings.volume);
      core.setRumbleEnabled(settings.rumble);
      core.setTriggersEnabled(settings.triggers);
      core.phoneHaptics = settings.phoneHaptics;
      core.setVerboseLogs(settings.verboseLogs);
      core.setSwapConfirm(settings.swapConfirm);
      _applyRemap();
    }
    notifyListeners();
  }

  Future<void> addConsole(RegisteredConsole c) async {
    consoles.removeWhere((e) => e.mac.toLowerCase() == c.mac.toLowerCase());
    consoles.add(c);
    await saveConsoles();
    _syncManualProbes();
  }

  Future<void> removeConsole(RegisteredConsole c) async {
    consoles.remove(c);
    await saveConsoles();
    _syncManualProbes();
  }

  // --------------------------------------------------------------------- PSN

  Future<void> psnSignIn(PsnAccount a) async {
    settings.psnAccountId = a.accountIdBase64;
    settings.psnOnlineId = a.onlineId;
    await _savePsn(PsnTokens(a.accessToken, a.refreshToken, a.expiresAt));
    await saveSettings();
  }

  /// Called with the NPSSO cookie right after signing in.
  Future<void> psnAttachNpsso(String npsso) async {
    try {
      await _prefs.setString(_kPsnNpsso, npsso); // PS Cloud signs in with it
      await _saveApp(await PsnAuth.appTokensFromNpsso(npsso));
      await _refreshAccountGame();
    } catch (_) {}
  }

  /// NPSSO cookie of the PSN session (PS Cloud), null for accounts signed
  /// in before it was kept.
  String? get psnNpsso {
    final v = _prefs.getString(_kPsnNpsso);
    return v == null || v.isEmpty ? null : v;
  }

  Future<void> _saveApp(PsnTokens t) async {
    psnAppTokens = t;
    await _prefs.setString(
      _kPsnApp,
      jsonEncode({'access': t.accessToken, 'refresh': t.refreshToken, 'expires': t.expiresAt.toIso8601String()}),
    );
  }

  Future<String?> _psnAppAccessToken() async {
    final t = psnAppTokens;
    if (t == null) return null;
    if (DateTime.now().isBefore(t.expiresAt)) return t.accessToken;
    final fresh = await PsnAuth.refreshApp(t.refreshToken);
    await _saveApp(fresh);
    return fresh.accessToken;
  }

  /// Stable identifier of this device, generated once and kept. Sent as
  /// `duid=` on the PSN sign-in URL so Sony binds the token to the device;
  /// the Remote Play push server refuses a token without it (HTTP 403).
  String get psnClientDuid {
    var d = _prefs.getString(_kPsnDuid);
    if (d == null || d.isEmpty) {
      d = PsnAuth.generateDuid();
      _prefs.setString(_kPsnDuid, d);
    }
    return d;
  }

  Future<void> psnSignOut() async {
    psnAppTokens = null;
    await _prefs.remove(_kPsnApp);
    await _prefs.remove(_kPsnNpsso);
    psnTokens = null;
    psnDevices = [];
    settings.psnOnlineId = null;
    await _prefs.remove(_kPsn);
    await saveSettings();
  }

  Future<void> _savePsn(PsnTokens t) async {
    psnTokens = t;
    await _prefs.setString(
      _kPsn,
      jsonEncode({'access': t.accessToken, 'refresh': t.refreshToken, 'expires': t.expiresAt.toIso8601String()}),
    );
  }

  /// Writes Sony's own answer to the push channel into the journal.
  Future<void> psnDiagnose() async {
    try {
      final token = await psnAccessToken();
      for (final line in await PsnAuth.diagnosePush(token)) {
        logs.add(LogLine(line.contains(' 200 ') || line.contains(' 101 ') || line.contains('valide') ? 3 : 1, line));
      }
    } catch (e) {
      logs.add(LogLine(1, 'Diagnostic PSN : $e'));
    }
    notifyListeners();
  }

  /// A valid access token, refreshed when needed. Throws [PsnAuthException].
  Future<String> psnAccessToken({bool force = false}) async {
    final t = psnTokens;
    if (t == null) throw PsnAuthException('Connectez-vous à PlayStation Network.');
    if (!force && DateTime.now().isBefore(t.expiresAt)) return t.accessToken;
    final fresh = await PsnAuth.refresh(t.refreshToken);
    await _savePsn(fresh);
    return fresh.accessToken;
  }

  // ------------------------------------------------------- PSN console list

  List<PsnDevice> psnDevices = [];
  String? psnDevicesError;
  bool psnDevicesLoading = false;
  StreamSubscription<PsnDeviceList>? _psnSub;

  Future<void> refreshPsnDevices() async {
    if (!core.isReady || !psnSignedIn || psnDevicesLoading) return;
    psnDevicesLoading = true;
    psnDevicesError = null;
    notifyListeners();
    _psnSub ??= core.psnDevices.listen((list) {
      psnDevicesLoading = false;
      if (list.error != null && psnDevices.isNotEmpty) {
        notifyListeners();
        return; // keep the list already fetched
      }
      psnDevices = list.devices;
      _linkConsolesToPsn();
      psnDevicesError = list.error == null ? null : 'Impossible de récupérer vos consoles (${list.error}).';
      notifyListeners();
    });
    _refreshAccountGame();
    for (final c in consoles) {
      _resolveArt(c);
    }
    try {
      final token = await psnAccessToken();
      await repairPsnChain().timeout(const Duration(seconds: 12), onTimeout: () {});
      // Fetched by Dart first (system certificates, longer timeout, retries:
      // the native request gives up after 5 s, too short on mobile data),
      // the native core only as a fallback.
      final list = await _fetchPsnDevices(token);
      if (list != null) {
        psnDevicesLoading = false;
        psnDevices = list;
        psnDevicesError = null;
        _linkConsolesToPsn();
        notifyListeners();
        return;
      }
      core.listPsnDevices(token);
    } catch (e) {
      psnDevicesLoading = false;
      psnDevicesError = e.toString();
      notifyListeners();
    }
  }

  /// Wakes a PS5 from rest mode through PSN, without starting a game (the
  /// cloud command the official app sends; idea from chiaki-lg): a Remote
  /// Play session is opened on PSN and the console told to join it.
  Future<bool> wakeViaPsn(String duid) async {
    final id = parsePsnAccountId(settings.psnAccountId);
    if (id == null || duid.isEmpty) return false;
    var account = BigInt.zero;
    for (var i = 7; i >= 0; i--) {
      account = (account << 8) | BigInt.from(id[i]);
    }
    String nonce() {
      final r = math.Random.secure();
      return base64.encode(List<int>.generate(16, (_) => r.nextInt(256)));
    }
    final client = HttpClient(context: _engineContext(withSystem: true))..connectionTimeout = const Duration(seconds: 10);
    try {
      final token = await psnAccessToken();
      Future<(int, String)> post(String url, Object body) async {
        final req = await client.postUrl(Uri.parse(url));
        req.headers.set('Authorization', 'Bearer $token');
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
        final res = await req.close().timeout(const Duration(seconds: 15));
        return (res.statusCode, await res.transform(utf8.decoder).join());
      }

      final r = math.Random.secure();
      String hex(int n) => List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
      final push = '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
      final (code1, body1) = await post('https://web.np.playstation.com/api/sessionManager/v1/remotePlaySessions', {
        'remotePlaySessions': [
          {
            'members': [
              {
                'accountId': 'me',
                'deviceUniqueId': 'me',
                'platform': 'me',
                'pushContexts': [
                  {'pushContextId': push},
                ],
              },
            ],
          },
        ],
      });
      if (code1 < 200 || code1 >= 300) {
        logs.add(LogLine(2, 'Réveil PSN : session HTTP $code1'));
        return false;
      }
      final sessionId =
          (((jsonDecode(body1) as Map)['remotePlaySessions'] as List).first as Map)['sessionId'] as String;
      final initial = jsonEncode({
        'accountId': account.toInt(),
        'roomId': 0,
        'sessionId': sessionId,
        'clientType': 'Windows',
        'data1': nonce(),
        'data2': nonce(),
      });
      final (code2, _) = await post('https://web.np.playstation.com/api/cloudAssistedNavigation/v2/users/me/commands', {
        'commandDetail': {
          'commandType': 'remotePlay',
          'duid': duid,
          'messageDestination': 'SQS',
          'parameters': {'initialParams': initial},
          'platform': 'PS5',
        },
      });
      logs.add(LogLine(code2 >= 200 && code2 < 300 ? 3 : 2, 'Réveil PSN : commande HTTP $code2'));
      // leave the PSN session: the console just wakes up
      try {
        final del = await client.deleteUrl(
            Uri.parse('https://web.np.playstation.com/api/sessionManager/v1/remotePlaySessions/$sessionId/members/me'));
        del.headers.set('Authorization', 'Bearer $token');
        await (await del.close()).drain<void>();
      } catch (_) {}
      return code2 >= 200 && code2 < 300;
    } catch (e) {
      logs.add(LogLine(2, 'Réveil PSN : $e'));
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<PsnDevice>?> _fetchPsnDevices(String token) async {
    const url = 'https://web.np.playstation.com/api/cloudAssistedNavigation/v2/users/me/clients'
        '?platform=PS5&includeFields=device&limit=10&offset=0';
    for (var attempt = 0; attempt < 3; attempt++) {
      final client = HttpClient(context: _engineContext(withSystem: true))..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set('Authorization', 'Bearer $token');
        req.headers.set('Accept-Language', 'jp');
        final res = await req.close().timeout(const Duration(seconds: 15));
        final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) {
          logs.add(LogLine(2, 'Consoles PSN : HTTP ${res.statusCode}'));
          if (res.statusCode == 401 || res.statusCode == 403) return null;
          continue;
        }
        final clients = (jsonDecode(body) as Map<String, dynamic>)['clients'] as List? ?? const [];
        logs.add(LogLine(3, 'Consoles PSN : ${clients.length} trouvée(s)'));
        return [
          for (final c in clients.whereType<Map>())
            PsnDevice.fromJson({
              'name': (c['device'] as Map?)?['name'] as String? ?? 'PlayStation',
              'duid': c['duid'] as String? ?? '',
              'ps5': true,
              'remoteplay': ((c['device'] as Map?)?['enabledFeatures'] as List? ?? const []).contains('remotePlay'),
            }),
        ];
      } catch (e) {
        logs.add(LogLine(2, 'Consoles PSN, essai ${attempt + 1} : $e'));
        await Future.delayed(Duration(seconds: 1 + attempt * 2));
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }

  /// Last game played on the PSN account (shown when nothing else is known).
  GameInfo? accountLastGame;

  static String _gameKey(String name) => name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Remembers a PS Cloud launch, so the console card keeps showing the
  /// last game played on the console itself.
  Future<void> markCloudPlayed(String name) async {
    final m = _cloudPlayed()..[_gameKey(name)] = DateTime.now().millisecondsSinceEpoch;
    await _prefs.setString(_kCloudPlayed, jsonEncode(m));
    if (accountLastGame != null && playedInCloud(accountLastGame!)) {
      accountLastGame = recentGames.where((r) => !playedInCloud(r)).firstOrNull ?? accountLastGame;
      notifyListeners();
    }
  }

  Map<String, int> _cloudPlayed() {
    try {
      return (jsonDecode(_prefs.getString(_kCloudPlayed) ?? '{}') as Map).cast<String, int>();
    } catch (_) {
      return {};
    }
  }

  /// True when this PSN "last played" entry comes from a PS Cloud session
  /// started here (same game, played since then).
  bool playedInCloud(GameInfo g) {
    final t = _cloudPlayed()[_gameKey(g.name)];
    if (t == null) return false;
    final at = g.playedAt;
    final start = DateTime.fromMillisecondsSinceEpoch(t);
    return at == null || (at.isAfter(start.subtract(const Duration(minutes: 10))) &&
        at.isBefore(start.add(const Duration(hours: 6))));
  }

  Future<void> _resolveArt(RegisteredConsole c) async {
    final g = c.lastGame;
    if (g == null || g.bestImage != null) return;
    final art = await GameArt.lookup(g.titleId, name: g.name);
    if (art == null || c.lastGame?.titleId != g.titleId) return;
    c.lastGame = art.copyWith(name: g.name.isNotEmpty ? g.name : null, playedAt: g.playedAt);
    await saveConsoles();
  }

  /// Recently played games of the PSN account (home screen grid).
  List<GameInfo> recentGames = [];

  /// Play time on the account for [g] (from the PSN game list), minutes.
  int? playMinutesFor(GameInfo? g) {
    if (g == null) return null;
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    for (final r in [accountLastGame, ...recentGames].whereType<GameInfo>()) {
      if (r.playMinutes == null) continue;
      if ((r.titleId.isNotEmpty && r.titleId == g.titleId) || (g.name.isNotEmpty && norm(r.name) == norm(g.name))) {
        return r.playMinutes;
      }
    }
    return g.playMinutes;
  }

  Future<void> _refreshAccountGame() async {
    try {
      final token = await _psnAppAccessToken();
      if (token == null) return;
      try {
        final recent = await GameArt.recentOnAccount(token);
        if (recent.isNotEmpty) {
          recentGames = recent;
          await _prefs.setString(_kRecent, jsonEncode(recent.map((g) => g.toJson()).toList()));
          notifyListeners();
        }
      } catch (_) {}
      var g = await GameArt.lastPlayedOnAccount(token);
      // a game played in PS Cloud is not the console's last game
      if (g != null && playedInCloud(g)) {
        g = recentGames.where((r) => !playedInCloud(r)).firstOrNull ?? g;
      }
      if (g != null) {
        accountLastGame = g;
        notifyListeners();
      }
      updateHomeWidget();
    } catch (_) {}
  }

  /// Game picked in "Joués récemment": backdrop until the app restarts.
  GameInfo? _picked;
  GameInfo? get pickedGame => _picked;
  set pickedGame(GameInfo? g) {
    _picked = g;
    notifyListeners();
  }

  /// Most recent game across consoles and the PSN account: home backdrop.
  GameInfo? get heroGame {
    if (_picked?.bestImage != null) return _picked;
    final games =
        [
            ...consoles.map((c) => c.lastGame),
            accountLastGame,
          ].whereType<GameInfo>().where((g) => g.bestImage != null).toList()
          ..sort((a, b) => (b.playedAt ?? DateTime(2000)).compareTo(a.playedAt ?? DateTime(2000)));
    return games.firstOrNull;
  }

  // ------------------------------------------------------------ data usage

  /// Data used by Remote Play this month (estimate): [mobile, other] bytes.
  String get _month => DateTime.now().toIso8601String().substring(0, 7);

  ({double mobile, double other}) get dataUsageThisMonth {
    try {
      final j = jsonDecode(_prefs.getString(_kData) ?? '{}') as Map<String, dynamic>;
      if (j['month'] != _month) return (mobile: 0, other: 0);
      return (mobile: (j['mobile'] as num? ?? 0).toDouble(), other: (j['other'] as num? ?? 0).toDouble());
    } catch (_) {
      return (mobile: 0, other: 0);
    }
  }

  /// Bytes used by the last session, shown once back on the home screen.
  double? lastSessionData;
  bool lastSessionMobile = false;

  void addDataUsage(double bytes, {required bool mobile}) {
    if (bytes <= 0) return;
    final u = dataUsageThisMonth;
    _prefs.setString(
      _kData,
      jsonEncode({
        'month': _month,
        'mobile': u.mobile + (mobile ? bytes : 0),
        'other': u.other + (mobile ? 0 : bytes),
      }),
    );
    notifyListeners();
  }

  void resetDataUsage() {
    _prefs.remove(_kData);
    notifyListeners();
  }

  /// A console paired on the home network (PIN) does not know its PSN id:
  /// without it, away from home (4G/5G) the app would keep trying the home
  /// address. Link it to the account console with the same name.
  void _linkConsolesToPsn() {
    var changed = false;
    for (final c in consoles) {
      if (c.duidHex != null && c.duidHex!.isNotEmpty) continue;
      final matches = psnDevices
          .where((d) => d.ps5 == c.ps5 && d.name.trim().toLowerCase() == c.nickname.trim().toLowerCase())
          .where((d) => !consoles.any((o) => o.duidHex?.toLowerCase() == d.duidHex.toLowerCase()))
          .toList();
      if (matches.length != 1) continue;
      c.duidHex = matches.single.duidHex;
      changed = true;
    }
    if (changed) saveConsoles();
  }

  /// PSN consoles that are not paired with this device yet.
  List<PsnDevice> get unpairedPsnDevices => psnDevices
      .where((d) => !consoles.any((c) => c.duidHex != null && c.duidHex!.toLowerCase() == d.duidHex.toLowerCase()))
      .toList();

  /// Keys received from an automatic registration during a PSN session.
  Future<void> saveAutoRegistration(Map<String, dynamic> j, {String? duidHex, required String fallbackName}) async {
    final mac = j['mac'] as String? ?? '';
    if (mac.isEmpty) return;
    final existing = consoles.where((c) => c.mac.toLowerCase() == mac.toLowerCase()).firstOrNull;
    final name = (j['nickname'] as String?)?.isNotEmpty == true ? j['nickname'] as String : fallbackName;
    final c = RegisteredConsole(
      mac: mac,
      nickname: existing?.nickname ?? name,
      host: existing?.host ?? '',
      ps5: j['ps5'] as bool? ?? true,
      target: j['target'] as int? ?? 0,
      registKeyHex: j['regist_key'] as String? ?? '',
      morningHex: j['morning'] as String? ?? '',
      manualHost: existing?.manualHost ?? false,
      duidHex: duidHex ?? existing?.duidHex,
    );
    await addConsole(c);
  }

  // --------------------------------------------------------------- discovery

  void startDiscovery() {
    if (!core.isReady || _discovering) return;
    _discovering = true;
    _discoverySub = core.discovery.listen(_onDiscovery);
    try {
      core.startDiscovery();
    } catch (_) {}
    _syncManualProbes();
    _pruneTimer = Timer.periodic(const Duration(seconds: 2), (_) => _prune());
  }

  void stopDiscovery() {
    if (!_discovering) return;
    _discovering = false;
    _pruneTimer?.cancel();
    _discoverySub?.cancel();
    core.stopDiscovery();
  }

  void _syncManualProbes() {
    if (!_discovering) return;
    core.clearDiscoveryHosts();
    for (final c in consoles.where((c) => c.manualHost && c.host.isNotEmpty)) {
      try {
        core.addDiscoveryHost(c.host);
      } catch (_) {}
    }
  }

  void _onDiscovery(List<DiscoveredHost> hosts) {
    var changed = false;
    for (final h in hosts) {
      final key = (h.hostId.isNotEmpty ? h.hostId : h.address).toLowerCase();
      final prev = _seen[key];
      if (prev == null ||
          prev.host.state != h.state ||
          prev.host.address != h.address ||
          prev.host.runningAppName != h.runningAppName) {
        changed = true;
      }
      if (prev == null) {
        _seen[key] = _SeenHost(h);
      } else {
        prev
          ..host = h
          ..lastSeen = DateTime.now();
      }
      // remember the game running on paired consoles (background artwork)
      final tid = h.runningAppTitleId ?? '';
      if (tid.isNotEmpty) {
        for (final c in consoles.where((c) => c.mac.toLowerCase() == h.hostId.toLowerCase())) {
          if (c.lastGame?.titleId != tid) {
            c.lastGame = GameInfo(titleId: tid, name: h.runningAppName ?? '', playedAt: DateTime.now());
            saveConsoles();
            _resolveArt(c);
          }
        }
      }
      // keep the address of paired consoles up to date (DHCP changes)
      for (final c in consoles) {
        if (!c.manualHost && c.mac.toLowerCase() == h.hostId.toLowerCase() && c.host != h.address) {
          c.host = h.address;
          saveConsoles();
        }
      }
    }
    if (changed) notifyListeners();
  }

  void _prune() {
    final now = DateTime.now();
    final before = _seen.length;
    _seen.removeWhere((_, v) => now.difference(v.lastSeen) > const Duration(seconds: 7));
    if (_seen.length != before) notifyListeners();
  }

  List<DiscoveredHost> get discoveredHosts => _seen.values.map((s) => s.host).toList();

  DiscoveredHost? discoveredFor(RegisteredConsole c) {
    for (final s in _seen.values) {
      if (s.host.hostId.toLowerCase() == c.mac.toLowerCase()) return s.host;
    }
    for (final s in _seen.values) {
      if (s.host.address == c.host) return s.host;
    }
    return null;
  }

  /// Discovered consoles that are not paired yet.
  List<DiscoveredHost> get unpairedHosts =>
      discoveredHosts.where((h) => !consoles.any((c) => c.mac.toLowerCase() == h.hostId.toLowerCase())).toList();

  @override
  void dispose() {
    stopDiscovery();
    _logSub?.cancel();
    _padSub?.cancel();
    _padPoll?.cancel();
    super.dispose();
  }
}
