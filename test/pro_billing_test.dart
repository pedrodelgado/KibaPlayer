import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/opensubtitles.dart';
import 'package:kibaplayer/pro_billing.dart';
import 'package:kibaplayer/settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  if (!kStoreBuild) {
    test('local builds leave Pro subtitle features unlocked', () {
      expect(ProBilling.hasPro, isTrue);
    });
    return;
  }

  testWidgets('a pending purchase stays locked and a confirmed restore opens the selected feature', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late MockStreamHandlerEventSink events;
    const price = r'$4.99';
    messenger.setMockStreamHandler(
      const EventChannel('kibaplayer/billing/events'),
      MockStreamHandler.inline(onListen: (_, sink) {
        events = sink;
        events.success({'price': price});
      }),
    );
    final calls = <String>[];
    messenger.setMockMethodCallHandler(const MethodChannel('kibaplayer/billing'), (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'buy':
          events.success({'price': price, 'pending': true});
        case 'restore':
          events.success({'pro': true});
      }
      return null;
    });
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final api = OpenSubtitles(apiKey: 'test-key');

    Future<void> expectBlocked(Future<Object?> Function() request, String message) =>
        HttpOverrides.runZoned(
          () => expectLater(request(), throwsA(isA<OpenSubtitlesException>()
              .having((e) => e.message, 'message', contains(message)))),
          createHttpClient: (_) => throw StateError('Request must be blocked before opening a connection'),
        );

    await expectBlocked(() => api.signIn('test-user', 'test-password'), 'require KibaPlayer Pro');
    var opened = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) {
      return TextButton(
        onPressed: () async => opened = await ProBilling.requirePro(context),
        child: const Text('Search online'),
      );
    }))));
    await tester.tap(find.text('Search online'));
    await tester.pumpAndSettle();
    expect(opened, isFalse);
    await tester.tap(find.text('Unlock Pro · $price'));
    await tester.pumpAndSettle();
    expect(find.text('Google Play is waiting for payment or approval.'), findsOneWidget);
    expect(opened, isFalse);

    await tester.tap(find.text('Restore purchase'));
    await tester.pumpAndSettle();
    expect(calls, ['buy', 'restore']);
    expect(find.text('KibaPlayer Pro'), findsNothing);
    expect(opened, isTrue);
    await expectBlocked(() => api.searchTitles('example'), 'Sign in to OpenSubtitles');
    await expectBlocked(() => api.subtitlesForHash('0123456789abcdef'), 'Sign in to OpenSubtitles');
  });
}
