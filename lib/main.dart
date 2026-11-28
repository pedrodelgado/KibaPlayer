import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'home_screen.dart';
import 'launch_request.dart';
import 'player_screen.dart';
import 'settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await SettingsStore.load();
  final initial = await LaunchChannel.instance.initialRequest();
  runApp(KibaPlayerApp(initial: initial));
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
