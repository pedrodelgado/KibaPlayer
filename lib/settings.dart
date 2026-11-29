import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How video frames are decoded.
enum VideoDecoder {
  /// HW: the device's hardware decoder (MediaCodec). Lowest power use.
  hardware('HW', 'Hardware',
      'The device\'s video chip draws the picture directly. Smoothest, handles 4K and HDR. '
          'GPU scaling, sharpening and debanding don\'t apply in this mode.'),

  /// HW+: hardware decoding, with frames copied back so every GPU effect applies.
  hardwarePlus('HW+', 'Hardware+',
      'Hardware decoding with frames copied to the GPU, so sharpening and scaling apply. '
          'Not supported by every chip; KibaPlayer falls back to Hardware if it fails.'),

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
      'ARC carries stereo PCM or a Dolby Digital bitstream. Recommended: pass Dolby Digital through to the '
          'soundbar, and send everything else as 5.1 so the TV mixes it down for ARC (usually sounds better '
          'than a stereo mix made by the player).'),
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
        arc => s.copyWith(
            connection: this,
            audioDecoding: AudioDecoding.passthrough,
            passthroughAc3: true,
            audioOutput: AudioOutput.fiveOne,
          ),
        tvSpeakers || optical => s.copyWith(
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


/// How much of the stream is read ahead. Larger rides out network drops, smaller starts faster.
enum BufferPreset {
  small('Small', 10, 'Starts fastest. About 10 seconds read ahead.'),
  normal('Normal', 30, 'About 30 seconds read ahead. Good for most connections.'),
  large('Large', 60, 'About a minute read ahead. Best for unstable Wi-Fi.');

  const BufferPreset(this.label, this.seconds, this.description);
  final String label;
  final int seconds;
  final String description;

  /// Read-ahead cap in MB, scaled to the device's memory so 1-2 GB sticks stay safe.
  int megabytesFor(int deviceRamMb) {
    final big = deviceRamMb <= 0 || deviceRamMb > 2600;
    final mid = deviceRamMb > 1400;
    return switch (this) {
      small => big ? 32 : 16,
      normal => big ? 64 : (mid ? 48 : 32),
      large => big ? 150 : (mid ? 96 : 64),
    };
  }
}

/// Which engine plays the video.
enum PlaybackEngine {
  mpv('mpv', 'Plays almost any file and stream. Supports GPU sharpening and scaling.'),
  exoplayer('ExoPlayer', 'Android\'s own player. Most compatible hardware decoding, HDR and Dolby Vision.');

  const PlaybackEngine(this.label, this.description);
  final String label;
  final String description;
}

enum SubtitleSize {
  small('Small', 0.85),
  normal('Normal', 1.0),
  large('Large', 1.25),
  extraLarge('Extra large', 1.55);

  const SubtitleSize(this.label, this.scale);
  final String label;
  final double scale;
}

enum SubtitleColor {
  white('White', 0xFFFFFFFF),
  yellow('Yellow', 0xFFFFE14D);

  const SubtitleColor(this.label, this.argb);
  final String label;
  final int argb;
}

enum SubtitleOutline {
  black('Black', 0xFF000000),
  white('White', 0xFFFFFFFF),
  none('None', 0x00000000);

  const SubtitleOutline(this.label, this.argb);
  final String label;
  final int argb;
}

enum SubtitleOutlineWidth {
  thin('Thin', 1.2),
  normal('Normal', 2.0),
  thick('Thick', 3.0);

  const SubtitleOutlineWidth(this.label, this.width);
  final String label;
  final double width;
}

/// Subtitle languages offered in settings: (code stored, label, mpv slang list).
const subtitleLanguages = <(String, String, String)>[
  ('system', 'System language', ''),
  ('en', 'English', 'en,eng'),
  ('fr', 'French', 'fr,fre,fra'),
  ('es', 'Spanish', 'es,spa'),
  ('pt', 'Portuguese', 'pt,por'),
  ('de', 'German', 'de,ger,deu'),
  ('it', 'Italian', 'it,ita'),
  ('nl', 'Dutch', 'nl,dut,nld'),
  ('ar', 'Arabic', 'ar,ara'),
  ('hi', 'Hindi', 'hi,hin'),
  ('tr', 'Turkish', 'tr,tur'),
  ('ru', 'Russian', 'ru,rus'),
  ('ja', 'Japanese', 'ja,jpn'),
  ('ko', 'Korean', 'ko,kor'),
  ('zh', 'Chinese', 'zh,chi,zho'),
  ('none', 'None (subtitles off)', ''),
];

/// Store builds turn the saved diagnostics log off by default (--dart-define=KIBA_STORE=true).
const bool kStoreBuild = bool.fromEnvironment('KIBA_STORE');

@immutable
class PlayerSettings {
  const PlayerSettings({
    this.videoDecoder = VideoDecoder.hardware,
    this.scaling = ScalingQuality.balanced,
    this.sharpen = SharpenLevel.off,
    this.deband = false,
    this.connection = AudioConnection.arc,
    this.audioDecoding = AudioDecoding.passthrough,
    this.passthroughAc3 = true,
    this.passthroughEac3 = false,
    this.passthroughDts = false,
    this.passthroughTrueHd = false,
    this.audioOutput = AudioOutput.fiveOne,
    this.centerMixDb = 0,
    this.surroundMix = SurroundMix.standard,
    this.bassInStereo = BassInStereo.mixIn,
    this.maintainVolume = true,
    this.seekStepSeconds = 10,
    this.seekPreview = true,
    this.hideDelaySeconds = 5,
    this.aspectMode = 'fitScreen',
    this.engine = PlaybackEngine.mpv,
    this.buffer = BufferPreset.normal,
    this.showStreamInfo = false,
    this.saveLog = !kStoreBuild,
    this.subtitleLanguage = 'system',
    this.subtitleSize = SubtitleSize.normal,
    this.subtitleColor = SubtitleColor.white,
    this.subtitleOutline = SubtitleOutline.black,
    this.subtitleOutlineWidth = SubtitleOutlineWidth.normal,
    this.subtitleBackground = false,
    this.subtitleLift = 0,
    this.overrideStyledSubtitles = false,
  });

  static const seekSteps = [5, 10, 15, 30, 60];
  static const hideDelays = [3, 5, 8, 10, 0]; // 0 = never hide
  static const subtitleLifts = [0, 5, 10, 15, 20];

  /// Seconds the controls stay up while playing. 0 means they stay until hidden.
  final int hideDelaySeconds;

  final PlaybackEngine engine;
  final BufferPreset buffer;

  /// Netflix-style stream details panel while the controls are up.
  final bool showStreamInfo;

  /// Keep the diagnostics log in a file so it survives crashes.
  final bool saveLog;

  /// 'system', 'none' or a language code from [subtitleLanguages].
  final String subtitleLanguage;
  final SubtitleSize subtitleSize;
  final SubtitleColor subtitleColor;
  final SubtitleOutline subtitleOutline;
  final SubtitleOutlineWidth subtitleOutlineWidth;
  final bool subtitleBackground;

  /// How far subtitles sit above the bottom, in percent of the screen height.
  final int subtitleLift;

  /// Apply the style to subtitles that carry their own (ASS/SSA) styling too.
  final bool overrideStyledSubtitles;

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
    PlaybackEngine? engine,
    BufferPreset? buffer,
    bool? showStreamInfo,
    bool? saveLog,
    String? subtitleLanguage,
    SubtitleSize? subtitleSize,
    SubtitleColor? subtitleColor,
    SubtitleOutline? subtitleOutline,
    SubtitleOutlineWidth? subtitleOutlineWidth,
    bool? subtitleBackground,
    int? subtitleLift,
    bool? overrideStyledSubtitles,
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
      engine: engine ?? this.engine,
      buffer: buffer ?? this.buffer,
      showStreamInfo: showStreamInfo ?? this.showStreamInfo,
      saveLog: saveLog ?? this.saveLog,
      subtitleLanguage: subtitleLanguage ?? this.subtitleLanguage,
      subtitleSize: subtitleSize ?? this.subtitleSize,
      subtitleColor: subtitleColor ?? this.subtitleColor,
      subtitleOutline: subtitleOutline ?? this.subtitleOutline,
      subtitleOutlineWidth: subtitleOutlineWidth ?? this.subtitleOutlineWidth,
      subtitleBackground: subtitleBackground ?? this.subtitleBackground,
      subtitleLift: subtitleLift ?? this.subtitleLift,
      overrideStyledSubtitles: overrideStyledSubtitles ?? this.overrideStyledSubtitles,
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
        'engine': engine.name,
        'buffer': buffer.name,
        'showStreamInfo': showStreamInfo,
        'saveLog': saveLog,
        'subtitleLanguage': subtitleLanguage,
        'subtitleSize': subtitleSize.name,
        'subtitleColor': subtitleColor.name,
        'subtitleOutline': subtitleOutline.name,
        'subtitleOutlineWidth': subtitleOutlineWidth.name,
        'subtitleBackground': subtitleBackground,
        'subtitleLift': subtitleLift,
        'overrideStyledSubtitles': overrideStyledSubtitles,
      };

  static PlayerSettings fromJson(Map<String, Object?> j) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.where((v) => v.name == name).firstOrNull ?? fallback;
    bool flag(Object? v, bool fallback) => v is bool ? v : fallback;
    const d = PlayerSettings();
    final language = j['subtitleLanguage']?.toString().trim().toLowerCase();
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
      engine: pick(PlaybackEngine.values, j['engine'], d.engine),
      buffer: pick(BufferPreset.values, j['buffer'], d.buffer),
      showStreamInfo: flag(j['showStreamInfo'], d.showStreamInfo),
      saveLog: flag(j['saveLog'], d.saveLog),
      subtitleLanguage: subtitleLanguages.where((l) => l.$1 == language).firstOrNull?.$1 ?? d.subtitleLanguage,
      subtitleSize: pick(SubtitleSize.values, j['subtitleSize'], d.subtitleSize),
      subtitleColor: pick(SubtitleColor.values, j['subtitleColor'], d.subtitleColor),
      subtitleOutline: pick(SubtitleOutline.values, j['subtitleOutline'], d.subtitleOutline),
      subtitleOutlineWidth: pick(SubtitleOutlineWidth.values, j['subtitleOutlineWidth'], d.subtitleOutlineWidth),
      subtitleBackground: flag(j['subtitleBackground'], d.subtitleBackground),
      subtitleLift: subtitleLifts.contains(j['subtitleLift']) ? j['subtitleLift'] as int : d.subtitleLift,
      overrideStyledSubtitles: flag(j['overrideStyledSubtitles'], d.overrideStyledSubtitles),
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
