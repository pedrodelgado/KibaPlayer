import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'diagnostics.dart';
import 'home_screen.dart';
import 'launch_request.dart';
import 'player_engine.dart';
import 'player_screen.dart';
import 'settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await SettingsStore.load();
  await DiagLog.setSaving(SettingsStore.instance.value.saveLog);
  SettingsStore.instance.addListener(() => DiagLog.setSaving(SettingsStore.instance.value.saveLog));
  await _readDevice();
  final initial = await LaunchChannel.instance.initialRequest();
  runApp(KibaPlayerApp(initial: initial));
}

/// Device memory and language shape the buffer size and subtitle choice; the rest goes in the log.
Future<void> _readDevice() async {
  final info = await LaunchChannel.instance.deviceInfo();
  if (info == null) return;
  PlayerEngine.deviceRamMb = (info['ramMb'] as num?)?.toInt() ?? 0;
  PlayerEngine.systemLanguage = (info['language'] as String?) ?? 'en';
  DiagLog.add('DEVICE ${info['model']} Android ${info['android']} RAM ${PlayerEngine.deviceRamMb} MB '
      'lang ${PlayerEngine.systemLanguage} abi ${info['abis']}');
  final codecs = ((info['codecs'] as List?) ?? const []).map((c) => '$c');
  for (final c in codecs.where((c) => c.contains('video/')).take(40)) {
    DiagLog.add('CODEC $c');
  }
}

class KibaPlayerApp extends StatelessWidget {
  const KibaPlayerApp({super.key, this.initial});

  final LaunchRequest? initial;

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      // Android TV remotes send "select"; make it behave like Enter everywhere.
      shortcuts: <ShortcutActivator, Intent>{
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
      },
      child: MaterialApp(
        title: 'KibaPlayer',
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.dark,
        darkTheme: ThemeData(
          brightness: Brightness.dark,
          colorSchemeSeed: const Color(0xFFE85D2A),
          useMaterial3: true,
        ),
        home: initial != null
            ? PlayerScreen(request: initial!, launchedExternally: true)
            : const HomeScreen(),
      ),
    );
  }
}
