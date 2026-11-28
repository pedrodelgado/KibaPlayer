import 'package:material_ui/material_ui.dart';

/// Keeps the last player messages in memory so they can be read on the TV screen
/// (Settings > Diagnostics), without a computer.
class DiagLog {
  DiagLog._();

  static const _max = 300;
  static final List<String> _lines = [];

  static void add(String message) {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final line = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}  $message';
    _lines.add(line);
    // Mirror to logcat too, so `adb logcat -s flutter` shows the same lines.
    debugPrint('KibaDiag $line');
    if (_lines.length > _max) _lines.removeRange(0, _lines.length - _max);
  }

  static List<String> get lines => List.unmodifiable(_lines);

  static void clear() => _lines.clear();
}

/// Shows the last player messages, newest first, in large text readable from a sofa.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  @override
  Widget build(BuildContext context) {
    final lines = DiagLog.lines.reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Diagnostics'),
        actions: [
          TextButton.icon(
            onPressed: () => setState(DiagLog.clear),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Clear'),
          ),
        ],
      ),
      body: lines.isEmpty
          ? const Center(child: Text('No problems logged yet.', style: TextStyle(fontSize: 20)))
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: lines.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  lines[i],
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 18),
                ),
              ),
            ),
    );
  }
}
