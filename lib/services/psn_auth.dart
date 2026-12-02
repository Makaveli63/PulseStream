// SPDX-License-Identifier: AGPL-3.0-only
//
// Sign-in with PlayStation Network to obtain the account ID needed for
// pairing (same OAuth flow as the official Remote Play client, chiaki-ng and
// PXPlay). The refresh token is kept to use PSN features (console list,
// Remote Play over the Internet); the password never transits through us.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../util/bytes.dart';

class PsnAccount {
  const PsnAccount({
    required this.accountIdBase64,
    this.onlineId,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });
  final String accountIdBase64;
  final String? onlineId;

  /// Needed for Remote Play over the Internet (PSN) and the console list.
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
}

class PsnTokens {
  const PsnTokens(this.accessToken, this.refreshToken, this.expiresAt);
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
}

class PsnAuthException implements Exception {
  PsnAuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract final class PsnAuth {
  static const _clientId = 'ba495a24-818c-472b-b12d-ff231c1b5745';
  static const _clientSecret = 'mvaiZkRsAsI1IBkY';
  static const redirectUri = 'https://remoteplay.dl.playstation.net/remoteplay/redirect';
  static const _tokenUrl = 'https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token';
  static const _scope =
      'psn:clientapp referenceDataService:countryConfig.read '
      'pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update';

  /// Prefix of a Remote Play client device UID (same as chiaki-ng's
  /// `DUID_PREFIX`), followed by 16 random bytes in hexadecimal.
  static const _duidPrefix = '0000000700410080';

  /// Builds a client device identifier in Sony's format. Passed as `duid=`
  /// on the sign-in URL so the token is bound to this device; without it the
  /// push-notification server rejects the token with HTTP 403.
  static String generateDuid() {
    final r = Random.secure();
    final b = StringBuffer(_duidPrefix);
    for (var i = 0; i < 16; i++) {
      b.write(r.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return b.toString();
  }

  /// [qr]: Sony's "scan with your phone" sign-in page (the one PlayStation
  /// PC games use), shown first with a "sign in manually" fallback.
  /// [duid]: this device's identifier (see [generateDuid]); required for
  /// Remote Play over the Internet.
  static Uri loginUrl({String locale = 'fr_FR', bool qr = false, String? duid}) => Uri.parse(
    'https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize'
    '?service_entity=urn:service-entity:psn&response_type=code&client_id=$_clientId'
    '&redirect_uri=${Uri.encodeQueryComponent(redirectUri)}'
    '&scope=${Uri.encodeQueryComponent(_scope)}'
    '&request_locale=$locale&ui=pr&service_logo=ps&layout_type=popup&smcid=remoteplay'
    '&prompt=always&PlatformPrivacyWs1=minimal'
    '${duid != null && duid.isNotEmpty ? '&duid=$duid' : ''}'
    '${qr ? '&elements_visibility=showPSSignInPC' : ''}',
  );

  /// Extracts the authorisation code from the redirect URL, or null.
  static String? codeFromUrl(String url) {
    final text = url.trim();
    if (!text.startsWith(redirectUri)) return null;
    final code = Uri.tryParse(text)?.queryParameters['code'];
    return (code == null || code.isEmpty) ? null : code;
  }

  static String get _basic => 'Basic ${base64.encode(utf8.encode('$_clientId:$_clientSecret'))}';

  static Future<Map<String, dynamic>> _tokenRequest(HttpClient client, String body) async {
    final req = await client.postUrl(Uri.parse(_tokenUrl));
    req.headers
      ..set(HttpHeaders.authorizationHeader, _basic)
      ..contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    req.write(body);
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      throw PsnAuthException('Connexion refusée par PlayStation Network (${res.statusCode}).');
    }
    final json = jsonDecode(text) as Map<String, dynamic>;
    if (json['access_token'] is! String) throw PsnAuthException('Réponse inattendue de PlayStation Network.');
    return json;
  }

  static PsnTokens _tokens(Map<String, dynamic> j, {String? previousRefresh}) => PsnTokens(
    j['access_token'] as String,
    (j['refresh_token'] as String?) ?? previousRefresh ?? '',
    DateTime.now().add(Duration(seconds: ((j['expires_in'] as num?) ?? 3600).toInt() - 60)),
  );

  /// Exchanges the code for tokens, then reads the account ID.
  static Future<PsnAccount> accountFromCode(String code) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final t = _tokens(
        await _tokenRequest(
          client,
          'grant_type=authorization_code&code=${Uri.encodeQueryComponent(code)}'
          '&scope=${Uri.encodeQueryComponent(_scope)}'
          '&redirect_uri=${Uri.encodeQueryComponent(redirectUri)}',
        ),
      );
      final token = t.accessToken;

      final infoReq = await client.getUrl(Uri.parse('$_tokenUrl/${Uri.encodeComponent(token)}'));
      infoReq.headers.set(HttpHeaders.authorizationHeader, _basic);
      final infoRes = await infoReq.close();
      final infoBody = await infoRes.transform(utf8.decoder).join();
      if (infoRes.statusCode != 200) {
        throw PsnAuthException('Impossible de lire le compte (${infoRes.statusCode}).');
      }
      final info = jsonDecode(infoBody) as Map<String, dynamic>;
      final userId = BigInt.tryParse('${info['user_id'] ?? ''}');
      if (userId == null) throw PsnAuthException('Identifiant de compte absent de la réponse.');
      final bytes = Uint8List(8);
      var v = userId;
      for (var i = 0; i < 8; i++) {
        bytes[i] = (v & BigInt.from(0xff)).toInt();
        v = v >> 8;
      }
      return PsnAccount(
        accountIdBase64: psnAccountIdToBase64(bytes),
        onlineId: (info['online_id'] ?? info['onlineId']) as String?,
        accessToken: t.accessToken,
        refreshToken: t.refreshToken,
        expiresAt: t.expiresAt,
      );
    } on SocketException {
      throw PsnAuthException('Pas de connexion Internet.');
    } finally {
      client.close(force: true);
    }
  }

  /// Checks why Sony refuses the Remote Play push channel and returns
  /// readable lines for the journal: token scopes, then the HTTP answer of
  /// the push server to the same handshake chiaki sends.
  static Future<List<String>> diagnosePush(String token) async {
    final out = <String>[];
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    String cut(String s) {
      final t = s.replaceAll(RegExp(r'\s+'), ' ');
      return t.length > 300 ? t.substring(0, 300) : t;
    }

    try {
      final infoReq = await client.getUrl(Uri.parse('$_tokenUrl/${Uri.encodeComponent(token)}'));
      infoReq.headers.set(HttpHeaders.authorizationHeader, _basic);
      final infoRes = await infoReq.close();
      final info = await infoRes.transform(utf8.decoder).join();
      if (infoRes.statusCode == 200) {
        final j = jsonDecode(info) as Map<String, dynamic>;
        out.add(
          'Diagnostic PSN : jeton valide, expire dans ${j['expiration'] ?? j['expires_in'] ?? '?'} s, '
          'client ${j['client_id'] ?? '?'}, droits : ${j['scopes'] ?? j['scope'] ?? '?'}',
        );
      } else {
        out.add('Diagnostic PSN : jeton refusé par Sony (${infoRes.statusCode}) ${cut(info)}');
      }

      final addrReq = await client.getUrl(
        Uri.parse(
          'https://mobile-pushcl.np.communication.playstation.net/np/serveraddr'
          '?version=2.1&fields=keepAliveStatus&keepAliveStatusType=3',
        ),
      );
      addrReq.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set('Accept-Language', 'jp');
      final addrRes = await addrReq.close();
      final addr = await addrRes.transform(utf8.decoder).join();
      if (addrRes.statusCode != 200) {
        out.add('Diagnostic PSN : serveraddr ${addrRes.statusCode} ${cut(addr)}');
        return out;
      }
      final fqdn = (jsonDecode(addr) as Map<String, dynamic>)['fqdn'] as String?;
      if (fqdn == null) return out..add('Diagnostic PSN : serveraddr sans adresse ${cut(addr)}');

      // Same handshake as chiaki, then variants, to find what Sony accepts.
      // One request only: every attempt counts against Sony's rate limit.
      final variants = <String, Map<String, String?>>{'chiaki': {}};
      var i = 0;
      for (final v in variants.entries) {
        i++;
        final headers = <String, String?>{
          HttpHeaders.authorizationHeader: 'Bearer $token',
          'Connection': 'Upgrade',
          'Upgrade': 'websocket',
          'Sec-WebSocket-Version': '13',
          'Sec-WebSocket-Key': base64.encode(List<int>.generate(16, (k) => (k * 37 + i * 11 + 5) & 0xff)),
          'Sec-WebSocket-Protocol': 'np-pushpacket',
          'User-Agent': 'WebSocket++/0.8.2',
          'X-PSN-APP-TYPE': 'REMOTE_PLAY',
          'X-PSN-APP-VER': 'RemotePlay/1.0',
          'X-PSN-KEEP-ALIVE-STATUS-TYPE': '3',
          'X-PSN-OS-VER': 'Windows/10.0',
          'X-PSN-PROTOCOL-VERSION': '2.1',
          'X-PSN-RECONNECTION': 'false',
          ...v.value,
        };
        final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
        try {
          final req = await c.getUrl(Uri.parse('https://$fqdn/np/pushNotification'));
          req.headers.removeAll(HttpHeaders.userAgentHeader);
          headers.forEach((k, val) {
            if (val != null) req.headers.set(k, val);
          });
          final res = await req.close();
          final extra = <String>[];
          res.headers.forEach((k, vals) {
            if (k.startsWith('x-') || k == 'www-authenticate' || k == 'server') extra.add('$k=${vals.join(",")}');
          });
          final body = res.statusCode == 101
              ? ''
              : await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 4), onTimeout: () => '');
          out.add(
            'Diagnostic PSN : canal push [${v.key}] répond ${res.statusCode} ${cut(body)} ${extra.join(' ')}'.trim(),
          );
        } catch (e) {
          out.add('Diagnostic PSN : canal push [${v.key}] $e');
        } finally {
          c.close(force: true);
        }
      }
    } catch (e) {
      out.add('Diagnostic PSN : $e');
    } finally {
      client.close(force: true);
    }
    return out;
  }

  /// Gets a fresh access token from the refresh token.
  static Future<PsnTokens> refresh(String refreshToken) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      return _tokens(
        await _tokenRequest(
          client,
          'grant_type=refresh_token&refresh_token=${Uri.encodeQueryComponent(refreshToken)}'
          '&scope=${Uri.encodeQueryComponent(_scope)}'
          '&redirect_uri=${Uri.encodeQueryComponent(redirectUri)}',
        ),
        previousRefresh: refreshToken,
      );
    } on SocketException {
      throw PsnAuthException('Pas de connexion Internet.');
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // PlayStation App session (game list, last played game)
  //
  // Derived from the NPSSO single sign-on cookie that Sony sets once you are
  // signed in on its page (same flow as the psn-api / PSNAWP libraries).
  // ---------------------------------------------------------------------------

  static const _appClientId = '09515159-7237-4370-9b40-3806e67c0891';
  static const _appClientSecret = 'ucPjka5tntB2KqsP';
  static const _appRedirect = 'com.scee.psxandroid.scecompcall://redirect';
  static const _appScope = 'psn:mobile.v2.core psn:clientapp';
  static const _authzUrl = 'https://ca.account.sony.com/api/authz/v3/oauth';

  /// Page that returns `{"npsso": "..."}` for the signed-in browser session.
  static final ssoCookieUrl = Uri.parse('https://ca.account.sony.com/api/v1/ssocookie');

  /// Extracts an NPSSO token from the ssocookie JSON (or a raw pasted value).
  static String? npssoFrom(String text) {
    final t = text.trim();
    final m = RegExp(r'"npsso"\s*:\s*"([A-Za-z0-9]{40,})"').firstMatch(t);
    if (m != null) return m.group(1);
    return RegExp(r'^[A-Za-z0-9]{60,70}$').hasMatch(t) ? t : null;
  }

  static String get _appBasic => 'Basic ${base64.encode(utf8.encode('$_appClientId:$_appClientSecret'))}';

  static Future<PsnTokens> _appToken(HttpClient client, String body, {String? previousRefresh}) async {
    final req = await client.postUrl(Uri.parse('$_authzUrl/token'));
    req.headers
      ..set(HttpHeaders.authorizationHeader, _appBasic)
      ..contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    req.write(body);
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) throw PsnAuthException('Session PlayStation refusée (${res.statusCode}).');
    return _tokens(jsonDecode(text) as Map<String, dynamic>, previousRefresh: previousRefresh);
  }

  /// NPSSO -> PlayStation App tokens (no user interaction).
  static Future<PsnTokens> appTokensFromNpsso(String npsso) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(
        Uri.parse(
          '$_authzUrl/authorize?access_type=offline&client_id=$_appClientId'
          '&redirect_uri=${Uri.encodeQueryComponent(_appRedirect)}'
          '&response_type=code&scope=${Uri.encodeQueryComponent(_appScope)}',
        ),
      );
      req.followRedirects = false;
      req.headers.set(HttpHeaders.cookieHeader, 'npsso=$npsso');
      final res = await req.close();
      await res.drain<void>();
      final location = res.headers.value(HttpHeaders.locationHeader) ?? '';
      final code = Uri.tryParse(location)?.queryParameters['code'];
      if (code == null || code.isEmpty) throw PsnAuthException('Session PlayStation expirée, reconnectez-vous.');
      return await _appToken(
        client,
        'code=${Uri.encodeQueryComponent(code)}&redirect_uri=${Uri.encodeQueryComponent(_appRedirect)}'
        '&grant_type=authorization_code&token_format=jwt',
      );
    } on SocketException {
      throw PsnAuthException('Pas de connexion Internet.');
    } finally {
      client.close(force: true);
    }
  }

  static Future<PsnTokens> refreshApp(String refreshToken) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      return await _appToken(
        client,
        'refresh_token=${Uri.encodeQueryComponent(refreshToken)}&grant_type=refresh_token'
        '&token_format=jwt&scope=${Uri.encodeQueryComponent(_appScope)}',
        previousRefresh: refreshToken,
      );
    } on SocketException {
      throw PsnAuthException('Pas de connexion Internet.');
    } finally {
      client.close(force: true);
    }
  }
}
