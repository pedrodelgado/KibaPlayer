import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/mpv_options.dart';
import 'package:kibaplayer/settings.dart';

Map<String, String> swr(Map<String, String> o) => {
      for (final kv in o['audio-swresample-o']!.split(','))
        kv.split('=')[0]: kv.split('=')[1],
    };

void main() {
  test('diagnostics file logging defaults off and keeps an explicit choice', () {
    expect(const PlayerSettings().saveLog, isFalse);
    expect(PlayerSettings.fromJson({}).saveLog, isFalse);
    expect(PlayerSettings.fromJson({'saveLog': true}).saveLog, isTrue);
  });

  test('saved uppercase subtitle language restores English', () {
    expect(PlayerSettings.fromJson({'subtitleLanguage': 'EN'}).subtitleLanguage, 'en');
  });

  test('default center level is the ITU -3 dB (1/sqrt 2)', () {
    expect(CenterMix.levelFor(0), closeTo(0.7071, 0.0001));
  });

  test('center boost follows Kodi: 10^((-3 dB + boost) / 20)', () {
    expect(CenterMix.levelFor(3), closeTo(0.9993, 0.001));
    expect(CenterMix.levelFor(6), closeTo(1.4109, 0.001));
    expect(CenterMix.levelFor(-10), closeTo(0.2236, 0.001));
  });

  test('5.1 to 2.1 with a +6 dB dialogue boost', () {
    final o = mpvOptionsFor(const PlayerSettings(audioOutput: AudioOutput.twoOne, centerMixDb: 6));
    expect(o['audio-channels'], '2.1');
    final m = swr(o);
    expect(double.parse(m['center_mix_level']!), closeTo(1.4109, 0.001));
    expect(m['surround_mix_level'], '0.7071');
    // 2.1 keeps its own LFE channel, so nothing is folded into left and right.
    expect(m['lfe_mix_level'], '0.0000');
  });

  test('stereo folds the subwoofer into left and right when asked', () {
    final o = mpvOptionsFor(const PlayerSettings(audioOutput: AudioOutput.stereo));
    expect(o['audio-channels'], 'stereo');
    expect(swr(o)['lfe_mix_level'], '0.7071');
    final dropped = mpvOptionsFor(
        const PlayerSettings(audioOutput: AudioOutput.stereo, bassInStereo: BassInStereo.drop));
    expect(swr(dropped)['lfe_mix_level'], '0.0000');
  });

  test('eARC 5.1 output boosts the center channel itself', () {
    final s = AudioConnection.earc.applyTo(const PlayerSettings(centerMixDb: 8));
    final o = mpvOptionsFor(s);
    expect(o['audio-channels'], '5.1');
    expect(o['af'], 'lavfi=[equalizer=f=1000:t=o:w=10:g=8:c=FC]');
    expect(mpvOptionsFor(s.copyWith(centerMixDb: 0))['af'], '');
  });

  test('ARC preset passes Dolby Digital through and sends the rest as 5.1 for the TV to mix', () {
    final s = AudioConnection.arc.applyTo(const PlayerSettings(
        centerMixDb: 6, audioOutput: AudioOutput.stereo, audioDecoding: AudioDecoding.software));
    expect(s.audioOutput, AudioOutput.fiveOne);
    expect(s.audioDecoding, AudioDecoding.passthrough);
    expect(s.passthroughAc3, true);
    expect(s.centerMixDb, 6);
    expect(mpvOptionsFor(s)['audio-spdif'], 'ac3');
    expect(mpvOptionsFor(s)['audio-channels'], '5.1');
  });

  test('TV speakers preset decodes to stereo with bass folded in', () {
    final s = AudioConnection.tvSpeakers.applyTo(const PlayerSettings(centerMixDb: 6));
    expect(s.audioOutput, AudioOutput.stereo);
    expect(s.audioDecoding, AudioDecoding.software);
    final o = mpvOptionsFor(s);
    expect(o['af'], '');
    expect(swr(o)['lfe_mix_level'], '0.7071');
  });

  test('maintain original volume maps to no normalisation', () {
    expect(mpvOptionsFor(const PlayerSettings())['audio-normalize-downmix'], 'no');
    expect(mpvOptionsFor(const PlayerSettings(maintainVolume: false))['audio-normalize-downmix'], 'yes');
  });

  test('passthrough only lists the enabled formats', () {
    final o = mpvOptionsFor(const PlayerSettings(
      audioDecoding: AudioDecoding.passthrough,
      passthroughEac3: true,
      passthroughDts: false,
      passthroughTrueHd: true,
    ));
    expect(o['audio-spdif'], 'ac3,eac3,truehd');
    expect(mpvOptionsFor(const PlayerSettings(audioDecoding: AudioDecoding.software))['audio-spdif'], '');
  });

  test('decoder modes', () {
    expect(mpvOptionsFor(const PlayerSettings())['hwdec'], 'mediacodec');
    expect(voFor(VideoDecoder.hardware), 'mediacodec_embed');
    expect(voFor(VideoDecoder.hardwarePlus), 'gpu');
    expect(mpvOptionsFor(const PlayerSettings(videoDecoder: VideoDecoder.hardwarePlus))['hwdec'],
        'mediacodec-copy');
    expect(mpvOptionsFor(const PlayerSettings(videoDecoder: VideoDecoder.software))['hwdec'], 'no');
  });

  test('sharpening only turns on with a shader path', () {
    const s = PlayerSettings(sharpen: SharpenLevel.medium);
    expect(mpvOptionsFor(s)['glsl-shaders'], '');
    expect(mpvOptionsFor(s, sharpenShaderPath: '/tmp/x.glsl')['glsl-shaders'], '/tmp/x.glsl');
    expect(sharpenShader(0.5), contains('#define STRENGTH 0.500'));
  });

  test('settings survive a save and reload, and bad values are clamped', () {
    const s = PlayerSettings(centerMixDb: 12, audioOutput: AudioOutput.stereo, maintainVolume: false);
    final back = PlayerSettings.fromJson(s.toJson());
    expect(back.centerMixDb, 12);
    expect(back.audioOutput, AudioOutput.stereo);
    expect(back.maintainVolume, false);
    expect(PlayerSettings.fromJson({'centerMixDb': 99}).centerMixDb, CenterMix.maxDb);
    expect(PlayerSettings.fromJson({'audioOutput': 'nonsense'}).audioOutput, AudioOutput.auto);
  });

  test('new settings survive a save and reload', () {
    const s = PlayerSettings(
      engine: PlaybackEngine.exoplayer,
      buffer: BufferPreset.large,
      showStreamInfo: true,
      subtitleLanguage: 'fr',
      subtitleColor: SubtitleColor.yellow,
      subtitleOutline: SubtitleOutline.white,
      hideDelaySeconds: 0,
    );
    final back = PlayerSettings.fromJson(s.toJson());
    expect(back.engine, PlaybackEngine.exoplayer);
    expect(back.buffer, BufferPreset.large);
    expect(back.showStreamInfo, true);
    expect(back.subtitleLanguage, 'fr');
    expect(back.subtitleColor, SubtitleColor.yellow);
    expect(back.subtitleOutline, SubtitleOutline.white);
    expect(back.hideDelaySeconds, 0);
  });

  test('buffer scales to device memory', () {
    expect(BufferPreset.large.megabytesFor(3000), 150);
    expect(BufferPreset.large.megabytesFor(2000), 96);
    expect(BufferPreset.large.megabytesFor(1000), 64);
    final o = mpvOptionsFor(const PlayerSettings(buffer: BufferPreset.small), deviceRamMb: 2000);
    expect(o['demuxer-max-bytes'], '16MiB');
    expect(o['cache-secs'], '10');
  });

  test('subtitle language preference', () {
    expect(subtitleSlang('system', 'fr'), 'fr,fre,fra,en,eng');
    expect(subtitleSlang('system', 'en'), 'en,eng');
    expect(subtitleSlang('es', 'en'), 'es,spa,en,eng');
    expect(mpvOptionsFor(const PlayerSettings(subtitleLanguage: 'none'))['sid'], 'no');
  });
}
