import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

/// Grabs preview frames for the seek bar, MX Player style.
///
/// Uses a second, silent libmpv instance on the same stream, opened only while you are
/// seeking and closed again after a few idle seconds. It seeks to the nearest keyframe and
/// grabs that frame, which is fast and good enough for a thumbnail.
///
/// Note: some IPTV providers allow only one connection per account. If previews cause
/// trouble, they can be turned off in Settings > Playback.
class PreviewThumbnailer {
  PreviewThumbnailer({required this.uri, this.headers = const {}});

  final String uri;
  final Map<String, String> headers;

  static const _thumbWidth = 320;
  static const _idleClose = Duration(seconds: 8);

  Player? _player;
  Future<void>? _opening;
  Timer? _idleTimer;
  int _generation = 0;
  bool _disposed = false;
  final Map<int, ui.Image> _cache = {}; // keyed by 2-second bucket

  Future<void> _ensureOpen() {
    if (_player != null) return _opening ?? Future.value();
    final p = Player(
      configuration: const PlayerConfiguration(
        title: 'KibaPlayer preview',
        muted: true,
        bufferSize: 4 * 1024 * 1024,
        logLevel: MPVLogLevel.error,
      ),
    );
    _player = p;
    return _opening = () async {
      final native = p.platform as NativePlayer;
      for (final e in {
        'vid': 'auto',
        'aid': 'no',
        'sid': 'no',
        'hwdec': 'auto-copy-safe',
        'hr-seek': 'no', // keyframe seeks: much faster for previews
        'cache': 'no',
        'pause': 'yes',
      }.entries) {
        try {
          await native.setProperty(e.key, e.value);
        } catch (_) {}
      }
      await p.open(Media(uri, httpHeaders: headers.isEmpty ? null : headers), play: false);
    }();
  }

  void _armIdleClose() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleClose, () async {
      final p = _player;
      _player = null;
      _opening = null;
      await p?.dispose();
    });
  }

  /// Returns a small frame near [position], or null if none could be grabbed in time.
  /// Calls that are overtaken by a newer request return null.
  Future<ui.Image?> frameAt(Duration position) async {
    if (_disposed) return null;
    final bucket = position.inSeconds ~/ 2;
    final cached = _cache[bucket];
    if (cached != null) return cached;

    final gen = ++_generation;
    _armIdleClose();
    try {
      await _ensureOpen();
      final p = _player;
      if (p == null || gen != _generation) return null;
      final native = p.platform as NativePlayer;

      await p.seek(position);
      // Wait for the seek to land (at most ~1.5 s).
      for (var i = 0; i < 15; i++) {
        await Future.delayed(const Duration(milliseconds: 100));
        if (gen != _generation) return null;
        if (await native.getProperty('seeking') == 'no') break;
      }
      final w = int.tryParse(await native.getProperty('video-params/w')) ?? 0;
      final h = int.tryParse(await native.getProperty('video-params/h')) ?? 0;
      if (w <= 0 || h <= 0) return null;

      final raw = await p.screenshot(format: null);
      if (raw == null || raw.isEmpty || gen != _generation) return null;
      final stride = raw.length ~/ h;
      if (stride < w * 4) return null;

      final image = await _decode(raw, w, h, stride);
      if (_cache.length > 120) _cache.remove(_cache.keys.first);
      _cache[bucket] = image;
      return image;
    } catch (_) {
      return null;
    }
  }

  static Future<ui.Image> _decode(Uint8List bgra, int w, int h, int stride) {
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      bgra,
      w,
      h,
      ui.PixelFormat.bgra8888,
      c.complete,
      rowBytes: stride,
      targetWidth: _thumbWidth,
      targetHeight: (_thumbWidth * h / w).round(),
    );
    return c.future;
  }

  Future<void> dispose() async {
    _disposed = true;
    _idleTimer?.cancel();
    for (final img in _cache.values) {
      img.dispose();
    }
    _cache.clear();
    final p = _player;
    _player = null;
    await p?.dispose();
  }
}

/// The bubble above the seek bar: thumbnail (when available), target time and jump size.
class SeekPreviewBubble extends StatelessWidget {
  const SeekPreviewBubble({
    super.key,
    required this.target,
    required this.current,
    required this.duration,
    this.image,
  });

  final Duration target;
  final Duration current;
  final Duration duration;
  final ui.Image? image;

  static String fmt(Duration d) {
    final neg = d.isNegative;
    d = d.abs();
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '${neg ? '-' : ''}${h > 0 ? '$h:$m:$s' : '$m:$s'}';
  }

  @override
  Widget build(BuildContext context) {
    final delta = target - current;
    final sign = delta.isNegative ? '-' : '+';
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xE6000000),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 240,
            height: 135,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: image != null
                  ? RawImage(image: image, fit: BoxFit.cover)
                  : const ColoredBox(
                      color: Colors.black,
                      child: Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${fmt(target)}   ($sign${fmt(delta.abs())})',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              fontFeatures: [ui.FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
