// flutter test --update-goldens tool/splash_preview_test.dart  -> build/preview/splash_*.png
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge/screens/splash_screen.dart';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await l.load();
}

void main() {
  testWidgets('splash frames', (t) async {
    await _font('Inter', [for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) 'assets/fonts/Inter-$w.ttf']);
    t.view.physicalSize = const Size(400, 860) * 2.5;
    t.view.devicePixelRatio = 2.5;
    await t.pumpWidget(const MaterialApp(debugShowCheckedModeBanner: false, home: SplashScreen()));
    for (final (ms, name) in [(250, 'a'), (500, 'b'), (1500, 'c'), (2000, 'd')]) {
      await t.pump(Duration(milliseconds: ms - (name == 'a' ? 0 : 0)));
      await expectLater(find.byType(SplashScreen), matchesGoldenFile('../build/preview/splash_$name.png'));
    }
    await t.pumpAndSettle(const Duration(seconds: 3));
  });
}
