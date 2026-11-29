import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback.dart';

import 'diagnostics.dart';
import 'launch_request.dart';
import 'movie_hash.dart';
import 'opensubtitles.dart';
import 'mpv_options.dart';
import 'player_engine.dart';
import 'player_menu.dart';
import 'pro_billing.dart';
import 'resume_store.dart';
import 'settings.dart';
import 'settings_screen.dart';
import 'subtitle_search.dart';

/// How the picture fills the screen. Parent is the video's own shape and the reset choice.
enum AspectMode {
  fitScreen('Parent', BoxFit.contain, null),
  fill('Fill (crop)', BoxFit.cover, null),
  stretch('Stretch', BoxFit.fill, null),
  wide('16:9', BoxFit.contain, 16 / 9),
  classic('4:3', BoxFit.contain, 4 / 3);

  const AspectMode(this.label, this.boxFit, this.ratio);
  final String label;
  final BoxFit boxFit;
  final double? ratio;
}

const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

/// Full-screen player, Netflix style.
///
/// Remote control:
///   Playing, controls hidden:  OK pauses and shows the controls on the timeline.
///                              Left/Right show the timeline and seek. Up/Down show the controls.
///   Controls showing:          three rows. Top: start over (replay icon), decoder (HW), settings.
///                              Middle: timeline. Bottom: aspect ratio, speed, audio, subtitles,
///                              find subtitles, subtitle timing.
///                              Up/Down move between rows; Left/Right seek only on the timeline.
///                              OK on the timeline resumes (from the new spot if you moved it).
///   Back:                      closes a menu, then the controls; with nothing open, press it
///                              twice to leave the player.
///   Play/Pause key:            pauses or resumes without showing the controls.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.request,
    required this.launchedExternally,
    this.decoderOverride,
    this.engineOverride,
    this.startAt,
    this.skipResumePrompt = false,
  });

  final LaunchRequest request;

  /// True when another app opened us, so Back should return to it with a result.
  final bool launchedExternally;

  /// Decoder for this playback only (automatic fallback), instead of the saved setting.
  final VideoDecoder? decoderOverride;

  /// Engine for this playback only (fallback when one engine can't play the file).
  final PlaybackEngine? engineOverride;

  /// Start here instead of the request's position (reopen after a decoder change).
  final Duration? startAt;
  final bool skipResumePrompt;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  PlayerSettings get _settings => SettingsStore.instance.value;

  late final VideoDecoder _decoder = widget.decoderOverride ?? _settings.videoDecoder;

  late final PlaybackEngine _engineKind = widget.engineOverride ?? _settings.engine;

  /// The engine playing this video: mpv (with the decoder above) or ExoPlayer.
  late final Playback _player = _engineKind == PlaybackEngine.exoplayer
      ? ExoPlayback(settings: _settings)
      : MpvPlayback(decoder: _decoder, settings: _settings);

  final _rootFocus = FocusNode(debugLabel: 'player');
  final _hwFocus = FocusNode(debugLabel: 'hw');
  final _settingsFocus = FocusNode(debugLabel: 'settings');
  final _seekFocus = FocusNode(debugLabel: 'seek');
  final _aspectFocus = FocusNode(debugLabel: 'aspect');
  final _subtitlesFocus = FocusNode(debugLabel: 'subtitles');
  final _resumeFocus = FocusNode(debugLabel: 'resume');
  final _subs = <StreamSubscription>[];
  late LaunchRequest _request = widget.request;
  late String _title = _request.displayTitle;
  AspectMode _aspect = AspectMode.values
      .firstWhere((a) => a.name == SettingsStore.instance.value.aspectMode, orElse: () => AspectMode.fitScreen);
  double? _nativeRatio;
  bool _overlay = true;
  bool _completed = false;
  bool _closing = false;
  bool _restarting = false;
  bool _menuOpen = false;
  bool _loggedStream = false;
  String? _error;
  Timer? _hideTimer;
  bool _engineDisposed = false;

  // Back twice to exit.
  DateTime? _lastBack;
  bool _backHint = false;
  Timer? _backHintTimer;

  // Resume prompt.
  ResumePoint? _resume;
  int _resumeCountdown = 10;
  Timer? _resumeTimer;
  DateTime _lastResumeSave = DateTime.now();

  // Seeking with preview.
  Duration? _scrubTarget;
  Timer? _commitTimer;
  Timer? _flashTimer;
  String? _flash; // "+10s" / "-10s" after a double-tap
  int _repeat = 0;
  Duration _dragBase = Duration.zero;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _subs.addAll([
      _player.completedStream.listen((done) {
        if (done) {
          DiagLog.add('STATE completed');
          _completed = true;
          unawaited(ResumeStore.forget(_request.uri));
          _close();
        }
      }),
      _player.errorStream.listen(_onError),
      _player.logStream.listen((l) {
        if (l.level == 'warn' || l.level == 'error' || l.level == 'fatal' || l.prefix == 'exo') {
          DiagLog.add('${l.level.toUpperCase()} ${l.prefix}: ${l.text}');
        }
      }),
      _player.playingStream.listen((playing) {
        DiagLog.add('STATE ${playing ? 'playing' : 'paused'} at ${_player.position.inSeconds}s');
        if (!mounted) return;
        // Playback running again means an earlier error banner is stale.
        setState(() {
          if (playing) _error = null;
        });
        if (playing && _overlay) _restartHideTimer();
      }),
      _player.bufferingStream.listen((b) {
        if (b) DiagLog.add('STATE buffering at ${_player.position.inSeconds}s');
      }),
      _player.durationStream.listen((d) {
        if (d > Duration.zero && !_loggedStream) {
          _loggedStream = true;
          unawaited(_onStreamLoaded());
        }
      }),
      _player.positionStream.listen(_maybeSaveResume),
      _player.widthStream.listen((_) => _updateNativeRatio()),
      _player.heightStream.listen((_) => _updateNativeRatio()),
      _player.rateStream.listen((_) => mounted ? setState(() {}) : null),
      LaunchChannel.instance.incoming.listen((r) => _open(r, askResume: true)),
    ]);
    SettingsStore.instance.addListener(_applySettings);
    _seekFocus.addListener(_onSeekFocusChanged);
    _open(
      _request,
      startAt: widget.startAt,
      askResume: !widget.skipResumePrompt && widget.startAt == null,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_resume == null) _showOverlay();
    });
  }

  void _updateNativeRatio() {
    final w = _player.width ?? 0;
    final h = _player.height ?? 0;
    final r = w > 0 && h > 0 ? w / h : null;
    if (r != _nativeRatio && mounted) setState(() => _nativeRatio = r);
  }

  Future<void> _applySettings() async {
    // A settings change is a new attempt, so an old error banner no longer applies.
    if (mounted) setState(() => _error = null);
    final changed = await _player.applySettings(_settings);
    if (changed.isNotEmpty) DiagLog.add('APPLY $changed');
  }

  /// Logs what the stream is and how it is being played, once it has loaded.
  Future<void> _onStreamLoaded() async {
    final i = await _player.info();
    DiagLog.add('STREAM video=${i.videoCodec} ${i.resolution} ${i.fps}fps ${i.dynamicRange} '
        'decoder=${i.decoderLabel} container=${i.container} bitrate=${PlaybackInfo.kbps(i.videoBitrate)}');
    DiagLog.add('STREAM audio=${i.audioCodec} ${i.audioIn} out=${i.isPassthrough ? 'passthrough ${i.audioOutFormat}' : '${i.audioOut} ${i.sampleRate}Hz'}');
    // Use the title inside the file when the calling app sent none (IPTV Smarters sends
    // no extras at all).
    if ((_request.title ?? '').trim().isEmpty && _request.extras.isEmpty) {
      var t = i.mediaTitle.trim();
      if (t.isNotEmpty && Uri.tryParse(t)?.hasScheme == true) t = '';
      final fileName = LaunchRequest.cleanFileTitle(_request.uri);
      if (t.isNotEmpty) {
        // mpv falls back to the file name when there is no title tag.
        final looksLikeFile = LaunchRequest.cleanFileTitle('x://h/$t') == fileName || t == fileName;
        t = looksLikeFile ? fileName : t;
      } else {
        t = fileName;
      }
      DiagLog.add('TITLE ${t.isEmpty ? '(none)' : t} (file title tag ${i.mediaTitle.trim().isEmpty ? 'empty' : 'present'})');
      if (mounted && t.isNotEmpty && t != _title) setState(() => _title = t);
    }
  }

  // ---- Errors and decoder fallback ----

  /// Any playback error: log it, show it, and bring the controls back so the remote works.
  void _onError(String message) {
    DiagLog.add('ERROR: $message');
    if (!mounted || _restarting) return;
    final m = message.toLowerCase();
    final decoderProblem = m.contains('codec') || m.contains('decoder') || m.contains('video chain') ||
        m.contains('hwdec') || m.contains('vo:');
    if (!_player.isMpv && !_player.playing) {
      // ExoPlayer couldn't play it: try mpv for this video.
      _restartWith(VideoDecoder.hardware, reason: 'ExoPlayer failed', engine: PlaybackEngine.mpv);
      return;
    }
    if (decoderProblem && _player.isMpv) {
      // Hardware+ copies frames out of the decoder, which many MediaTek chips can't do: try
      // plain Hardware next, then software.
      if (_decoder == VideoDecoder.hardwarePlus) {
        _restartWith(VideoDecoder.hardware, reason: 'Hardware+ failed');
        return;
      }
      if (_decoder == VideoDecoder.hardware) {
        _restartWith(VideoDecoder.software, reason: 'Hardware failed');
        return;
      }
      // Already software: if the video is still playing, don't cover it.
      if (_player.playing) return;
    }
    setState(() => _error = message);
    _showOverlay();
  }

  /// Reopens this video at the same spot with another decoder. The video output has to
  /// change with it, so the whole player is rebuilt.
  void _restartWith(VideoDecoder decoder, {required String reason, bool remember = false, PlaybackEngine? engine}) {
    if (_restarting || !mounted) return;
    _restarting = true;
    final at = _player.position;
    final useEngine = engine ?? PlaybackEngine.mpv;
    DiagLog.add('DECODER $reason: reopening with ${useEngine == PlaybackEngine.exoplayer ? 'ExoPlayer' : decoder.label} '
        'at ${at.inSeconds}s');
    if (remember) {
      SettingsStore.instance.update((s) => s.copyWith(videoDecoder: decoder, engine: useEngine));
    }
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => PlayerScreen(
        request: _request,
        launchedExternally: widget.launchedExternally,
        decoderOverride: remember ? null : decoder,
        engineOverride: remember ? null : useEngine,
        startAt: at,
        skipResumePrompt: true,
      ),
    ));
  }

  /// Names the focused control for the diagnostics log. Debug labels are stripped in release.
  String _focusName() {
    final f = FocusManager.instance.primaryFocus;
    if (f == null) return 'none';
    if (f == _hwFocus) return 'hw';
    if (f == _settingsFocus) return 'settings';
    if (f == _seekFocus) return 'timeline';
    if (f == _aspectFocus) return 'aspect';
    if (f == _subtitlesFocus) return 'subtitles';
    if (f == _resumeFocus) return 'resume';
    if (f == _rootFocus) return 'root';
    return 'control';
  }

  // ---- Opening ----

  Future<void> _open(LaunchRequest request, {Duration? startAt, bool askResume = false}) async {
    // Keys only: values can identify the account. A few harmless ones are shown.
    const safe = {'title', 'position', 'duration', 'return_result', 'subs.name', 'season', 'episode', 'year'};
    if (request.extras.isEmpty) {
      DiagLog.add('LAUNCH no extras from ${request.caller ?? 'the calling app'}');
    }
    for (final e in request.extras.entries) {
      DiagLog.add('EXTRA ${e.key}${safe.contains(e.key) ? '=${e.value}' : ''}');
    }
    _loggedStream = false;
    setState(() {
      _request = request;
      _title = request.displayTitle;
      _error = null;
      _completed = false;
      _scrubTarget = null;
    });
    final changed = await _player.applySettings(_settings);
    DiagLog.add('OPEN ${DiagLog.redactUrl(request.uri)} engine=${_engineKind.label}'
        '${_player.isMpv ? ' decoder=${_decoder.label} vo=${voFor(_decoder)} hwdec=${hwdecFor(_decoder)}' : ''}');
    if (changed.isNotEmpty) DiagLog.add('APPLY $changed');

    var start = startAt ?? (request.startPosition > Duration.zero ? request.startPosition : null);
    ResumePoint? saved;
    if (start == null && askResume) {
      saved = await ResumeStore.find(request.uri);
      if (saved != null) start = saved.position;
    }
    await _player.open(request, start: start, play: saved == null);
    if (saved != null) _askResume(saved);
  }

  // ---- Resume ----

  void _askResume(ResumePoint p) {
    DiagLog.add('RESUME offer at ${p.position.inSeconds}s of ${p.duration.inSeconds}s');
    _hideTimer?.cancel();
    setState(() {
      _resume = p;
      _resumeCountdown = 10;
      _overlay = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _resume != null) _resumeFocus.requestFocus();
    });
    _resumeTimer?.cancel();
    _resumeTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _resume == null) return t.cancel();
      if (_resumeCountdown <= 1) {
        t.cancel();
        _answerResume(true);
      } else {
        setState(() => _resumeCountdown--);
      }
    });
  }

  Future<void> _answerResume(bool resume) async {
    final p = _resume;
    if (p == null) return;
    _resumeTimer?.cancel();
    setState(() => _resume = null);
    DiagLog.add(resume ? 'RESUME chosen' : 'RESUME start over');
    if (!resume) await _player.seek(Duration.zero);
    await _player.play();
    _rootFocus.requestFocus();
  }

  /// Saves the spot every 10 seconds while playing.
  void _maybeSaveResume(Duration position) {
    if (_resume != null || !_player.playing) return;
    if (DateTime.now().difference(_lastResumeSave) < const Duration(seconds: 10)) return;
    _lastResumeSave = DateTime.now();
    unawaited(_saveResume());
  }

  Future<void> _saveResume() => ResumeStore.record(
        uri: _request.uri,
        title: _title,
        position: _player.position,
        duration: _player.duration,
      );

  // ---- Overlay ----

  /// Shows the controls with focus on [focus] (the timeline unless told otherwise).
  void _showOverlay({FocusNode? focus}) {
    if (!mounted || _resume != null) return;
    final wasHidden = !_overlay;
    setState(() => _overlay = true);
    final target = focus ?? (wasHidden || !_anyControlFocused ? _seekFocus : null);
    // The overlay is wrapped in ExcludeFocus while hidden, so a focus request made before
    // the rebuild is dropped. Wait for the frame, then move focus.
    if (target != null) _focusAfterFrame(target);
    _restartHideTimer();
  }

  void _focusAfterFrame(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _overlay && !node.hasFocus && node.canRequestFocus) node.requestFocus();
    });
  }

  bool get _anyControlFocused {
    final f = FocusManager.instance.primaryFocus;
    return f != null && f != _rootFocus;
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    final secs = _settings.hideDelaySeconds;
    if (secs <= 0) return; // "Never"
    _hideTimer = Timer(Duration(seconds: secs), () {
      if (mounted && _player.playing && !_menuOpen && _scrubTarget == null) _hideOverlay();
    });
  }

  void _hideOverlay() {
    _hideTimer?.cancel();
    setState(() => _overlay = false);
    _rootFocus.requestFocus();
  }

  // ---- Seeking ----

  Duration get _step => Duration(seconds: _settings.seekStepSeconds);
  bool get _isLive => _player.duration <= Duration.zero;

  bool _hasAudioOnlyTracks(Tracks tracks) =>
      tracks.audio.any((track) => track.id != 'auto' && track.id != 'no') &&
      !tracks.video.any((track) =>
          track.id != 'auto' && track.id != 'no' && track.image != true && track.albumart != true);

  Duration _clamp(Duration d) {
    final dur = _player.duration;
    if (d < Duration.zero) return Duration.zero;
    if (dur > Duration.zero && d > dur) return dur;
    return d;
  }

  void _seekBy(Duration delta) => _player.seek(_clamp(_player.position + delta));

  /// D-pad seeking: moves a seek target and lands 0.8 s after the last press.
  /// Holding speeds up like Netflix: the step for about a second, then 30 s, then 60 s.
  void _scrubBy(int direction, {required bool repeat}) {
    if (_isLive) {
      _seekBy(_step * direction);
      return;
    }
    _repeat = repeat ? _repeat + 1 : 0;
    final base = _step;
    final jump = _repeat < 8
        ? base
        : _repeat < 24
            ? (base > const Duration(seconds: 30) ? base : const Duration(seconds: 30))
            : (base > const Duration(seconds: 60) ? base : const Duration(seconds: 60));
    _scrubTo((_scrubTarget ?? _player.position) + jump * direction);
  }

  void _scrubTo(Duration target) {
    if (_isLive) return;
    target = _clamp(target);
    setState(() {
      _scrubTarget = target;
      _overlay = true;
    });
    _hideTimer?.cancel();
    _commitTimer?.cancel();
    _commitTimer = Timer(const Duration(milliseconds: 800), _commitScrub);
  }

  /// Lands a pending seek. Returns true if there was one.
  bool _commitScrub() {
    _commitTimer?.cancel();
    final t = _scrubTarget;
    if (t == null) return false;
    _player.seek(t);
    setState(() {
      _scrubTarget = null;
    });
    _repeat = 0;
    _restartHideTimer();
    return true;
  }

  void _onSeekFocusChanged() {
    if (!_seekFocus.hasFocus && _scrubTarget != null) _commitScrub();
    if (mounted) setState(() {});
  }

  void _doubleTapSeek(int direction) {
    _seekBy(_step * direction);
    _flashTimer?.cancel();
    setState(() => _flash = '${direction > 0 ? '+' : '-'}${_step.inSeconds}s');
    _flashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  // ---- Menus and pickers ----

  Future<void> _openMenu() async {
    if (_menuOpen) return;
    _menuOpen = true;
    _hideTimer?.cancel();
    final wasPlaying = _player.playing;
    await showPlayerMenu(context, _player);
    _menuOpen = false;
    if (!mounted) return;
    if (wasPlaying && !_player.playing) await _player.play();
    _showOverlay(focus: _settingsFocus);
  }

  Future<void> _pickAspect() async {
    final v = await _pick<AspectMode>('Aspect ratio', AspectMode.values, _aspect, (a) => a.label);
    if (v != null) {
      setState(() => _aspect = v);
      DiagLog.add('ASPECT ${v.label}');
      SettingsStore.instance.update((s) => s.copyWith(aspectMode: v.name));
    }
  }

  Future<void> _pickSpeed() async {
    final current = _speeds.reduce(
        (a, b) => (a - _player.rate).abs() <= (b - _player.rate).abs() ? a : b);
    final v = await _pick<double>('Speed', _speeds, current, _speedLabel);
    if (v != null) await _player.setRate(v);
  }

  Future<void> _pickAudio() async {
    final tracks = audioTracksOf(_player);
    if (tracks.isEmpty) return;
    final v = await _pick<AudioTrack>('Audio', tracks, currentAudio(_player, tracks), audioTrackLabel);
    if (v != null) await _player.setAudioTrack(v);
  }

  Future<void> _pickSubtitles() async {
    if (_menuOpen) return;
    _hideTimer?.cancel();
    _menuOpen = true;
    final wasPlaying = _player.playing;
    final tracks = subtitleTracksOf(_player);
    final current = currentSubtitle(_player, tracks);
    try {
      final picked = await showDialog<Object>(
        context: context,
        builder: (pickerContext) => SimpleDialog(
          title: const Text('Subtitles'),
          children: [
            ListTile(
              autofocus: true,
              leading: const Icon(Icons.manage_search),
              title: const Text('Search online…'),
              onTap: () async {
                if (!await ProBilling.requirePro(pickerContext) || !pickerContext.mounted || !mounted) return;
                final found = await _findSubtitles();
                if (found != null && pickerContext.mounted) {
                  Navigator.of(pickerContext).pop(found);
                }
              },
            ),
            for (final track in tracks)
              ListTile(
                selected: track == current,
                leading: Icon(
                  track == current ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  color: track == current ? Theme.of(pickerContext).colorScheme.primary : null,
                ),
                title: Text(subtitleTrackLabel(track)),
                onTap: () => Navigator.of(pickerContext).pop(track),
              ),
          ],
        ),
      );
      if (!mounted) return;
      if (picked is FoundSubtitle) {
        await _player.addSubtitleFile(picked.path, title: picked.title, language: picked.language);
      } else if (picked is SubtitleTrack) {
        DiagLog.add('SUBTITLE ${picked.id} ${picked.language ?? ''}');
        await _player.setSubtitleTrack(picked);
      }
      if (mounted && wasPlaying && !_player.playing) await _player.play();
    } finally {
      _menuOpen = false;
      if (mounted) _showOverlay(focus: _subtitlesFocus);
    }
  }

  Future<FoundSubtitle?> _findSubtitles() async {
    if (kStoreBuild) {
      final api = OpenSubtitles();
      if (api.configured) {
        await OpenSubtitlesAccount.ensureSignedIn(api);
        if (!mounted || !ProBilling.hasPro) return null;
        if (!OpenSubtitles.signedIn && !await showOpenSubtitlesAccount(context)) return null;
      }
    }
    if (!mounted) return null;
    final lang = _settings.subtitleLanguage;
    final code = lang == 'system' || lang == 'none' ? PlayerEngine.systemLanguage : lang;
    final request = _request;
    final uri = Uri.tryParse(request.uri);
    final canCheckHash = !_hasAudioOnlyTracks(_player.tracks) &&
        (!_isLive || uri?.isScheme('content') == true || uri?.isScheme('file') == true);
    return showDialog<FoundSubtitle>(
      context: context,
      builder: (_) => SubtitleSearchDialog(
        initialQuery: _title,
        language: code,
        hashVideo: canCheckHash ? () => openSubtitlesMovieHash(request.uri, headers: request.headers) : null,
      ),
    );
  }

  /// A picker over the video. When it closes, the video keeps playing if it was playing,
  /// and focus goes back to the bottom row.
  Future<T?> _pick<T>(String title, List<T> values, T current, String Function(T) label) async {
    _hideTimer?.cancel();
    _menuOpen = true;
    final wasPlaying = _player.playing;
    final picked = await showDialog<T>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          for (final v in values)
            ListTile(
              autofocus: v == current,
              selected: v == current,
              leading: Icon(
                v == current ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: v == current ? Theme.of(context).colorScheme.primary : null,
              ),
              title: Text(label(v)),
              onTap: () => Navigator.of(context).pop(v),
            ),
        ],
      ),
    );
    _menuOpen = false;
    if (mounted) {
      if (wasPlaying && !_player.playing) await _player.play();
      _showOverlay(focus: _aspectFocus);
    }
    return picked;
  }

  // ---- Leaving ----

  void _onBack() {
    if (_resume != null) {
      _answerResume(true);
      return;
    }
    if (_overlay) {
      if (_scrubTarget != null) _commitScrub();
      _hideOverlay();
      return;
    }
    final now = DateTime.now();
    if (_lastBack != null && now.difference(_lastBack!) < const Duration(seconds: 2)) {
      _close();
      return;
    }
    _lastBack = now;
    setState(() => _backHint = true);
    _backHintTimer?.cancel();
    _backHintTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _backHint = false);
    });
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    final position = _player.position;
    final duration = _player.duration;
    await _player.pause();
    if (!_completed) await _saveResume();
    DiagLog.add('CLOSE at ${position.inSeconds}s of ${duration.inSeconds}s');
    await DiagLog.flush();
    if (widget.launchedExternally) {
      // Tear libmpv down before the activity finishes, or it crashes on its own thread.
      await _disposeEngine();
      await LaunchChannel.instance.finish(
        position: position,
        duration: duration,
        completed: _completed,
      );
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  // ---- Keys ----

  bool _isSelect(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter;

  /// Keys that reach the player itself: nothing below handled them.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    if (down) DiagLog.add('KEY ${key.keyLabel} overlay=$_overlay focus=${_focusName()}');

    // Media keys work whether or not the controls are showing, and never show them.
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (down) _player.playOrPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlay) {
      _player.play();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPause) {
      _player.pause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaRewind) {
      _scrubBy(-1, repeat: !down);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      _scrubBy(1, repeat: !down);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaStop) {
      _close();
      return KeyEventResult.handled;
    }
    if (_resume != null) return KeyEventResult.ignored; // the prompt's buttons handle keys
    if (key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.info) {
      if (down) _openMenu();
      return KeyEventResult.handled;
    }

    final left = key == LogicalKeyboardKey.arrowLeft;
    final arrow = left || key == LogicalKeyboardKey.arrowRight;
    final up = key == LogicalKeyboardKey.arrowUp;
    final vertical = up || key == LogicalKeyboardKey.arrowDown;

    // Controls hidden.
    if (!_overlay) {
      if (_isSelect(key) || key == LogicalKeyboardKey.space) {
        if (down) {
          _player.pause();
          _showOverlay(focus: _seekFocus);
        }
        return KeyEventResult.handled;
      }
      if (arrow) {
        _showOverlay(focus: _seekFocus);
        _scrubBy(left ? -1 : 1, repeat: !down);
        return KeyEventResult.handled;
      }
      if (vertical) {
        if (down) _showOverlay(focus: _seekFocus);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Controls showing, but focus is on nothing: put it somewhere useful. One press lands.
    if (_scrubTarget == null) _restartHideTimer();
    if (_anyControlFocused) return KeyEventResult.ignored;
    if (down) {
      if (up) {
        _hwFocus.requestFocus();
      } else if (vertical) {
        _aspectFocus.requestFocus();
      } else {
        _seekFocus.requestFocus();
        if (arrow) _scrubBy(left ? -1 : 1, repeat: false);
      }
    }
    return KeyEventResult.handled;
  }

  /// Timeline: Left/Right seek, Up goes to HW, Down to the bottom row, OK plays or pauses
  /// (landing a moved needle first).
  KeyEventResult _onSeekKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    if (down) DiagLog.add('KEY ${key.keyLabel} overlay=$_overlay focus=timeline');
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      _scrubBy(key == LogicalKeyboardKey.arrowLeft ? -1 : 1, repeat: !down);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (down) {
        _commitScrub();
        _hwFocus.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (down) {
        _commitScrub();
        _aspectFocus.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (_isSelect(key)) {
      if (down) {
        final moved = _commitScrub();
        if (moved || !_player.playing) {
          _player.play();
        } else {
          _player.pause();
        }
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Top row: Down goes to the timeline; Up stays.
  KeyEventResult _onTopRowKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _seekFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  /// Bottom row: Up goes to the timeline; Down stays.
  KeyEventResult _onBottomRowKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _seekFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  // ---- Teardown ----

  /// Stops the player and frees libmpv. Safe to call once; dispose() calls it if needed.
  Future<void> _disposeEngine() async {
    if (_engineDisposed) return;
    _engineDisposed = true;
    _hideTimer?.cancel();
    _commitTimer?.cancel();
    _flashTimer?.cancel();
    _resumeTimer?.cancel();
    _backHintTimer?.cancel();
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _player.dispose();
  }

  @override
  void dispose() {
    SettingsStore.instance.removeListener(_applySettings);
    if (!_engineDisposed) {
      if (!_completed && !_restarting) unawaited(_saveResume());
      _disposeEngine();
    }
    _seekFocus.removeListener(_onSeekFocusChanged);
    for (final f in [_rootFocus, _hwFocus, _settingsFocus, _seekFocus, _aspectFocus, _subtitlesFocus, _resumeFocus]) {
      f.dispose();
    }
    if (!_restarting) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  // ---- Build ----

  SubtitleViewConfiguration _subtitleStyle(PlayerSettings s, Size screen) {
    final outline = s.subtitleOutline;
    final w = s.subtitleOutlineWidth.width;
    final shadows = outline == SubtitleOutline.none
        ? const <Shadow>[]
        : [
            for (final (dx, dy) in const [(-1.0, -1.0), (0.0, -1.0), (1.0, -1.0), (-1.0, 0.0), (1.0, 0.0), (-1.0, 1.0), (0.0, 1.0), (1.0, 1.0)])
              Shadow(color: Color(outline.argb), offset: Offset(dx * w, dy * w)),
            Shadow(color: Color(outline.argb), blurRadius: w * 1.5),
          ];
    return SubtitleViewConfiguration(
      style: TextStyle(
        height: 1.3,
        fontSize: 30.0 * s.subtitleSize.scale,
        color: Color(s.subtitleColor.argb),
        fontWeight: FontWeight.w600,
        backgroundColor: s.subtitleBackground ? const Color(0x99000000) : const Color(0x00000000),
        shadows: shadows,
      ),
      padding: EdgeInsets.fromLTRB(32, 0, 32, 24 + screen.height * s.subtitleLift / 100),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _rootFocus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _overlay ? _hideOverlay() : _showOverlay(),
            onDoubleTapDown: (d) => _doubleTapSeek(d.localPosition.dx < screen.width / 2 ? -1 : 1),
            onDoubleTap: () {},
            // Swipe left/right anywhere to seek with preview. A full-width swipe is 2 minutes.
            onHorizontalDragStart: (_) {
              if (_isLive) return;
              _commitTimer?.cancel();
              _dragBase = _scrubTarget ?? _player.position;
            },
            onHorizontalDragUpdate: (d) {
              if (_isLive) return;
              final current = (_scrubTarget ?? _dragBase) - _dragBase;
              final add = Duration(milliseconds: (d.delta.dx / screen.width * 120000).round());
              _scrubTo(_dragBase + current + add);
            },
            onHorizontalDragEnd: (_) => _commitScrub(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ValueListenableBuilder<PlayerSettings>(
                  valueListenable: SettingsStore.instance,
                  builder: (_, s, _) => _player.view(
                    fit: _aspect.boxFit,
                    // Always an explicit ratio: handing the widget null after a forced
                    // ratio left the old one in place.
                    aspectRatio: _aspect.ratio ?? _nativeRatio,
                    subtitles: _subtitleStyle(s, screen),
                  ),
                ),
                StreamBuilder<Tracks>(
                  stream: _player.tracksStream,
                  initialData: _player.tracks,
                  builder: (_, state) => _hasAudioOnlyTracks(state.data ?? _player.tracks)
                      ? Image.asset('assets/kiba_audio_background.jpg', fit: BoxFit.cover, excludeFromSemantics: true)
                      : const SizedBox.shrink(),
                ),
                _BufferingSpinner(player: _player),
                if (!_player.playing && !_overlay && _error == null && _resume == null)
                  const Center(
                    child: Icon(Icons.pause_circle_filled, size: 96, color: Color(0xCCFFFFFF)),
                  ),
                if (_flash != null) Center(child: _Pill(text: _flash!, fontSize: 28)),
                if (_error != null) _ErrorBanner(message: _error!),
                AnimatedOpacity(
                  opacity: _overlay ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: IgnorePointer(
                    ignoring: !_overlay,
                    child: ExcludeFocus(
                      excluding: !_overlay,
                      child: _Overlay(
                        title: _title,
                        detail: _request.detailLine,
                        player: _player,
                        badge: _player.badge,
                        aspect: _aspect,
                        hwFocus: _hwFocus,
                        settingsFocus: _settingsFocus,
                        aspectFocus: _aspectFocus,
                        subtitlesFocus: _subtitlesFocus,
                        seekFocus: _seekFocus,
                        onSeekKey: _onSeekKey,
                        onTopRowKey: _onTopRowKey,
                        onBottomRowKey: _onBottomRowKey,
                        onDecoder: () {
                          // HW -> HW+ -> SW -> ExoPlayer -> HW
                          if (!_player.isMpv) {
                            _restartWith(VideoDecoder.hardware, reason: 'Decoder button', remember: true);
                          } else if (_decoder == VideoDecoder.software) {
                            _restartWith(_decoder,
                                reason: 'Decoder button', remember: true, engine: PlaybackEngine.exoplayer);
                          } else {
                            _restartWith(VideoDecoder.values[_decoder.index + 1],
                                reason: 'Decoder button', remember: true);
                          }
                        },
                        onSettings: _openMenu,
                        onAspect: _pickAspect,
                        onSpeed: _pickSpeed,
                        onAudio: _pickAudio,
                        onSubtitles: _pickSubtitles,
                        onRestart: () => _player.seek(Duration.zero),
                        scrubTarget: _scrubTarget,
                      ),
                    ),
                  ),
                ),
                if (_overlay && _settings.showStreamInfo)
                  Positioned(left: 24, top: 96, child: StreamInfoPanel(playback: _player)),
                if (_backHint)
                  const Align(
                    alignment: Alignment(0, 0.8),
                    child: _Pill(text: 'Press Back again to exit', fontSize: 20),
                  ),
                if (_resume != null)
                  _ResumePrompt(
                    point: _resume!,
                    countdown: _resumeCountdown,
                    resumeFocus: _resumeFocus,
                    onAnswer: _answerResume,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _speedLabel(double v) => v == 1.0 ? 'Normal (1x)' : '${v}x';

String _fmt(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.fontSize});
  final String text;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(24)),
      child: Text(text, style: TextStyle(color: Colors.white, fontSize: fontSize, fontWeight: FontWeight.bold)),
    );
  }
}

class _BufferingSpinner extends StatelessWidget {
  const _BufferingSpinner({required this.player});
  final Playback player;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: player.bufferingStream,
      initialData: player.buffering,
      builder: (_, snap) => snap.data == true
          ? const Center(child: CircularProgressIndicator())
          : const SizedBox.shrink(),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        margin: const EdgeInsets.only(top: 96, left: 24, right: 24),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.red.shade900.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text('Playback problem: $message', style: const TextStyle(color: Colors.white)),
      ),
    );
  }
}

/// "Resume from 23:41" / "Start over", Resume focused, resumes by itself after 10 seconds.
class _ResumePrompt extends StatelessWidget {
  const _ResumePrompt({
    required this.point,
    required this.countdown,
    required this.resumeFocus,
    required this.onAnswer,
  });
  final ResumePoint point;
  final int countdown;
  final FocusNode resumeFocus;
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      color: const Color(0x99000000),
      alignment: Alignment.center,
      child: Container(
        width: 520,
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(color: const Color(0xF21C1C1E), borderRadius: BorderRadius.circular(16)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (point.title.isNotEmpty)
              Text(point.title,
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleLarge?.copyWith(color: Colors.white)),
            const SizedBox(height: 8),
            Text('You stopped at ${_fmt(point.position)}'
                '${point.duration > Duration.zero ? ' of ${_fmt(point.duration)}' : ''}.',
                style: text.bodyLarge?.copyWith(color: Colors.white70)),
            const SizedBox(height: 24),
            FilledButton.icon(
              focusNode: resumeFocus,
              autofocus: true,
              onPressed: () => onAnswer(true),
              icon: const Icon(Icons.play_arrow),
              label: Text('Resume from ${_fmt(point.position)}  ($countdown)'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => onAnswer(false),
              icon: const Icon(Icons.replay),
              label: const Text('Start over'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Overlay extends StatelessWidget {
  const _Overlay({
    required this.title,
    this.detail = '',
    required this.player,
    required this.badge,
    required this.aspect,
    required this.hwFocus,
    required this.settingsFocus,
    required this.aspectFocus,
    required this.subtitlesFocus,
    required this.seekFocus,
    required this.onSeekKey,
    required this.onTopRowKey,
    required this.onBottomRowKey,
    required this.onDecoder,
    required this.onSettings,
    required this.onAspect,
    required this.onSpeed,
    required this.onAudio,
    required this.onSubtitles,
    required this.onRestart,
    required this.scrubTarget,
  });

  final String title;
  final String detail;
  final Playback player;
  final String badge;
  final AspectMode aspect;
  final FocusNode hwFocus;
  final FocusNode settingsFocus;
  final FocusNode aspectFocus;
  final FocusNode subtitlesFocus;
  final FocusNode seekFocus;
  final FocusOnKeyEventCallback onSeekKey;
  final FocusOnKeyEventCallback onTopRowKey;
  final FocusOnKeyEventCallback onBottomRowKey;
  final VoidCallback onDecoder;
  final VoidCallback onSettings;
  final VoidCallback onAspect;
  final VoidCallback onSpeed;
  final VoidCallback onAudio;
  final VoidCallback onSubtitles;
  final VoidCallback onRestart;
  final Duration? scrubTarget;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        // Top row: title, start over (replay icon), decoder (HW) button, settings.
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xCC000000), Color(0x00000000)],
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(32, 16, 24, 24),
              child: Focus(
                skipTraversal: true,
                canRequestFocus: false,
                onKeyEvent: onTopRowKey,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (title.isNotEmpty)
                            Text(title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.headlineSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
                          if (detail.isNotEmpty)
                            Text(detail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleMedium?.copyWith(color: Colors.white70)),
                        ],
                      ),
                    ),
                    _RoundIconButton(icon: Icons.replay, tooltip: 'Start over', onPressed: onRestart),
                    const SizedBox(width: 12),
                    _BadgeButton(label: badge, focusNode: hwFocus, onPressed: onDecoder),
                    const SizedBox(width: 12),
                    _RoundIconButton(
                        icon: Icons.settings, tooltip: 'Settings', focusNode: settingsFocus, onPressed: onSettings),
                  ],
                ),
              ),
            ),
          ),
        ),
        const Spacer(),
        // Middle row: the timeline.
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0x99000000)],
            ),
          ),
          padding: const EdgeInsets.fromLTRB(32, 24, 32, 4),
          child: _Timeline(player: player, scrubTarget: scrubTarget, focusNode: seekFocus, onKey: onSeekKey),
        ),
        // Bottom row.
        Container(
          color: const Color(0x99000000),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
              child: Focus(
                skipTraversal: true,
                canRequestFocus: false,
                onKeyEvent: onBottomRowKey,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _ActionButton(
                          icon: Icons.aspect_ratio,
                          label: 'Aspect Ratio (${aspect.label})',
                          focusNode: aspectFocus,
                          onPressed: onAspect),
                      StreamBuilder<double>(
                        stream: player.rateStream,
                        initialData: player.rate,
                        builder: (_, snap) => _ActionButton(
                          icon: Icons.speed,
                          label: 'Speed (${_fmtRate(snap.data ?? 1)}x)',
                          onPressed: onSpeed,
                        ),
                      ),
                      _ActionButton(icon: Icons.audiotrack, label: 'Audio', onPressed: onAudio),
                      _ActionButton(
                        icon: Icons.closed_caption,
                        label: 'Subtitles',
                        focusNode: subtitlesFocus,
                        onPressed: onSubtitles,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static String _fmtRate(double r) =>
      r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(2).replaceAll(RegExp(r'0$'), '');
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({required this.icon, required this.tooltip, required this.onPressed, this.focusNode});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      focusNode: focusNode,
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        backgroundColor: Colors.white24,
        foregroundColor: Colors.white,
      ),
    );
  }
}

class _BadgeButton extends StatelessWidget {
  const _BadgeButton({required this.label, required this.onPressed, this.focusNode});
  final String label;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      focusNode: focusNode,
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(52, 36),
      ).copyWith(
        side: WidgetStateBorderSide.resolveWith((states) => states.contains(WidgetState.focused)
            ? const BorderSide(color: Colors.white, width: 2)
            : const BorderSide(color: Colors.white54)),
      ),
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.icon, required this.label, required this.onPressed, this.focusNode});
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: TextButton.icon(
        focusNode: focusNode,
        onPressed: onPressed,
        icon: Icon(icon, size: 24),
        label: Text(label, style: const TextStyle(fontSize: 16)),
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
      ),
    );
  }
}

/// Netflix-style timeline: a thin bar with a round needle that grows when highlighted.
class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.player,
    required this.scrubTarget,
    required this.focusNode,
    required this.onKey,
  });
  final Playback player;
  final Duration? scrubTarget;
  final FocusNode focusNode;
  final FocusOnKeyEventCallback onKey;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white, fontSize: 16, fontFeatures: [FontFeature.tabularFigures()]);
    final accent = Theme.of(context).colorScheme.primary;
    return Focus(
      focusNode: focusNode,
      onKeyEvent: onKey,
      child: StreamBuilder<Duration>(
        stream: player.positionStream,
        initialData: player.position,
        builder: (_, snap) {
          final pos = snap.data ?? Duration.zero;
          final target = scrubTarget;
          final dur = player.duration;
          final focused = focusNode.hasFocus;
          if (dur <= Duration.zero) {
            return Align(
              alignment: Alignment.centerLeft,
              child: Text(_fmt(pos), style: style.copyWith(fontWeight: focused ? FontWeight.bold : null)),
            );
          }
          final value = ((target ?? pos).inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0).toDouble();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (target != null)
                Text('Seek to ${_fmt(target)}', style: style.copyWith(color: accent)),
              Row(
                children: [
                  Text(_fmt(pos), style: style),
                  const SizedBox(width: 16),
                  Expanded(
                    child: SizedBox(
                      height: 28,
                      child: LayoutBuilder(builder: (context, c) {
                        final needle = focused ? 22.0 : 14.0;
                        final x = (c.maxWidth - needle) * value;
                        return Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            Container(
                              height: focused ? 6 : 4,
                              decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(3)),
                            ),
                            FractionallySizedBox(
                              widthFactor: value,
                              child: Container(
                                height: focused ? 6 : 4,
                                decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(3)),
                              ),
                            ),
                            Positioned(
                              left: x,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 120),
                                width: needle,
                                height: needle,
                                decoration: BoxDecoration(
                                  color: accent,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: focused ? 3 : 0),
                                ),
                              ),
                            ),
                          ],
                        );
                      }),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(_fmt(dur), style: style),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
