import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/settings.dart';
import 'package:kibaplayer/settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Down crosses disabled Video controls and reaches Subtitle and Audio settings', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await SettingsStore.load();
    expect(SettingsStore.instance.value.videoDecoder, VideoDecoder.hardware);
    await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));
    await tester.pumpAndSettle();

    Future<void> pressDownUntilVisible(String label) async {
      final row = find.text(label).hitTestable();
      for (var i = 0; i < 30 && row.evaluate().isEmpty; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(row, findsOneWidget);
    }

    await pressDownUntilVisible('OpenSubtitles account');
    await pressDownUntilVisible('Speaker output');
  });
}
