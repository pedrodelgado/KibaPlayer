import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How video frames are decoded.
enum VideoDecoder {
  /// HW: the device's hardware decoder (MediaCodec). Lowest power use.
  hardware('HW', 'Hardware', 'Uses the device\'s video chip. Smoothest and coolest running.'),

  /// HW+: hardware decoding, with frames copied back so every GPU effect applies.
  hardwarePlus('HW+', 'Hardware+',
      'Hardware decoding with full support for sharpening and other picture effects.'),

  /// SW: libmpv/FFmpeg software decoding. Plays almost anything, uses more battery.
  software('SW', 'Software', 'Decodes on the processor. Use it when a stream won\'t play in hardware.');

  const VideoDecoder(this.badge, this.label, this.description);
  final String badge;
  final String label;
  final String description;
}

/// GPU scaling quality used when resizing video to the screen.
enum ScalingQuality {
  fast('Fast', 'Bilinear. Lightest on older TV boxes.'),
  balanced('Balanced', 'Spline36. Sharp with no extra load on most devices.'),
  high('High', 'EWA Lanczos Sharp with sigmoid upscaling. Best detail, needs a strong GPU.');

  const ScalingQuality(this.label, this.description);
  final String label;
  final String description;
}

enum SharpenLevel {
  off('Off', 0),
  low('Low', 0.25),
  medium('Medium', 0.5),
  high('High', 0.8);

  const SharpenLevel(this.label, this.strength);
  final String label;
  final double strength;
}

/// Who decodes Dolby / DTS audio.
enum AudioDecoding {
  /// KibaPlayer decodes everything to PCM, so downmixing always applies.
  software('Decode in KibaPlayer',
      'KibaPlayer decodes all audio, so your channel and dialogue settings always apply.'),

  /// Dolby and DTS are sent untouched to the TV, soundbar or receiver (HDMI/S/PDIF passthrough).
  passthrough('Passthrough to receiver',
      'Sends Dolby and DTS untouched to your soundbar or receiver, which decodes them itself. '
          'Channel and dialogue settings then only apply to other formats like AAC.');

  const AudioDecoding(this.label, this.description);
  final String label;
  final String description;
}

/// The speaker layout KibaPlayer outputs.
enum AudioOutput {
  auto('Auto', 'auto-safe', 'Whatever the device reports it can play.'),
  stereo('Stereo (2.0)', 'stereo', 'Center and surrounds mixed into left and right. Works over ARC and '
      'optical. A 2.1 soundbar still sends the bass to its subwoofer.'),
  twoOne('2.1', '2.1', 'Left, right and subwoofer as separate PCM channels. Needs a TV and soundbar that '
      'accept 3-channel PCM (eARC or a direct HDMI receiver). Over ARC use Stereo instead.'),
  fiveOne('5.1', '5.1', 'Six PCM channels, no downmix. Needs eARC or HDMI to a receiver. The center '
      'boost still works: it raises the center channel before sending.'),
  sevenOne('7.1', '7.1', 'Full surround, no downmix.');

  const AudioOutput(this.label, this.mpvChannels, this.description);
  final String label;
  final String mpvChannels;
  final String description;

  bool get downmixes => this == stereo || this == twoOne;
  bool get multichannel => this == fiveOne || this == sevenOne;
}

/// Center (dialogue) mix level for downmixing, in dB relative to the -3 dB default.
/// Same model as Kodi's "Downmix: Center Mix Level" slider: -10 to +30 dB in 1 dB steps.
class CenterMix {
  static const int minDb = -10;
  static const int maxDb = 30;
  static const double defaultDb = -3.0103; // ITU / Dolby: 1/sqrt(2)

  /// Linear level handed to libswresample's center_mix_level.
  static double levelFor(int boostDb) =>
      math.pow(10, (defaultDb + boostDb) / 20).toDouble();

  static String label(int boostDb) {
    if (boostDb == 0) return '0 dB (standard)';
    final sign = boostDb > 0 ? '+' : '';
    return '$sign$boostDb dB${boostDb > 0 ? ' (dialogue boost)' : ''}';
  }
}

/// How the TV / box reaches the sound system. Picking one applies recommended settings.
enum AudioConnection {
  tvSpeakers('TV speakers', 'Decode everything, stereo out.'),
  arc('Soundbar via HDMI ARC',
      'ARC carries only stereo PCM, or a Dolby Digital bitstream (most ARC soundbars, like the JBL Bar 2.1, '
          'take Dolby Digital but not DTS or Dolby Digital Plus). Recommended: decode in KibaPlayer to stereo '
          'with your center boost; the soundbar still sends bass to its subwoofer.'),
  earc('Soundbar via HDMI eARC',
      'eARC carries multichannel PCM. Recommended: decode in KibaPlayer and send 5.1 with your center '
          'boost applied to the center channel; the soundbar does the rest.'),
  optical('Optical (S/PDIF)', 'Same limits as ARC: stereo PCM or a Dolby / DTS bitstream.'),
  receiver('AV receiver via HDMI', 'Full multichannel PCM, and passthrough of every format.');

  const AudioConnection(this.label, this.description);
  final String label;
  final String description;

  /// Recommended settings for this connection. Keeps the center boost and other personal choices.
  PlayerSettings applyTo(PlayerSettings s) => switch (this) {
        tvSpeakers || arc || optical => s.copyWith(
            connection: this,
            audioDecoding: AudioDecoding.software,
            audioOutput: AudioOutput.stereo,
            bassInStereo: BassInStereo.mixIn,
          ),
        earc => s.copyWith(
            connection: this,
            audioDecoding: AudioDecoding.software,
            audioOutput: AudioOutput.fiveOne,
          ),
        receiver => s.copyWith(
            connection: this,
            audioOutput: AudioOutput.auto,
          ),
      };
}

enum SurroundMix {
  standard('Standard (-3 dB)', 0.7071),
  reduced('Reduced (-6 dB)', 0.5),
  low('Low (-9 dB)', 0.3548);

  const SurroundMix(this.label, this.level);
  final String label;
  final double level;
}

/// What happens to the LFE (subwoofer) channel when the output has no subwoofer.
enum BassInStereo {
  mixIn('Mix into left and right', 0.7071),
  drop('Drop it', 0.0);

  const BassInStereo(this.label, this.level);
  final String label;
  final double level;
}

@immutable
class PlayerSettings {
  const PlayerSettings({
    this.videoDecoder = VideoDecoder.hardware,
    this.scaling = ScalingQuality.balanced,
    this.sharpen = SharpenLevel.off,
    this.deband = false,
    this.connection = AudioConnection.arc,
    this.audioDecoding = AudioDecoding.software,
    this.passthroughAc3 = true,
    this.passthroughEac3 = false,
    this.passthroughDts = false,
    this.passthroughTrueHd = false,
    this.audioOutput = AudioOutput.stereo,
    this.centerMixDb = 0,
    this.surroundMix = SurroundMix.standard,
    this.bassInStereo = BassInStereo.mixIn,
    this.maintainVolume = true,
    this.seekStepSeconds = 10,
    this.seekPreview = true,
    this.hideDelaySeconds = 5,
    this.aspectMode = 'fitScreen',
  });

  static const seekSteps = [5, 10, 15, 30, 60];
  static const hideDelays = [3, 5, 8, 10];

  /// Seconds the controls stay up while playing.
  final int hideDelaySeconds;

  /// Last aspect mode chosen (AspectMode name). New files open in this mode.
  final String aspectMode;

  final VideoDecoder videoDecoder;
  final ScalingQuality scaling;
  final SharpenLevel sharpen;
  final bool deband;

  final AudioConnection connection;
  final AudioDecoding audioDecoding;
  final bool passthroughAc3;
  final bool passthroughEac3;
  final bool passthroughDts;
  final bool passthroughTrueHd;
  final AudioOutput audioOutput;
  final int centerMixDb;
  final SurroundMix surroundMix;
  final BassInStereo bassInStereo;
  final bool maintainVolume;

  /// Jump size for Left/Right and double-tap.
  final int seekStepSeconds;

  /// Show thumbnails while seeking (opens a second connection to the stream).
  final bool seekPreview;

  PlayerSettings copyWith({
    VideoDecoder? videoDecoder,
    ScalingQuality? scaling,
    SharpenLevel? sharpen,
    bool? deband,
    AudioConnection? connection,
    AudioDecoding? audioDecoding,
    bool? passthroughAc3,
    bool? passthroughEac3,
    bool? passthroughDts,
    bool? passthroughTrueHd,
    AudioOutput? audioOutput,
    int? centerMixDb,
    SurroundMix? surroundMix,
    BassInStereo? bassInStereo,
    bool? maintainVolume,
    int? seekStepSeconds,
    bool? seekPreview,
    int? hideDelaySeconds,
    String? aspectMode,
  }) {
    return PlayerSettings(
      videoDecoder: videoDecoder ?? this.videoDecoder,
      scaling: scaling ?? this.scaling,
      sharpen: sharpen ?? this.sharpen,
      deband: deband ?? this.deband,
      connection: connection ?? this.connection,
      audioDecoding: audioDecoding ?? this.audioDecoding,
      passthroughAc3: passthroughAc3 ?? this.passthroughAc3,
      passthroughEac3: passthroughEac3 ?? this.passthroughEac3,
      passthroughDts: passthroughDts ?? this.passthroughDts,
      passthroughTrueHd: passthroughTrueHd ?? this.passthroughTrueHd,
      audioOutput: audioOutput ?? this.audioOutput,
      centerMixDb: (centerMixDb ?? this.centerMixDb).clamp(CenterMix.minDb, CenterMix.maxDb),
      surroundMix: surroundMix ?? this.surroundMix,
      bassInStereo: bassInStereo ?? this.bassInStereo,
      maintainVolume: maintainVolume ?? this.maintainVolume,
      seekStepSeconds: seekStepSeconds ?? this.seekStepSeconds,
      seekPreview: seekPreview ?? this.seekPreview,
      hideDelaySeconds: hideDelaySeconds ?? this.hideDelaySeconds,
      aspectMode: aspectMode ?? this.aspectMode,
    );
  }

  Map<String, Object> toJson() => {
        'videoDecoder': videoDecoder.name,
        'scaling': scaling.name,
        'sharpen': sharpen.name,
        'deband': deband,
        'connection': connection.name,
        'audioDecoding': audioDecoding.name,
        'passthroughAc3': passthroughAc3,
        'passthroughEac3': passthroughEac3,
        'passthroughDts': passthroughDts,
        'passthroughTrueHd': passthroughTrueHd,
        'audioOutput': audioOutput.name,
        'centerMixDb': centerMixDb,
        'surroundMix': surroundMix.name,
        'bassInStereo': bassInStereo.name,
        'maintainVolume': maintainVolume,
        'seekStepSeconds': seekStepSeconds,
        'seekPreview': seekPreview,
        'hideDelaySeconds': hideDelaySeconds,
        'aspectMode': aspectMode,
      };

  static PlayerSettings fromJson(Map<String, Object?> j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.where((v) => v.name == name).firstOrNull ?? fallback;
    bool flag(Object? v, bool fallback) => v is bool ? v : fallback;
    const d = PlayerSettings();
    return PlayerSettings(
      videoDecoder: pick(VideoDecoder.values, j['videoDecoder'], d.videoDecoder),
      scaling: pick(ScalingQuality.values, j['scaling'], d.scaling),
      sharpen: pick(SharpenLevel.values, j['sharpen'], d.sharpen),
      deband: flag(j['deband'], d.deband),
      connection: pick(AudioConnection.values, j['connection'], d.connection),
      audioDecoding: pick(AudioDecoding.values, j['audioDecoding'], d.audioDecoding),
      passthroughAc3: flag(j['passthroughAc3'], d.passthroughAc3),
      passthroughEac3: flag(j['passthroughEac3'], d.passthroughEac3),
      passthroughDts: flag(j['passthroughDts'], d.passthroughDts),
      passthroughTrueHd: flag(j['passthroughTrueHd'], d.passthroughTrueHd),
      audioOutput: pick(AudioOutput.values, j['audioOutput'], d.audioOutput),
      centerMixDb: (j['centerMixDb'] is int ? j['centerMixDb'] as int : d.centerMixDb)
          .clamp(CenterMix.minDb, CenterMix.maxDb),
      surroundMix: pick(SurroundMix.values, j['surroundMix'], d.surroundMix),
      bassInStereo: pick(BassInStereo.values, j['bassInStereo'], d.bassInStereo),
      maintainVolume: flag(j['maintainVolume'], d.maintainVolume),
      seekStepSeconds: seekSteps.contains(j['seekStepSeconds']) ? j['seekStepSeconds'] as int : d.seekStepSeconds,
      seekPreview: flag(j['seekPreview'], d.seekPreview),
      hideDelaySeconds: hideDelays.contains(j['hideDelaySeconds']) ? j['hideDelaySeconds'] as int : d.hideDelaySeconds,
      aspectMode: j['aspectMode'] is String ? j['aspectMode'] as String : d.aspectMode,
    );
  }
}

/// Holds the current settings and saves every change.
class SettingsStore extends ValueNotifier<PlayerSettings> {
  SettingsStore._(super.value);

  static late final SettingsStore instance;
  static const _prefix = 'settings.';

  static Future<void> load() async {
    PlayerSettings settings = const PlayerSettings();
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = <String, Object?>{
        for (final k in prefs.getKeys().where((k) => k.startsWith(_prefix)))
          k.substring(_prefix.length): prefs.get(k),
      };
      settings = PlayerSettings.fromJson(map);
    } catch (_) {
      // Storage unavailable: run with defaults.
    }
    instance = SettingsStore._(settings);
  }

  Future<void> update(PlayerSettings Function(PlayerSettings s) change) async {
    value = change(value);
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final e in value.toJson().entries) {
        final v = e.value;
        if (v is bool) {
          await prefs.setBool('$_prefix${e.key}', v);
        } else if (v is int) {
          await prefs.setInt('$_prefix${e.key}', v);
        } else {
          await prefs.setString('$_prefix${e.key}', '$v');
        }
      }
    } catch (_) {}
  }
}
