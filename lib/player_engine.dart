import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'mpv_options.dart';
import 'settings.dart';

/// Applies [PlayerSettings] to a live libmpv player and reads back what it is really doing.
class PlayerEngine {
  PlayerEngine(this.player);

  final Player player;
  final Map<String, String> _applied = {};

  NativePlayer? get _native => player.platform is NativePlayer ? player.platform as NativePlayer : null;

  Future<void> apply(PlayerSettings s) async {
    final native = _native;
    if (native == null) return;
    final shader = s.sharpen == SharpenLevel.off ? null : await _shaderFile(s.sharpen.strength);
    final options = mpvOptionsFor(s, sharpenShaderPath: shader);
    for (final e in options.entries) {
      if (_applied[e.key] == e.value) continue;
      try {
        await native.setProperty(e.key, e.value);
        _applied[e.key] = e.value;
      } catch (_) {
        // An option this libmpv build doesn't know: skip it rather than stop playback.
      }
    }
  }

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
  });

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
