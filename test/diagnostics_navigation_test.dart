import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/diagnostics.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('D-pad scrolls the logs and can return to the toolbar', (tester) async {
    addTearDown(DiagLog.clear);
    for (var i = 0; i < 25; i++) {
      DiagLog.add('Test message $i');
    }
    await tester.pumpWidget(const MaterialApp(home: DiagnosticsScreen()));
    await tester.pumpAndSettle();
    final controller = tester.widget<ListView>(find.byType(ListView)).controller!;
    expect(controller.offset, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'clear diagnostics');
  });
}
