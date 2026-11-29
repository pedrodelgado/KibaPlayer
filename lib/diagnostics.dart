import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Keeps the last player messages in memory so they can be read on the TV screen
/// (Settings > Diagnostics), mirrors them to logcat, and optionally saves them to a
/// rotating file so they survive a crash.
///
/// Every line is redacted first: IPTV links carry the account username and password,
/// so links keep only their scheme, host and file type.
class DiagLog {
  DiagLog._();

  static const _max = 300;
  static const _maxFileBytes = 512 * 1024;
  static final List<String> _lines = [];
  static final _messageCount = ValueNotifier(0);
  static ValueListenable<int> get messageCount => _messageCount;

  static File? _file;
  static IOSink? _sink;
  static int _fileBytes = 0;
  static bool _saving = false;

  /// Where the saved log lives, for the diagnostics screen. Empty when saving is off.
  static String get filePath => _saving ? _file?.path ?? '' : '';

  /// Turns the saved log on or off. Called at start-up and when the setting changes.
  static Future<void> setSaving(bool on) async {
    if (on == _saving) return;
    _saving = on;
    if (!on) {
      await _sink?.flush();
      await _sink?.close();
      _sink = null;
      return;
    }
    try {
      // App-specific external storage, readable over adb without root; falls back to
      // private storage when there is none.
      final base = await getExternalStorageDirectory() ?? await getApplicationSupportDirectory();
      final dir = Directory('${base.path}/logs');
      await dir.create(recursive: true);
      _file = File('${dir.path}/kiba.log');
      _fileBytes = await _file!.exists() ? await _file!.length() : 0;
      _sink = _file!.openWrite(mode: FileMode.append);
      _sink!.writeln('---- ${DateTime.now().toIso8601String()} KibaPlayer started ----');
    } catch (e) {
      _saving = false;
      debugPrint('KIBA could not open the log file: $e');
    }
  }

  static void add(String message) {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final line = '${two(t.hour)}:${two(t.minute)}:${two(t.second)}  ${redact(message)}';
    _lines.add(line);
    if (_lines.length > _max) _lines.removeRange(0, _lines.length - _max);
    _messageCount.value = _lines.length;
    // Mirror to logcat too, so `adb logcat -s flutter` shows the same lines.
    debugPrint('KIBA $line');
    _write(line);
  }

  static void _write(String line) {
    final sink = _sink;
    if (!_saving || sink == null) return;
    sink.writeln(line);
    _fileBytes += line.length + 1;
    if (_fileBytes > _maxFileBytes) unawaited(_rotate());
  }

  static Future<void> _rotate() async {
    final f = _file;
    final sink = _sink;
    if (f == null || sink == null) return;
    _sink = null;
    try {
      await sink.flush();
      await sink.close();
      final old = File('${f.path}.1');
      if (await old.exists()) await old.delete();
      await f.rename(old.path);
      _file = File(f.path);
      _fileBytes = 0;
      _sink = _file!.openWrite(mode: FileMode.append);
    } catch (_) {
      _saving = false;
    }
  }

  /// Pushes pending lines to disk, e.g. before the player closes.
  static Future<void> flush() async => _sink?.flush();

  static List<String> get lines => List.unmodifiable(_lines);

  static void clear() {
    _lines.clear();
    _messageCount.value = 0;
  }

  static final _urlPattern = RegExp(r'''(?:https?|rtmps?|rtsp|udp|rtp)://[^\s'"<>]+''', caseSensitive: false);

  /// Strips anything that could identify an account from a log line.
  static String redact(String message) => message.replaceAllMapped(_urlPattern, (m) => redactUrl(m[0]!));

  /// scheme://host[:port]/…/file-type. Paths often hold /user/pass/, queries hold tokens.
  static String redactUrl(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return '<link>';
    final last = u.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    final dot = last.lastIndexOf('.');
    final ext = dot > 0 && last.length - dot <= 6 ? last.substring(dot) : '';
    final port = u.hasPort ? ':${u.port}' : '';
    return '${u.scheme}://${u.host}$port/…${ext.isEmpty ? '' : '/*$ext'}';
  }
}

/// Shows the last player messages, newest first, in large text readable from a sofa.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  final _scroll = ScrollController();
  final _clearFocus = FocusNode(debugLabel: 'clear diagnostics');

  @override
  void dispose() {
    _scroll.dispose();
    _clearFocus.dispose();
    super.dispose();
  }

  KeyEventResult _scrollWithRemote(FocusNode node, KeyEvent event) {
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) || !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;

    final position = _scroll.position;
    if (direction < 0 && position.pixels <= position.minScrollExtent && event is KeyDownEvent) {
      _clearFocus.requestFocus();
    } else {
      _scroll.jumpTo((position.pixels + direction * 72).clamp(position.minScrollExtent, position.maxScrollExtent));
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final lines = DiagLog.lines.reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Diagnostics'),
        actions: [
          TextButton.icon(
            focusNode: _clearFocus,
            onPressed: () => setState(DiagLog.clear),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Clear'),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (DiagLog.filePath.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text('Also saved to ${DiagLog.filePath}',
                  style: const TextStyle(fontSize: 14, color: Colors.white60)),
            ),
          Expanded(
            child: lines.isEmpty
                ? const Center(child: Text('No problems logged yet.', style: TextStyle(fontSize: 20)))
                : Focus(
                    autofocus: true,
                    onKeyEvent: _scrollWithRemote,
                    child: Scrollbar(
                      controller: _scroll,
                      thumbVisibility: true,
                      child: ListView.separated(
                        controller: _scroll,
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
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
