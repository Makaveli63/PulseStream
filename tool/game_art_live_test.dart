// ignore_for_file: invalid_use_of_visible_for_testing_member
// Live check of the catalog lookup (network): flutter test tool/game_art_live_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:playbridge/services/game_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('catalog art for PS5 / PS4 titles', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = _SandboxProxy(); // real network through the sandbox proxy
    SharedPreferences.setMockInitialValues({});
    for (final id in ['PPSA01284', 'CUSA00900', 'PPSA03420', 'PPSA99999']) {
      final g = await GameArt.lookup(id);
      // ignore: avoid_print
      print('$id -> ${g?.name} | ${g?.imageUrl} | logo ${g?.logoUrl != null}');
      if (id != 'PPSA99999') expect(g?.imageUrl, isNotNull);
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}

class _SandboxProxy extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final ctx = SecurityContext(withTrustedRoots: true);
    const ca = '/root/.ccr/ca-bundle.crt';
    if (File(ca).existsSync()) ctx.setTrustedCertificates(ca);
    return super.createHttpClient(ctx)..findProxy = HttpClient.findProxyFromEnvironment;
  }
}
