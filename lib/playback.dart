import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'launch_request.dart';
import 'mpv_options.dart';
import 'player_engine.dart';
import 'settings.dart';

/// One log line from an engine.
typedef EngineLog = ({String level, String prefix, String text});

/// What the player screen needs from a playback engine. Both engines speak media_kit's
/// track types, so the menus and pickers work the same way for each.
abstract class Playback {
  /// Short label for the decoder button: HW, HW+, SW or EXO.
  String get badge;
  bool get isMpv;

  Duration get position;
  Duration get duration;
  bool get playing;
  bool get buffering;
  double get rate;
  int? get width;
  int? get height;
  Tracks get tracks;
  Track get track;

  Stream<bool> get completedStream;
  Stream<String> get errorStream;
  Stream<EngineLog> get logStream;
  Stream<bool> get playingStream;
  Stream<bool> get bufferingStream;
  Stream<Duration> get durationStream;
  Stream<Duration> get positionStream;
  Stream<int?> get widthStream;
  Stream<int?> get heightStream;
  Stream<double> get rateStream;
  Stream<Track> get trackStream;
  Stream<Tracks> get tracksStream;

  Future<void> open(LaunchRequest request, {Duration? start, bool play = true});
  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause() => playing ? pause() : play();
  Future<void> seek(Duration to);
  Future<void> setRate(double rate);
  Future<void> setVideoTrack(VideoTrack t);
  Future<void> setAudioTrack(AudioTrack t);
  Future<void> setSubtitleTrack(SubtitleTrack t);

  /// Loads a subtitle file (from the request or a search) and switches to it.
  Future<void> addSubtitleFile(String path, {String? title, String? language});

  /// Moves subtitles later (positive) or earlier, in seconds. Returns the new value.
  Future<double> subtitleDelay([double? set]);

  /// Applies settings that can change while playing. Returns what changed, for the log.
  Future<String> applySettings(PlayerSettings s);

  Future<PlaybackInfo> info();

  /// The picture, with subtitles drawn in the user's style.
  Widget view({required BoxFit fit, double? aspectRatio, required SubtitleViewConfiguration subtitles});

  Future<void> dispose();
}

// ---------------------------------------------------------------------------------------------
// mpv (media_kit)
// ---------------------------------------------------------------------------------------------

class MpvPlayback extends Playback {
  MpvPlayback({required this.decoder, required PlayerSettings settings}) {
    player = Player(
      configuration: PlayerConfiguration(
        title: 'KibaPlayer',
        logLevel: MPVLogLevel.warn,
        bufferSize: settings.buffer.megabytesFor(PlayerEngine.deviceRamMb) * 1024 * 1024,
        protocolWhitelist: const [
          'file', 'fd', 'content', 'tcp', 'tls', 'udp', 'rtp', 'http', 'https',
          'crypto', 'data', 'hls', 'rtsp', 'rtmp', 'rtmps', 'httpproxy',
        ],
      ),
    );
    // The video output is fixed for the controller's life, so a decoder change reopens the
    // player screen.
    video = VideoController(
      player,
      configuration: VideoControllerConfiguration(vo: voFor(decoder), hwdec: hwdecFor(decoder)),
    );
    engine = PlayerEngine(player, decoder: decoder);
  }

  final VideoDecoder decoder;
  late final Player player;
  late final VideoController video;
  late final PlayerEngine engine;
  SubtitleTrack? _loadedSubtitle;

  NativePlayer? get _native => player.platform is NativePlayer ? player.platform as NativePlayer : null;

  @override
  String get badge => decoder.badge;
  @override
  bool get isMpv => true;

  @override
  Duration get position => player.state.position;
  @override
  Duration get duration => player.state.duration;
  @override
  bool get playing => player.state.playing;
  @override
  bool get buffering => player.state.buffering;
  @override
  double get rate => player.state.rate;
  @override
  int? get width => player.state.width;
  @override
  int? get height => player.state.height;
  @override
  Tracks get tracks => player.state.tracks;
  @override
  Track get track {
    final current = player.state.track;
    final loaded = _loadedSubtitle;
    // media_kit keeps the file path for the current track after sub-add.
    // The track list uses mpv's numeric ID for the same subtitle.
    if ((current.subtitle.uri || current.subtitle.data) && loaded != null) {
      return current.copyWith(subtitle: loaded);
    }
    return current;
  }

  @override
  Stream<bool> get completedStream => player.stream.completed;
  @override
  Stream<String> get errorStream => player.stream.error;
  @override
  Stream<EngineLog> get logStream =>
      player.stream.log.map((l) => (level: l.level, prefix: l.prefix, text: l.text.trim()));
  @override
  Stream<bool> get playingStream => player.stream.playing;
  @override
  Stream<bool> get bufferingStream => player.stream.buffering;
  @override
  Stream<Duration> get durationStream => player.stream.duration;
  @override
  Stream<Duration> get positionStream => player.stream.position;
  @override
  Stream<int?> get widthStream => player.stream.width;
  @override
  Stream<int?> get heightStream => player.stream.height;
  @override
  Stream<double> get rateStream => player.stream.rate;
  @override
  Stream<Track> get trackStream => player.stream.track;
  @override
  Stream<Tracks> get tracksStream => player.stream.tracks;

  @override
  Future<void> open(LaunchRequest request, {Duration? start, bool play = true}) async {
    _loadedSubtitle = null;
    await player.open(
      Media(request.uri, httpHeaders: request.headers.isEmpty ? null : request.headers, start: start),
      play: play,
    );
    for (final sub in request.subtitles) {
      if (request.enabledSubtitle == null || request.enabledSubtitle == sub.uri) {
        await setSubtitleTrack(SubtitleTrack.uri(sub.uri, title: sub.name));
        break;
      }
    }
  }

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> playOrPause() => player.playOrPause();
  @override
  Future<void> seek(Duration to) => player.seek(to);
  @override
  Future<void> setRate(double rate) => player.setRate(rate);
  @override
  Future<void> setVideoTrack(VideoTrack t) => player.setVideoTrack(t);
  @override
  Future<void> setAudioTrack(AudioTrack t) => player.setAudioTrack(t);
  @override
  Future<void> setSubtitleTrack(SubtitleTrack t) async {
    _loadedSubtitle = null;
    await player.setSubtitleTrack(t);
    if (!t.uri && !t.data) return;
    final id = await _native?.getProperty('sid');
    if (id != null && int.tryParse(id) != null && player.state.track.subtitle == t) {
      _loadedSubtitle = SubtitleTrack(id, t.title, t.language);
    }
  }

  @override
  Future<void> addSubtitleFile(String path, {String? title, String? language}) =>
      setSubtitleTrack(SubtitleTrack.uri(path, title: title, language: language));

  @override
  Future<double> subtitleDelay([double? set]) async {
    final n = _native;
    if (n == null) return 0;
    try {
      if (set != null) await n.setProperty('sub-delay', set.toStringAsFixed(1));
      return double.tryParse(await n.getProperty('sub-delay')) ?? 0;
    } catch (_) {
      return set ?? 0;
    }
  }

  @override
  Future<String> applySettings(PlayerSettings s) => engine.apply(s);

  @override
  Future<PlaybackInfo> info() => engine.info();

  @override
  Widget view({required BoxFit fit, double? aspectRatio, required SubtitleViewConfiguration subtitles}) => Video(
        controller: video,
        controls: NoVideoControls,
        fit: fit,
        aspectRatio: aspectRatio,
        subtitleViewConfiguration: subtitles,
      );

  @override
  Future<void> dispose() => player.dispose();
}

// ---------------------------------------------------------------------------------------------
// ExoPlayer (Media3, native side in ExoController.kt)
// ---------------------------------------------------------------------------------------------

class ExoPlayback extends Playback {
  // ignore: prefer_initializing_formals
  ExoPlayback({required PlayerSettings settings}) : _settings = settings {
    _sub = _events.receiveBroadcastStream().listen(_onEvent, onError: (Object e) {
      _error.add('ExoPlayer: $e');
    });
  }

  static const _channel = MethodChannel('kibaplayer/exo');
  static const _events = EventChannel('kibaplayer/exo/events');

  final PlayerSettings _settings;
  StreamSubscription? _sub;
  final _textureId = Completer<int>();
  bool _created = false;
  bool _disposed = false;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffered = Duration.zero;
  bool _playing = false;
  bool _buffering = false;
  double _rate = 1;
  int? _width;
  int? _height;
  Tracks _tracks = const Tracks();
  Track _track = const Track();
  final _cue = ValueNotifier<String>('');

  final _completed = StreamController<bool>.broadcast();
  final _error = StreamController<String>.broadcast();
  final _log = StreamController<EngineLog>.broadcast();
  final _playingC = StreamController<bool>.broadcast();
  final _bufferingC = StreamController<bool>.broadcast();
  final _durationC = StreamController<Duration>.broadcast();
  final _positionC = StreamController<Duration>.broadcast();
  final _widthC = StreamController<int?>.broadcast();
  final _heightC = StreamController<int?>.broadcast();
  final _rateC = StreamController<double>.broadcast();
  final _trackC = StreamController<Track>.broadcast();
  final _tracksC = StreamController<Tracks>.broadcast();

  @override
  String get badge => 'EXO';
  @override
  bool get isMpv => false;

  @override
  Duration get position => _position;
  @override
  Duration get duration => _duration;
  @override
  bool get playing => _playing;
  @override
  bool get buffering => _buffering;
  @override
  double get rate => _rate;
  @override
  int? get width => _width;
  @override
  int? get height => _height;
  @override
  Tracks get tracks => _tracks;
  @override
  Track get track => _track;

  @override
  Stream<bool> get completedStream => _completed.stream;
  @override
  Stream<String> get errorStream => _error.stream;
  @override
  Stream<EngineLog> get logStream => _log.stream;
  @override
  Stream<bool> get playingStream => _playingC.stream;
  @override
  Stream<bool> get bufferingStream => _bufferingC.stream;
  @override
  Stream<Duration> get durationStream => _durationC.stream;
  @override
  Stream<Duration> get positionStream => _positionC.stream;
  @override
  Stream<int?> get widthStream => _widthC.stream;
  @override
  Stream<int?> get heightStream => _heightC.stream;
  @override
  Stream<double> get rateStream => _rateC.stream;
  @override
  Stream<Track> get trackStream => _trackC.stream;
  @override
  Stream<Tracks> get tracksStream => _tracksC.stream;

  Future<void> _ensureCreated() async {
    if (_created) return;
    _created = true;
    final lang = _settings.subtitleLanguage;
    final slang = subtitleSlang(lang, PlayerEngine.systemLanguage)
        .split(',')
        .where((c) => c.length == 2 || c.length == 3)
        .toList();
    final id = await _channel.invokeMethod<int>('create', {
      'bufferSeconds': _settings.buffer.seconds,
      'bufferBytes': _settings.buffer.megabytesFor(PlayerEngine.deviceRamMb) * 1024 * 1024,
      'textLanguages': slang,
      'textOff': lang == 'none',
    });
    _textureId.complete(id ?? -1);
  }

  @override
  Future<void> open(LaunchRequest request, {Duration? start, bool play = true}) async {
    await _ensureCreated();
    await _channel.invokeMethod('open', {
      'uri': request.uri,
      'headers': request.headers,
      'startMs': start?.inMilliseconds ?? 0,
      'play': play,
      'subtitles': [for (final s in request.subtitles) s.uri],
    });
  }

  @override
  Future<void> play() => _channel.invokeMethod('play');
  @override
  Future<void> pause() => _channel.invokeMethod('pause');
  @override
  Future<void> seek(Duration to) => _channel.invokeMethod('seek', {'ms': to.inMilliseconds});
  @override
  Future<void> setRate(double rate) => _channel.invokeMethod('setRate', {'rate': rate});
  @override
  Future<void> setVideoTrack(VideoTrack t) => _channel.invokeMethod('selectTrack', {'kind': 'video', 'id': t.id});
  @override
  Future<void> setAudioTrack(AudioTrack t) => _channel.invokeMethod('selectTrack', {'kind': 'audio', 'id': t.id});
  @override
  Future<void> setSubtitleTrack(SubtitleTrack t) async {
    if (t.uri) return addSubtitleFile(t.id, title: t.title, language: t.language);
    await _channel.invokeMethod('selectTrack', {'kind': 'text', 'id': t.id});
    if (t.id == 'no') _cue.value = '';
  }

  @override
  Future<void> addSubtitleFile(String path, {String? title, String? language}) =>
      _channel.invokeMethod('addSubtitle', {'path': path, 'label': title, 'language': language});

  /// Not available on ExoPlayer (the timing dialog says so).
  @override
  Future<double> subtitleDelay([double? set]) async => 0;

  @override
  Future<String> applySettings(PlayerSettings s) async => '';

  @override
  Future<PlaybackInfo> info() async {
    Map<Object?, Object?> m;
    try {
      m = await _channel.invokeMapMethod<Object?, Object?>('info') ?? const {};
    } catch (_) {
      m = const {};
    }
    String g(String k) => '${m[k] ?? ''}';
    final passthrough = m['passthrough'] == true;
    return PlaybackInfo(
      videoCodec: g('videoCodec'),
      hwdecCurrent: g('decoder').isEmpty ? '' : 'exo ${g('decoder')}',
      resolution: g('resolution').isEmpty ? 'x' : g('resolution'),
      fps: g('fps'),
      audioCodec: g('audioCodec'),
      audioIn: g('audioChannels'),
      audioOut: passthrough ? '' : g('audioChannels'),
      audioOutFormat: passthrough ? 'spdif-${g('audioCodec')}' : 'pcm',
      sampleRate: g('sampleRate'),
      container: g('container'),
      videoBitrate: g('videoBitrate'),
      gamma: switch (g('range')) { 'HDR10 (PQ)' => 'pq', 'HLG' => 'hlg', '' => '', _ => 'bt.1886' },
      bufferSeconds: g('bufferSeconds'),
      droppedFrames: g('droppedFrames'),
    );
  }

  void _onEvent(Object? raw) {
    if (_disposed || raw is! Map) return;
    switch (raw['type']) {
      case 'state':
        final pos = Duration(milliseconds: (raw['position'] as num?)?.toInt() ?? 0);
        final dur = Duration(milliseconds: (raw['duration'] as num?)?.toInt() ?? 0);
        final playing = raw['playing'] == true;
        final buffering = raw['buffering'] == true;
        final rate = (raw['rate'] as num?)?.toDouble() ?? 1;
        final w = (raw['width'] as num?)?.toInt();
        final h = (raw['height'] as num?)?.toInt();
        _buffered = Duration(milliseconds: (raw['buffered'] as num?)?.toInt() ?? 0);
        _position = pos;
        _positionC.add(pos);
        if (dur != _duration) _durationC.add(_duration = dur);
        if (playing != _playing) _playingC.add(_playing = playing);
        if (buffering != _buffering) _bufferingC.add(_buffering = buffering);
        if (rate != _rate) _rateC.add(_rate = rate);
        if (w != _width && (w ?? 0) > 0) _widthC.add(_width = w);
        if (h != _height && (h ?? 0) > 0) _heightC.add(_height = h);
      case 'tracks':
        _setTracks(((raw['tracks'] as List?) ?? const []).whereType<Map>().toList());
      case 'cues':
        _cue.value = '${raw['text'] ?? ''}';
      case 'completed':
        _completed.add(true);
      case 'error':
        _error.add('${raw['message'] ?? 'ExoPlayer error'}');
      case 'log':
        _log.add((level: '${raw['level'] ?? 'info'}', prefix: 'exo', text: '${raw['text'] ?? ''}'));
    }
  }

  void _setTracks(List<Map> list) {
    final video = <VideoTrack>[];
    final audio = <AudioTrack>[];
    final subs = <SubtitleTrack>[];
    VideoTrack? v;
    AudioTrack? a;
    SubtitleTrack? s;
    for (final t in list) {
      final id = '${t['id']}';
      final lang = t['language'] as String?;
      final label = t['label'] as String?;
      final codec = t['codec'] as String?;
      final selected = t['selected'] == true;
      switch (t['kind']) {
        case 'video':
          final track = VideoTrack(id, label, lang,
              codec: codec,
              w: (t['width'] as num?)?.toInt(),
              h: (t['height'] as num?)?.toInt(),
              fps: (t['fps'] as num?)?.toDouble());
          video.add(track);
          if (selected) v = track;
        case 'audio':
          final track = AudioTrack(id, label, lang,
              codec: codec,
              channelscount: (t['channels'] as num?)?.toInt(),
              samplerate: (t['sampleRate'] as num?)?.toInt(),
              bitrate: (t['bitrate'] as num?)?.toInt());
          audio.add(track);
          if (selected) a = track;
        case 'text':
          final track = SubtitleTrack(id, label, lang, codec: codec);
          subs.add(track);
          if (selected) s = track;
      }
    }
    _tracks = Tracks(video: video, audio: audio, subtitle: subs);
    _track = Track(
      video: v ?? VideoTrack.auto(),
      audio: a ?? AudioTrack.auto(),
      subtitle: s ?? SubtitleTrack.no(),
    );
    _tracksC.add(_tracks);
    _trackC.add(_track);
  }

  @override
  Widget view({required BoxFit fit, double? aspectRatio, required SubtitleViewConfiguration subtitles}) {
    return FutureBuilder<int>(
      future: _textureId.future,
      builder: (context, snap) {
        final id = snap.data;
        if (id == null || id < 0) return const ColoredBox(color: Colors.black);
        final ratio = aspectRatio ?? ((_width ?? 0) > 0 && (_height ?? 0) > 0 ? _width! / _height! : 16 / 9);
        return Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Colors.black,
              child: FittedBox(
                fit: fit,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: 1000 * ratio,
                  height: 1000,
                  child: Texture(textureId: id, filterQuality: FilterQuality.medium),
                ),
              ),
            ),
            if (subtitles.visible)
              ValueListenableBuilder<String>(
                valueListenable: _cue,
                builder: (_, text, _) => text.isEmpty
                    ? const SizedBox.shrink()
                    : Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: subtitles.padding,
                          child: Text(text, textAlign: subtitles.textAlign, style: subtitles.style),
                        ),
                      ),
              ),
          ],
        );
      },
    );
  }

  /// Seconds read ahead, for the log.
  Duration get bufferedAhead => _buffered - _position;

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _sub?.cancel();
    try {
      await _channel.invokeMethod('dispose');
    } catch (_) {}
    for (final c in [
      _completed, _error, _log, _playingC, _bufferingC, _durationC, _positionC,
      _widthC, _heightC, _rateC, _trackC, _tracksC,
    ]) {
      await c.close();
    }
    _cue.dispose();
  }
}
