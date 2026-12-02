// flutter test --update-goldens tool/touch_preview_test.dart -> build/preview/touch_*.png
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge/models/settings.dart';
import 'package:playbridge/widgets/touch_controls.dart';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await l.load();
}

void main() {
  for (final (name, style, editing) in [
    ('glass', 0, false),
    ('honeycomb', 1, false),
    ('transparent', 2, false),
    ('edit', 0, true),
  ]) {
    testWidgets('touch $name', (t) async {
      await _font('Inter', [
        for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) 'assets/fonts/Inter-$w.ttf',
      ]);
      final icons =
          '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
      if (File(icons).existsSync()) await _font('MaterialIcons', [icons]);
      t.view.physicalSize = const Size(932, 430) * 2;
      t.view.devicePixelRatio = 2;
      t.view.padding = const FakeViewPadding(left: 118, right: 118, bottom: 42);
      t.view.viewPadding = const FakeViewPadding(left: 118, right: 118, bottom: 42);
      final s = AppSettings()
        ..touchStyle = style
        ..touchOpacity = 0.8;
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            backgroundColor: const Color(0xFF2B3A4A),
            body: Stack(
              fit: StackFit.expand,
              children: [
                const DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF3A5068), Color(0xFF7A5A3A)])),
                ),
                TouchControls(settings: s, editing: editing, onEditDone: () {}, onMenu: () {}),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      await expectLater(find.byType(Scaffold), matchesGoldenFile('../build/preview/touch_$name.png'));
    });
  }
}
