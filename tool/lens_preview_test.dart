// flutter test --update-goldens tool/lens_preview_test.dart -> build/preview/lens_*.png
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge/models/settings.dart';
import 'package:playbridge/widgets/lens.dart';

void main() {
  for (final (name, mode, size, screens, editing) in [
    // two 1920x1080 monitors side by side (window stretched over both)
    ('dual', 2, const Size(3840, 1080), [const Rect.fromLTWH(0, 0, 1920, 1080), const Rect.fromLTWH(1920, 0, 1920, 1080)], false),
    ('single_split', 2, const Size(1600, 900), const <Rect>[], false),
    ('overlay', 1, const Size(1600, 900), const <Rect>[], false),
    ('edit', 1, const Size(1600, 900), const <Rect>[], true),
  ]) {
    testWidgets('lens $name', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      final s = AppSettings()..lensMode = mode;
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            backgroundColor: Colors.black,
            body: LensStage(video: () => const DemoGameView(), settings: s, screens: screens, editing: editing),
          ),
        ),
      );
      await t.pump();
      await expectLater(find.byType(Scaffold), matchesGoldenFile('../build/preview/lens_$name.png'));
    });
  }
}
