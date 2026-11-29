import 'settings.dart';

/// Turns [PlayerSettings] into libmpv properties.
///
/// Audio downmix notes:
/// When the output layout has fewer channels than the source (for example 5.1 to 2.1),
/// mpv converts with libswresample. Its matrix follows the ITU-R BS.775 downmix:
///   L = FL + c * FC + s * SL
///   R = FR + c * FC + s * SR
///   LFE stays on the LFE channel for 2.1, or is folded in at level b for stereo.
/// c follows Kodi's "Downmix: Center Mix Level": 10^((-3 dB + boost) / 20), boost -10..+30 dB.
/// s and b come from the Surround and Bass settings.
/// With 5.1 / 7.1 output there is no downmix, so the same boost is applied to the center
/// channel directly (equalizer on FC), for soundbars on eARC that do their own downmix.
/// "Maintain original volume" (Kodi's setting of the same name) keeps the full mix level;
/// turning it off scales the matrix down so the sum can never clip, at a lower volume.
Map<String, String> mpvOptionsFor(
  PlayerSettings s, {
  String? sharpenShaderPath,
  int deviceRamMb = 0,
  String systemLanguage = 'en',
}) {
  final o = <String, String>{};

  // ---- Video decoding ----
  o['hwdec'] = hwdecFor(s.videoDecoder);

  // ---- GPU scaling ----
  switch (s.scaling) {
    case ScalingQuality.fast:
      o['scale'] = 'bilinear';
      o['cscale'] = 'bilinear';
      o['dscale'] = 'bilinear';
      o['sigmoid-upscaling'] = 'no';
      o['correct-downscaling'] = 'no';
    case ScalingQuality.balanced:
      o['scale'] = 'spline36';
      o['cscale'] = 'spline36';
      o['dscale'] = 'mitchell';
      o['sigmoid-upscaling'] = 'yes';
      o['correct-downscaling'] = 'yes';
    case ScalingQuality.high:
      o['scale'] = 'ewa_lanczossharp';
      o['cscale'] = 'ewa_lanczossharp';
      o['dscale'] = 'mitchell';
      o['sigmoid-upscaling'] = 'yes';
      o['correct-downscaling'] = 'yes';
      o['scale-antiring'] = '0.6';
  }
  o['deband'] = s.deband ? 'yes' : 'no';
  o['glsl-shaders'] =
      (s.sharpen != SharpenLevel.off && sharpenShaderPath != null) ? sharpenShaderPath : '';

  // ---- Audio ----
  final spdif = <String>[
    if (s.passthroughAc3) 'ac3',
    if (s.passthroughEac3) 'eac3',
    if (s.passthroughDts) ...['dts', 'dts-hd'],
    if (s.passthroughTrueHd) 'truehd',
  ];
  o['audio-spdif'] = s.audioDecoding == AudioDecoding.passthrough ? spdif.join(',') : '';
  o['audio-channels'] = s.audioOutput.mpvChannels;
  o['audio-normalize-downmix'] = s.maintainVolume ? 'no' : 'yes';
  o['audio-swresample-o'] = [
    'center_mix_level=${_num(CenterMix.levelFor(s.centerMixDb))}',
    'surround_mix_level=${_num(s.surroundMix.level)}',
    'lfe_mix_level=${_num(s.audioOutput == AudioOutput.stereo ? s.bassInStereo.level : 0)}',
  ].join(',');

  // Multichannel output (eARC / receiver): no downmix happens, so boost the center channel
  // itself with a very wide equalizer band on FC only (the one audio filter in this libmpv build).
  o['af'] = s.audioOutput.multichannel && s.centerMixDb != 0
      ? 'lavfi=[equalizer=f=1000:t=o:w=10:g=${s.centerMixDb}:c=FC]'
      : '';

  // ---- Network buffer ----
  final mb = s.buffer.megabytesFor(deviceRamMb);
  o['cache'] = 'yes';
  o['cache-secs'] = '${s.buffer.seconds}';
  o['demuxer-readahead-secs'] = '${s.buffer.seconds}';
  o['demuxer-max-bytes'] = '${mb}MiB';
  o['demuxer-max-back-bytes'] = '${(mb / 4).round()}MiB';

  // ---- Subtitle track choice (drawing and style are done in Flutter) ----
  o['slang'] = subtitleSlang(s.subtitleLanguage, systemLanguage);
  o['sid'] = s.subtitleLanguage == 'none' ? 'no' : 'auto';
  o['sub-ass-override'] = s.overrideStyledSubtitles ? 'force' : 'scale';

  return o;
}

/// mpv hwdec for each decoder choice.
String hwdecFor(VideoDecoder d) => switch (d) {
      VideoDecoder.hardware => 'mediacodec',
      VideoDecoder.hardwarePlus => 'mediacodec-copy',
      VideoDecoder.software => 'no',
    };

/// mpv video output for each decoder choice. Real hardware decoding on Android needs
/// mediacodec_embed: frames go straight to the screen, so GPU shaders can't apply.
String voFor(VideoDecoder d) => d == VideoDecoder.hardware ? 'mediacodec_embed' : 'gpu';

/// Preferred subtitle languages for mpv's --slang, best match first.
String subtitleSlang(String setting, String systemLanguage) {
  if (setting == 'none') return '';
  final code = setting == 'system' ? systemLanguage.toLowerCase() : setting;
  final match = subtitleLanguages.where((l) => l.$1 == code).firstOrNull;
  final primary = match?.$3 ?? code;
  return primary.contains('en') ? primary : '$primary,en,eng';
}

String _num(double v) => v.toStringAsFixed(4);

/// An mpv user shader: contrast-adaptive sharpening on the GPU.
/// Sharpens fine detail more than strong edges, which avoids halos on upscaled IPTV video.
String sharpenShader(double strength) => '''
//!HOOK MAIN
//!BIND HOOKED
//!DESC KibaPlayer adaptive sharpen

#define STRENGTH ${strength.toStringAsFixed(3)}

vec4 hook() {
    vec4 c = HOOKED_texOff(vec2( 0.0,  0.0));
    vec3 n = HOOKED_texOff(vec2( 0.0, -1.0)).rgb;
    vec3 s = HOOKED_texOff(vec2( 0.0,  1.0)).rgb;
    vec3 e = HOOKED_texOff(vec2( 1.0,  0.0)).rgb;
    vec3 w = HOOKED_texOff(vec2(-1.0,  0.0)).rgb;

    vec3 mn = min(c.rgb, min(min(n, s), min(e, w)));
    vec3 mx = max(c.rgb, max(max(n, s), max(e, w)));

    // Less sharpening where local contrast is already high.
    vec3 amp = clamp(min(mn, vec3(1.0) - mx) / max(mx, vec3(1e-5)), 0.0, 1.0);
    amp = sqrt(amp);

    vec3 detail = c.rgb - (n + s + e + w) * 0.25;
    c.rgb = clamp(c.rgb + detail * amp * STRENGTH * 2.0, 0.0, 1.0);
    return c;
}
''';
