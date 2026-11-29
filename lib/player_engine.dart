import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'mpv_options.dart';
import 'settings.dart';

/// Applies [PlayerSettings] to a live libmpv player and reads back what it is really doing.
class PlayerEngine {
  PlayerEngine(this.player, {required this.decoder});

  final Player player;

  /// The decoder this player was built for. It can differ from the saved setting after an
  /// automatic fallback, and it must match the video output the controller was created with.
  final VideoDecoder decoder;
  final Map<String, String> _applied = {};

  /// Filled once per launch from the Android side.
  static int deviceRamMb = 0;
  static String systemLanguage = 'en';

  NativePlayer? get _native => player.platform is NativePlayer ? player.platform as NativePlayer : null;

  /// Applies the settings and returns the options that changed, for the diagnostics log.
  Future<String> apply(PlayerSettings s) async {
    final native = _native;
    if (native == null) return '';
    final shader = s.sharpen == SharpenLevel.off ? null : await _shaderFile(s.sharpen.strength);
    final options = mpvOptionsFor(
      s.copyWith(videoDecoder: decoder),
      sharpenShaderPath: shader,
      deviceRamMb: deviceRamMb,
      systemLanguage: systemLanguage,
    );
    options['demuxer-cache-dir'] = (await getTemporaryDirectory()).path;
    if (decoder == VideoDecoder.hardware) {
      // Frames never reach the GPU renderer in this mode.
      options['glsl-shaders'] = '';
      options['deband'] = 'no';
    }
    final changed = <String>[];
    for (final e in options.entries) {
      if (_applied[e.key] == e.value) continue;
      try {
        await native.setProperty(e.key, e.value);
        _applied[e.key] = e.value;
        changed.add(e.key);
      } catch (_) {
        // An option this libmpv build doesn't know: skip it rather than stop playback.
      }
    }
    return changed.isEmpty ? '' : changed.map((k) => '$k=${_shortValue(k, options[k]!)}').join(' ');
  }

  static String _shortValue(String key, String v) =>
      switch (key) {
        'glsl-shaders' => v.isEmpty ? 'off' : 'sharpen',
        'demuxer-cache-dir' => 'app cache',
        _ => v.length > 40 ? '${v.substring(0, 40)}…' : v,
      };

  /// Forgets what was applied, so the next [apply] sends every option again. Used after
  /// a retry, because some options were changed outside this class.
  void forgetApplied() => _applied.clear();

  static Future<String> _shaderFile(double strength) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/kiba_sharpen_${(strength * 1000).round()}.glsl');
    if (!await file.exists()) await file.writeAsString(sharpenShader(strength));
    return file.path;
  }

  /// What the player is doing right now, for the info panel.
  Future<PlaybackInfo> info() async {
    final native = _native;
    Future<String> get(String p) async {
      if (native == null) return '';
      try {
        return await native.getProperty(p);
      } catch (_) {
        return '';
      }
    }

    return PlaybackInfo(
      videoCodec: await get('video-codec'),
      hwdecCurrent: await get('hwdec-current'),
      resolution: '${await get('video-params/w')}x${await get('video-params/h')}',
      fps: await get('container-fps'),
      audioCodec: await get('audio-codec-name'),
      audioIn: await get('audio-params/hr-channels'),
      audioOut: await get('audio-out-params/hr-channels'),
      audioOutFormat: await get('audio-out-params/format'),
      sampleRate: await get('audio-out-params/samplerate'),
      container: await get('file-format'),
      videoBitrate: await get('video-bitrate'),
      audioBitrate: await get('audio-bitrate'),
      gamma: await get('video-params/gamma'),
      primaries: await get('video-params/primaries'),
      pixelFormat: await get('video-params/pixelformat'),
      bufferSeconds: await get('demuxer-cache-duration'),
      bufferBytes: await get('demuxer-cache-state/fw-bytes'),
      droppedFrames: await get('frame-drop-count'),
      decoderDrops: await get('decoder-frame-drop-count'),
      mediaTitle: await get('media-title'),
    );
  }
}

class PlaybackInfo {
  const PlaybackInfo({
    required this.videoCodec,
    required this.hwdecCurrent,
    required this.resolution,
    required this.fps,
    required this.audioCodec,
    required this.audioIn,
    required this.audioOut,
    required this.audioOutFormat,
    required this.sampleRate,
    this.container = '',
    this.videoBitrate = '',
    this.audioBitrate = '',
    this.gamma = '',
    this.primaries = '',
    this.pixelFormat = '',
    this.bufferSeconds = '',
    this.bufferBytes = '',
    this.droppedFrames = '',
    this.decoderDrops = '',
    this.mediaTitle = '',
  });

  final String container;
  final String videoBitrate;
  final String audioBitrate;
  final String gamma;
  final String primaries;
  final String pixelFormat;
  final String bufferSeconds;
  final String bufferBytes;
  final String droppedFrames;
  final String decoderDrops;
  final String mediaTitle;

  /// SDR, HDR10 (PQ), HLG.
  String get dynamicRange => switch (gamma) {
        'pq' => 'HDR10 (PQ)',
        'hlg' => 'HLG',
        '' => '',
        _ => 'SDR',
      };

  static String kbps(String bitsPerSecond) {
    final v = double.tryParse(bitsPerSecond);
    if (v == null || v <= 0) return '';
    return v >= 1e6 ? '${(v / 1e6).toStringAsFixed(1)} Mb/s' : '${(v / 1e3).round()} kb/s';
  }

  String get bufferLabel {
    final secs = double.tryParse(bufferSeconds);
    final bytes = double.tryParse(bufferBytes);
    if (secs == null && bytes == null) return '';
    final parts = <String>[
      if (secs != null) '${secs.toStringAsFixed(1)} s',
      if (bytes != null) '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB',
    ];
    return parts.join('  ');
  }

  final String videoCodec;
  final String hwdecCurrent;
  final String resolution;
  final String fps;
  final String audioCodec;
  final String audioIn;
  final String audioOut;
  final String audioOutFormat;
  final String sampleRate;

  String get decoderLabel {
    if (hwdecCurrent.isEmpty || hwdecCurrent == 'no') return 'Software';
    return hwdecCurrent.contains('copy') ? 'Hardware+ ($hwdecCurrent)' : 'Hardware ($hwdecCurrent)';
  }

  bool get isPassthrough => audioOutFormat.startsWith('spdif');
}
