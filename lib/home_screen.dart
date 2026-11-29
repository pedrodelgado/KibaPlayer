import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'launch_request.dart';
import 'player_screen.dart';
import 'settings_screen.dart';

/// Shown when KibaPlayer is opened from the launcher instead of from an IPTV app.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _url = TextEditingController();
  StreamSubscription<LaunchRequest>? _sub;

  @override
  void initState() {
    super.initState();
    // An IPTV app can hand us a stream while this screen is open.
    _sub = LaunchChannel.instance.incoming.listen((req) {
      // If a player is already open, it takes the new stream itself.
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) _play(req);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _url.dispose();
    super.dispose();
  }

  void _play(LaunchRequest request, {bool external = true}) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerScreen(request: request, launchedExternally: external),
    ));
  }

  void _playTyped() {
    final text = _url.text.trim();
    if (text.isEmpty) return;
    _play(LaunchRequest(uri: text), external: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                Icon(Icons.play_circle_fill, size: 72, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text('KibaPlayer is ready',
                    textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 12),
                Text(
                  'To use it with IPTV Smarters Pro: open Settings, then External Players, '
                  'tap Add, and pick KibaPlayer. Then choose it as the player for Live TV, '
                  'Movies or Series.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: _url,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _playTyped(),
                  decoration: const InputDecoration(
                    labelText: 'Or paste a stream link to test',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _playTyped,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Play'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  autofocus: true,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  ),
                  icon: const Icon(Icons.tune),
                  label: const Text('Audio and video settings'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
