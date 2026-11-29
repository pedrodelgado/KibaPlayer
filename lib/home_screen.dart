import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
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
  bool _pickingFile = false;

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

  Future<void> _openRemoteMedia() async {
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        void open() {
          final text = _url.text.trim();
          if (text.isNotEmpty) Navigator.of(dialogContext).pop(text);
        }

        return AlertDialog(
          title: const Text('Open remote media'),
          scrollable: true,
          content: SizedBox(
            width: 460,
            child: TextField(
              controller: _url,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => open(),
              decoration: const InputDecoration(
                labelText: 'Media URL',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
            FilledButton(onPressed: open, child: const Text('Open')),
          ],
        );
      },
    );
    if (url != null && mounted && ModalRoute.of(context)?.isCurrent == true) {
      _play(LaunchRequest(uri: url), external: false);
    }
  }

  Future<void> _openFile() async {
    if (_pickingFile) return;
    _pickingFile = true;
    try {
      final request = await LaunchChannel.instance.pickMedia();
      if (request != null && mounted && ModalRoute.of(context)?.isCurrent == true) {
        _play(request, external: false);
      }
    } on PlatformException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.code == 'storage_permission_denied'
              ? 'Allow media access to browse local files.'
              : 'Could not open the file picker.'),
        ));
      }
    } finally {
      _pickingFile = false;
    }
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
                Center(
                  child: Image.asset(
                    'assets/kiba_home_icon.png',
                    width: 72,
                    height: 72,
                    fit: BoxFit.contain,
                    excludeFromSemantics: true,
                  ),
                ),
                const SizedBox(height: 16),
                Text('KibaPlayer is ready',
                    textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 12),
                Text(
                  'You can use KibaPlayer as an external player in compatible apps.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 32),
                if (Platform.isAndroid) ...[
                  OutlinedButton.icon(
                    autofocus: true,
                    onPressed: _openFile,
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Load local media file'),
                  ),
                  const SizedBox(height: 16),
                ],
                FilledButton.icon(
                  onPressed: _openRemoteMedia,
                  icon: const Icon(Icons.link),
                  label: const Text('Open remote media'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  autofocus: !Platform.isAndroid,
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
