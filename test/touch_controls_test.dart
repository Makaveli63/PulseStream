import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playbridge/ui/glass.dart';
import 'package:playbridge/widgets/touch_controls.dart';

void main() {
  testWidgets('touch controls layout (phone landscape)', (tester) async {
    tester.view.physicalSize = const Size(2400, 1080);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        backgroundColor: Color(0xFF203040),
        body: TouchControls(opacity: 0.9),
      ),
    ));
    expect(find.text('L2'), findsOneWidget);
    expect(find.byType(PsSymbolIcon), findsNWidgets(4));
  });
}
