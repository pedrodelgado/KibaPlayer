import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'diagnostics.dart';
import 'home_screen.dart';
import 'launch_request.dart';
import 'player_engine.dart';
import 'player_screen.dart';
import 'pro_billing.dart';
import 'settings.dart';
import 'third_party_licenses.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  registerThirdPartyLicenses();
  await SettingsStore.load();
  ProBilling.start();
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
        darkTheme: _playerTheme(),
        home: initial != null
            ? PlayerScreen(request: initial!, launchedExternally: true)
            : const HomeScreen(),
      ),
    );
  }
}

ThemeData _playerTheme() {
  const accent = Color(0xFFFF6976);
  const focusFill = Color(0xFF484C57);
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: Brightness.dark,
    primary: accent,
    onPrimary: const Color(0xFF180607),
    primaryContainer: const Color(0xFF56202B),
    onPrimaryContainer: const Color(0xFFFFE9EC),
    secondaryContainer: const Color(0xFF56202B),
    onSecondaryContainer: const Color(0xFFFFE9EC),
    surface: const Color(0xFF111216),
    surfaceContainer: const Color(0xFF1E2027),
    surfaceContainerHigh: const Color(0xFF252730),
    surfaceContainerHighest: const Color(0xFF30333D),
    onSurface: const Color(0xFFF7F7FA),
    onSurfaceVariant: const Color(0xFFC8CAD3),
    outline: const Color(0xFF828591),
    outlineVariant: const Color(0xFF3B3E49),
  );
  final buttonFocus = ButtonStyle(
    side: WidgetStateBorderSide.resolveWith((states) =>
        states.contains(WidgetState.focused) ? const BorderSide(color: Colors.white, width: 2) : null),
    overlayColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.focused) ? Colors.white24 : null),
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    focusColor: focusFill,
    scaffoldBackgroundColor: scheme.surface,
    listTileTheme: ListTileThemeData(
      selectedColor: scheme.onPrimaryContainer,
      selectedTileColor: scheme.primaryContainer,
    ),
    textButtonTheme: TextButtonThemeData(style: buttonFocus),
    filledButtonTheme: FilledButtonThemeData(style: buttonFocus),
    outlinedButtonTheme: OutlinedButtonThemeData(style: buttonFocus),
    iconButtonTheme: IconButtonThemeData(style: buttonFocus),
    chipTheme: ChipThemeData(
      side: WidgetStateBorderSide.resolveWith((states) =>
          states.contains(WidgetState.focused)
              ? const BorderSide(color: Colors.white, width: 2)
              : BorderSide(color: scheme.outline)),
    ),
  );
}
