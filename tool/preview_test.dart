// Renders screenshots of the main screens with real fonts (Skia) for design
// review:  flutter test --update-goldens tool/preview_test.dart
// Output: build/preview/*.png
import 'dart:io';

import 'package:playbridge/services/game_art.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge/app.dart';
import 'package:playbridge/models/console.dart';
import 'package:playbridge/screens/register_screen.dart';
import 'package:playbridge/screens/settings_screen.dart';
import 'package:playbridge/services/app_state.dart';
import 'package:playbridge/ui/glass.dart';
import 'package:playbridge/widgets/touch_controls.dart';

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await loader.load();
}

Future<void> _shot(WidgetTester tester, Widget app, String name, {Size size = const Size(1280, 800), double dpr = 1}) async {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  HttpOverrides.global = _SandboxProxy();
  await tester.pumpWidget(app);
  // let network images (game art) load for real
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 700)));
    await tester.pump(const Duration(milliseconds: 800));
  }
  await expectLater(find.byType(MaterialApp).first, matchesGoldenFile('../build/preview/$name.png'));
}

void main() {
  setUpAll(() async {
    await _loadFont('Inter', [
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) 'assets/fonts/Inter-$w.ttf',
    ]);
    final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
    await _loadFont('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
    final s = AppState.instance;
    s.consoles
      ..clear()
      ..addAll([
        RegisteredConsole(
            mac: 'a', nickname: 'PS5 Salon', host: '192.168.1.20', ps5: true, target: 1000100,
            registKeyHex: '00', morningHex: '00',
            lastGame: GameInfo(
              titleId: 'PPSA03420',
              name: 'Grand Theft Auto V',
              imageUrl: 'file:///tmp/claude-0/-home-user/aca1612d-6567-5ed5-8fe2-89e10add6ee1/scratchpad/gta_art.jpg',
              logoUrl: 'file:///tmp/claude-0/-home-user/aca1612d-6567-5ed5-8fe2-89e10add6ee1/scratchpad/gta_logo.png',
              playedAt: DateTime(2026, 12, 1),
            )),
        RegisteredConsole(
            mac: 'b', nickname: 'PS4 Pro Chambre', host: '192.168.1.50', ps5: false, target: 1000,
            registKeyHex: '00', morningHex: '00'),
        RegisteredConsole(
            mac: 'c', nickname: 'PS5 Chalet', host: 'chalet.example.net', ps5: true, target: 1000100,
            registKeyHex: '00', morningHex: '00', manualHost: true),
      ]);
  });

  testWidgets('home', (t) async => _shot(t, const PulseStreamApp(), 'home'));
  testWidgets('home phone', (t) async =>
      _shot(t, const PulseStreamApp(), 'home_phone', size: const Size(400, 860), dpr: 2.5));

  Widget page(Widget p) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: Brightness.dark, fontFamily: G.font, scaffoldBackgroundColor: Colors.transparent),
        builder: (c, child) => AuroraBackground(child: child),
        home: p,
      );

  testWidgets('settings', (t) async => _shot(t, page(const SettingsScreen()), 'settings', size: const Size(1280, 1600)));
  testWidgets('register', (t) async => _shot(t, page(const RegisterScreen()), 'register', size: const Size(1280, 1300)));
  testWidgets('touch', (t) async => _shot(
        t,
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Stack(fit: StackFit.expand, children: [
            const AuroraBackground(),
            Container(color: Colors.black26),
            const TouchControls(opacity: 0.9),
          ]),
        ),
        'touch',
        size: const Size(915, 412),
        dpr: 2.5,
      ));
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
