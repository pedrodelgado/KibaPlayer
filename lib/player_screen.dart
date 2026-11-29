import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'launch_request.dart';
import 'mpv_options.dart';
import 'player_engine.dart';
import 'player_menu.dart';
import 'seek_preview.dart';
import 'diagnostics.dart';
import 'settings.dart';

/// How the picture fills the screen.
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

/// Full-screen player. Layout: title bar on top, seek bar and an action row at the bottom
/// (Aspect ratio, Speed, Audio, Subtitles), settings panel on the right.
///
/// Remote control:
///   Controls hidden:  OK / Up / Down show them, Left / Right seek 10 s
///   Controls shown:   D-pad moves between buttons, OK presses, Back hides them
///   Menu / Info:      open the settings panel
///   Media keys:       play, pause, rewind, fast-forward, stop work any time
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.request, required this.launchedExternally});

  final LaunchRequest request;

  /// True when another app opened us, so Back should return to it with a result.
  final bool launchedExternally;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  Duration get _overlayTimeout => Duration(seconds: SettingsStore.instance.value.hideDelaySeconds);

  late final Player _player = Player(
    configuration: const PlayerConfiguration(
      title: 'KibaPlayer',
      logLevel: MPVLogLevel.warn,
      // Extra buffer helps IPTV streams ride out network hiccups.
      bufferSize: 64 * 1024 * 1024,
      protocolWhitelist: [
        'file', 'fd', 'content', 'tcp', 'tls', 'udp', 'rtp', 'http', 'https',
        'crypto', 'data', 'hls', 'rtsp', 'rtmp', 'rtmps', 'httpproxy',
      ],
    ),
  );
  late final VideoController _video = VideoController(
    _player,
    // Start with the saved decoder. In HW mode libmpv falls back to software on its own
    // when the device can't handle a stream.
    configuration: VideoControllerConfiguration(
      hwdec: mpvOptionsFor(SettingsStore.instance.value)['hwdec'],
    ),
  );
  late final PlayerEngine _engine = PlayerEngine(_player);

  final _rootFocus = FocusNode(debugLabel: 'player');
  final _playFocus = FocusNode(debugLabel: 'play');
  final _seekFocus = FocusNode(debugLabel: 'seek');
  final _subs = <StreamSubscription>[];
  late LaunchRequest _request = widget.request;
  AspectMode _aspect = AspectMode.values
      .firstWhere((a) => a.name == SettingsStore.instance.value.aspectMode, orElse: () => AspectMode.fitScreen);
  bool _overlay = true;
  bool _completed = false;
  bool _closing = false;
  bool _menuOpen = false;
  String? _error;
  bool _softFallback = false; // true once we have retried with software decoding
  Timer? _hideTimer;
  bool _engineDisposed = false;
  bool _plainHwTried = false; // Hardware+ failed once and plain Hardware was tried

  // Seeking with preview (MX Player style).
  Duration? _scrubTarget;
  ui.Image? _scrubImage;
  Timer? _commitTimer;
  Timer? _flashTimer;
  String? _flash; // "+10s" / "-10s" after a double-tap
  DateTime? _holdStart; // when the current Left/Right hold began
  DateTime? _lastBack; // first Back of a pair, for "Press Back again to exit"
  Duration _dragBase = Duration.zero;
  PreviewThumbnailer? _thumbs;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _subs.addAll([
      _player.stream.completed.listen((done) {
        if (done) {
          _completed = true;
          _close();
        }
      }),
      _player.stream.error.listen(_onError),
      _player.stream.log.listen((l) {
        if (l.level == 'warn' || l.level == 'error' || l.level == 'fatal') {
          DiagLog.add('${l.level.toUpperCase()} ${l.prefix}: ${l.text.trim()}');
        }
      }),
      _player.stream.playing.listen((playing) {
        if (!mounted) return;
        // Playback running again means an earlier error banner is stale.
        setState(() {
          if (playing) _error = null;
        });
        if (playing && _overlay) _restartHideTimer();
      }),
      _player.stream.rate.listen((_) => mounted ? setState(() {}) : null),
      LaunchChannel.instance.incoming.listen(_open),
    ]);
    SettingsStore.instance.addListener(_applySettings);
    _seekFocus.addListener(_onSeekFocusChanged);
    _logDeviceInfo();
    _open(_request);
    WidgetsBinding.instance.addPostFrameCallback((_) => _showOverlay());
  }

  void _applySettings() {
    // A settings change is a new attempt, so an old error banner no longer applies.
    if (mounted && _error != null) setState(() => _error = null);
    _engine.apply(SettingsStore.instance.value);
  }

  /// Puts the device and its video decoders in the diagnostics log, once per launch.
  Future<void> _logDeviceInfo() async {
    final info = await LaunchChannel.instance.deviceInfo();
    if (info == null) return;
    DiagLog.add('DEVICE ${info['model']} Android ${info['android']}');
    final codecs = ((info['codecs'] as List?) ?? const []).map((c) => '$c');
    for (final c in codecs.where((c) => c.contains('video/')).take(40)) {
      DiagLog.add('CODEC $c');
    }
  }

  /// Leaving the seek bar lands any pending seek, and the bar redraws its highlight.
  void _onSeekFocusChanged() {
    if (!_seekFocus.hasFocus && _scrubTarget != null) _commitScrub();
    if (mounted) setState(() {});
  }

  /// OK with the controls hidden: pause, and show the controls on the play button.
  void _pauseAndShowControls() {
    _player.pause();
    _showOverlay();
  }

  /// Any playback error: log it, show it, and bring the controls back so the remote works.
  void _onError(String message) {
    DiagLog.add('ERROR: $message');
    if (!mounted) return;
    final codec = message.toLowerCase().contains('codec') ||
        message.toLowerCase().contains('decoder');
    final decoder = SettingsStore.instance.value.videoDecoder;
    if (codec && !_softFallback && decoder != VideoDecoder.software) {
      // Hardware+ copies frames out of the decoder, which some TVs can't do. Try plain
      // Hardware first, then software.
      if (decoder == VideoDecoder.hardwarePlus && !_plainHwTried) {
        _plainHwTried = true;
        _retryWithHwdec('mediacodec');
      } else {
        _fallbackToSoftware();
      }
      return;
    }
    if (codec && _softFallback) {
      // Something set hardware decoding again. Put software back, and if the video is still
      // playing, don't cover it with an error.
      _forceSoftware();
      if (_player.state.playing) return;
    }
    setState(() => _error = message);
    _showOverlay();
  }

  /// Sets software decoding and no passthrough directly on libmpv, and records it, so a later
  /// settings apply does not undo it.
  Future<void> _forceSoftware() async {
    try {
      final native = _player.platform as NativePlayer;
      await native.setProperty('hwdec', 'no');
      await native.setProperty('audio-spdif', '');
      _engine.forgetApplied();
      DiagLog.add('Software decoding re-applied');
    } catch (e) {
      DiagLog.add('Could not re-apply software decoding: $e');
    }
  }

  /// Names the focused control for the diagnostics log. Debug labels are stripped in release.
  String _focusName() {
    final f = FocusManager.instance.primaryFocus;
    if (f == null) return 'none';
    if (f == _playFocus) return 'play';
    if (f == _seekFocus) return 'seek';
    if (f == _rootFocus) return 'root';
    return 'control';
  }

  /// Reopens at the current spot with one specific hardware decoder mode.
  Future<void> _retryWithHwdec(String hwdec) async {
    final resumeAt = _player.state.position;
    DiagLog.add('Retrying with hwdec=$hwdec from ${resumeAt.inSeconds}s');
    _engine.forgetApplied();
    await _engine.apply(SettingsStore.instance.value);
    try {
      final native = _player.platform as NativePlayer;
      await native.setProperty('hwdec', hwdec);
    } catch (e) {
      DiagLog.add('Could not set hwdec=$hwdec: $e');
    }
    if (!mounted) return;
    setState(() => _error = null);
    await _player.open(Media(
      _request.uri,
      httpHeaders: _request.headers.isEmpty ? null : _request.headers,
      start: resumeAt > Duration.zero ? resumeAt : null,
    ));
    if (mounted) _showOverlay();
  }

  /// Reopens the stream at the current spot with the saved settings, and clears the error.
  /// Used when the decoder is changed, so the new setting really applies.
  Future<void> _reopenHere() async {
    final resumeAt = _player.state.position;
    _softFallback = false;
    _plainHwTried = false;
    _engine.forgetApplied();
    await _engine.apply(SettingsStore.instance.value);
    if (!mounted) return;
    setState(() => _error = null);
    await _player.open(Media(
      _request.uri,
      httpHeaders: _request.headers.isEmpty ? null : _request.headers,
      start: resumeAt > Duration.zero ? resumeAt : null,
    ));
    if (mounted) _showOverlay();
  }

  /// Retries the same stream from the same spot with software decoding and no audio passthrough.
  Future<void> _fallbackToSoftware() async {
    _softFallback = true;
    final resumeAt = _player.state.position;
    DiagLog.add('Retrying with software decoding from ${resumeAt.inSeconds}s');
    try {
      final native = _player.platform as NativePlayer;
      await native.setProperty('hwdec', 'no');
      await native.setProperty('audio-spdif', '');
    } catch (e) {
      DiagLog.add('Could not switch to software decoding: $e');
    }
    if (!mounted) return;
    setState(() => _error = null);
    await _player.open(Media(
      _request.uri,
      httpHeaders: _request.headers.isEmpty ? null : _request.headers,
      start: resumeAt > Duration.zero ? resumeAt : null,
    ));
    if (mounted) _showOverlay();
  }

  Future<void> _open(LaunchRequest request) async {
    for (final e in request.extras.entries) {
      DiagLog.add('EXTRA ${e.key}=${e.value}');
    }
    _thumbs?.dispose();
    _thumbs = null;
    _softFallback = false;
    setState(() {
      _request = request;
      _error = null;
      _completed = false;
      _scrubTarget = null;
      _scrubImage = null;
    });
    await _engine.apply(SettingsStore.instance.value);
    await _player.open(Media(
      request.uri,
      httpHeaders: request.headers.isEmpty ? null : request.headers,
      start: request.startPosition > Duration.zero ? request.startPosition : null,
    ));
    for (final sub in request.subtitles) {
      if (request.enabledSubtitle == null || request.enabledSubtitle == sub.uri) {
        await _player.setSubtitleTrack(SubtitleTrack.uri(sub.uri, title: sub.name));
        break;
      }
    }
  }

  // ---- Overlay ----

  void _showOverlay() {
    if (!mounted) return;
    final wasHidden = !_overlay;
    setState(() => _overlay = true);
    // The overlay is wrapped in ExcludeFocus while hidden, so a focus request made before
    // the rebuild is dropped. Wait for the frame, then move focus onto the play button.
    if (wasHidden || !_anyButtonFocused) _focusControlsAfterFrame();
    _restartHideTimer();
  }

  void _focusControlsAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _overlay && !_seekFocus.hasFocus) _seekFocus.requestFocus();
    });
  }

  bool get _anyButtonFocused {
    final f = FocusManager.instance.primaryFocus;
    return f != null && f != _rootFocus;
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_overlayTimeout, () {
      if (mounted && _player.state.playing && !_menuOpen) _hideOverlay();
    });
  }

  void _hideOverlay() {
    _hideTimer?.cancel();
    setState(() => _overlay = false);
    _rootFocus.requestFocus();
  }

  // ---- Actions ----

  Duration get _step => Duration(seconds: SettingsStore.instance.value.seekStepSeconds);
  bool get _isLive => _player.state.duration <= Duration.zero;

  Duration _clamp(Duration d) {
    final dur = _player.state.duration;
    if (d < Duration.zero) return Duration.zero;
    if (dur > Duration.zero && d > dur) return dur;
    return d;
  }

  void _seekBy(Duration delta) => _player.seek(_clamp(_player.state.position + delta));

  /// D-pad / media-key seeking: moves a preview target, lands 0.8 s after the last press.
  /// Holding the button speeds up, like MX Player.
  void _scrubBy(int direction, {required bool repeat}) {
    if (_isLive) {
      _seekBy(_step * direction);
      return;
    }
    if (!repeat) _holdStart = DateTime.now();
    final held = DateTime.now().difference(_holdStart ?? DateTime.now());
    // A single press moves by the seek step setting. Holding moves 10 s, then 30 s after 1 s,
    // then 60 s after 3 s.
    final seconds = !repeat
        ? _step.inSeconds
        : held < const Duration(seconds: 1)
            ? 10
            : held < const Duration(seconds: 3)
                ? 30
                : 60;
    _scrubTo((_scrubTarget ?? _player.state.position) + Duration(seconds: seconds * direction));
  }

  void _scrubTo(Duration target) {
    if (_isLive) return;
    target = _clamp(target);
    final wasHidden = !_overlay;
    setState(() {
      _scrubTarget = target;
      _overlay = true;
    });
    if (wasHidden) _rootFocus.requestFocus();
    _hideTimer?.cancel();
    _requestThumb(target);
    // Land 0.8 s after the last change (D-pad presses, slider keys, a paused swipe).
    _commitTimer?.cancel();
    _commitTimer = Timer(const Duration(milliseconds: 800), _commitScrub);
  }

  void _commitScrub() {
    _commitTimer?.cancel();
    final t = _scrubTarget;
    if (t == null) return;
    _player.seek(t);
    setState(() {
      _scrubTarget = null;
      _scrubImage = null;
    });
    _holdStart = null;
    _restartHideTimer();
  }

  void _requestThumb(Duration target) {
    if (!SettingsStore.instance.value.seekPreview) return;
    final thumbs = _thumbs ??= PreviewThumbnailer(uri: _request.uri, headers: _request.headers);
    thumbs.frameAt(target).then((img) {
      final t = _scrubTarget;
      if (img != null && mounted && t != null && (t - target).abs() < const Duration(seconds: 30)) {
        setState(() => _scrubImage = img);
      }
    });
  }

  void _doubleTapSeek(int direction) {
    _seekBy(_step * direction);
    _flashTimer?.cancel();
    setState(() => _flash = '${direction > 0 ? '+' : '-'}${_step.inSeconds}s');
    _flashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  Future<void> _openMenu() async {
    if (_menuOpen) return;
    _menuOpen = true;
    _hideTimer?.cancel();
    await showPlayerMenu(context, _player, _engine);
    _menuOpen = false;
    if (mounted) _showOverlay();
  }

  Future<void> _pickAspect() async {
    _hideTimer?.cancel();
    final v = await _pick<AspectMode>('Aspect ratio', AspectMode.values, _aspect, (a) => a.label);
    if (v != null) {
      setState(() => _aspect = v);
      SettingsStore.instance.update((s) => s.copyWith(aspectMode: v.name));
    }
    _restartHideTimer();
  }

  Future<void> _pickSpeed() async {
    _hideTimer?.cancel();
    final current = _speeds.reduce(
        (a, b) => (a - _player.state.rate).abs() <= (b - _player.state.rate).abs() ? a : b);
    final v = await _pick<double>('Speed', _speeds, current, _speedLabel);
    if (v != null) await _player.setRate(v);
    _restartHideTimer();
  }

  Future<void> _pickAudio() async {
    _hideTimer?.cancel();
    final tracks = audioTracksOf(_player);
    if (tracks.isNotEmpty) {
      final v = await _pick<AudioTrack>('Audio', tracks, currentAudio(_player, tracks), audioTrackLabel);
      if (v != null) await _player.setAudioTrack(v);
    }
    _restartHideTimer();
  }

  Future<void> _pickSubtitles() async {
    _hideTimer?.cancel();
    final tracks = subtitleTracksOf(_player);
    final v = await _pick<SubtitleTrack>(
        'Subtitles', tracks, currentSubtitle(_player, tracks), subtitleTrackLabel);
    if (v != null) await _player.setSubtitleTrack(v);
    _restartHideTimer();
  }

  Future<T?> _pick<T>(String title, List<T> values, T current, String Function(T) label) async {
    final picked = await showDialog<T>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          for (final v in values)
            ListTile(
              autofocus: v == current,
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
    _focusControlsAfterFrame();
    return picked;
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    final s = _player.state;
    await _player.pause();
    if (widget.launchedExternally) {
      // Tear libmpv down before the activity finishes, or it crashes on its own thread.
      await _disposeEngine();
      await LaunchChannel.instance.finish(
        position: s.position,
        duration: s.duration,
        completed: _completed,
      );
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  // ---- Keys ----

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    if (down) {
      DiagLog.add('KEY ${key.keyLabel} overlay=$_overlay focus=${_focusName()}');
    }

    // Media keys work whether or not the controls are showing.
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
    if (key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.info) {
      if (down) _openMenu();
      return KeyEventResult.handled;
    }

    final rootFocused = FocusManager.instance.primaryFocus == _rootFocus;
    final arrow = key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight;
    final select = key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter;
    final dir = key == LogicalKeyboardKey.arrowLeft ? -1 : 1;
    final vertical = key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown;

    // Controls hidden: Left/Right seek with preview, OK pauses and shows the controls.
    if (!_overlay) {
      if (arrow) {
        _scrubBy(dir, repeat: !down);
        return KeyEventResult.handled;
      }
      if (select || key == LogicalKeyboardKey.space) {
        if (down) _pauseAndShowControls();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
        if (down) _showOverlay();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Controls showing. The seek bar handles its own keys when highlighted (see _onSeekKey).
    if (_scrubTarget == null) _restartHideTimer();
    final focusNowhere = FocusManager.instance.primaryFocus == null || rootFocused;
    if (!focusNowhere) return KeyEventResult.ignored; // a control has focus: normal D-pad moves

    // Focus is stranded on the root. A seek started from hidden controls keeps going on
    // Left/Right; anything else puts focus back on the controls so the remote can move.
    if (_scrubTarget != null && arrow) {
      _scrubBy(dir, repeat: !down);
      return KeyEventResult.handled;
    }
    if (_scrubTarget != null && select) {
      if (down) _commitScrub();
      return KeyEventResult.handled;
    }
    if (select) {
      if (down) _player.playOrPause();
      return KeyEventResult.handled;
    }
    // Nothing focused: put focus on the play button now, then let this same press move on
    // from it, so one press lands on the next control.
    if (arrow || vertical) {
      if (down && _playFocus.canRequestFocus) _playFocus.requestFocus();
      return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  /// Keys while the seek bar is highlighted: Left/Right move it, OK lands the seek or
  /// pauses/resumes. Up/Down fall through to normal focus movement.
  KeyEventResult _onSeekKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      _scrubBy(key == LogicalKeyboardKey.arrowLeft ? -1 : 1, repeat: !down);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
      if (down) {
        if (_scrubTarget != null) {
          _commitScrub();
        } else {
          _player.playOrPause();
        }
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Stops the player and frees libmpv. Safe to call once; dispose() calls it if needed.
  Future<void> _disposeEngine() async {
    if (_engineDisposed) return;
    _engineDisposed = true;
    _hideTimer?.cancel();
    _commitTimer?.cancel();
    _flashTimer?.cancel();
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    _thumbs?.dispose();
    _thumbs = null;
    await _player.dispose();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _commitTimer?.cancel();
    _flashTimer?.cancel();
    SettingsStore.instance.removeListener(_applySettings);
    if (!_engineDisposed) _disposeEngine();
    for (final s in _subs) {
      s.cancel();
    }
    _seekFocus.removeListener(_onSeekFocusChanged);
    _rootFocus.dispose();
    _playFocus.dispose();
    _seekFocus.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_overlay) {
          _hideOverlay();
          return;
        }
        final now = DateTime.now();
        final last = _lastBack;
        if (last != null && now.difference(last) < const Duration(seconds: 2)) {
          _close();
        } else {
          _lastBack = now;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
            content: Text('Press Back again to exit'),
            duration: Duration(seconds: 2),
          ));
        }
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
            onDoubleTapDown: (d) {
              final half = MediaQuery.sizeOf(context).width / 2;
              _doubleTapSeek(d.localPosition.dx < half ? -1 : 1);
            },
            onDoubleTap: () {},
            // Swipe left/right anywhere to seek with preview. A full-width swipe is 2 minutes.
            onHorizontalDragStart: (_) {
              if (_isLive) return;
              _commitTimer?.cancel();
              _dragBase = _scrubTarget ?? _player.state.position;
            },
            onHorizontalDragUpdate: (d) {
              if (_isLive) return;
              final width = MediaQuery.sizeOf(context).width;
              final current = (_scrubTarget ?? _dragBase) - _dragBase;
              final add = Duration(milliseconds: (d.delta.dx / width * 120000).round());
              _scrubTo(_dragBase + current + add);
            },
            onHorizontalDragEnd: (_) => _commitScrub(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Video(
                  controller: _video,
                  controls: NoVideoControls,
                  fit: _aspect.boxFit,
                  aspectRatio: _aspect.ratio,
                ),
                _BufferingSpinner(player: _player),
                if (!_player.state.playing && !_overlay && _error == null)
                  const Center(
                    child: Icon(Icons.pause_circle_filled, size: 96, color: Color(0xCCFFFFFF)),
                  ),
                if (_flash != null)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xB3000000),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Text(_flash!,
                          style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold)),
                    ),
                  ),
                if (_error != null) _ErrorBanner(message: _error!),
                AnimatedOpacity(
                  opacity: _overlay ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: IgnorePointer(
                    ignoring: !_overlay,
                    child: ExcludeFocus(
                      excluding: !_overlay,
                      child: _Overlay(
                        title: _request.displayTitle,
                        detail: _request.detailLine,
                        player: _player,
                        playFocus: _playFocus,
                        aspect: _aspect,
                        onBack: _close,
                        onRestart: () => _player.seek(Duration.zero),
                        onSettings: _openMenu,
                        onDecoder: () {
                          final next = VideoDecoder.values[
                              (SettingsStore.instance.value.videoDecoder.index + 1) %
                                  VideoDecoder.values.length];
                          SettingsStore.instance.update((s) => s.copyWith(videoDecoder: next));
                          _reopenHere();
                        },
                        onAspect: _pickAspect,
                        onSpeed: _pickSpeed,
                        onAudio: _pickAudio,
                        onSubtitles: _pickSubtitles,
                        scrubTarget: _scrubTarget,
                        scrubImage: _scrubImage,
                        seekFocus: _seekFocus,
                        onSeekKey: _onSeekKey,
                      ),
                    ),
                  ),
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

class _BufferingSpinner extends StatelessWidget {
  const _BufferingSpinner({required this.player});
  final Player player;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: player.stream.buffering,
      initialData: player.state.buffering,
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

class _Overlay extends StatelessWidget {
  const _Overlay({
    required this.title,
    this.detail = '',
    required this.player,
    required this.playFocus,
    required this.aspect,
    required this.onBack,
    required this.onRestart,
    required this.onSettings,
    required this.onDecoder,
    required this.onAspect,
    required this.onSpeed,
    required this.onAudio,
    required this.onSubtitles,
    required this.scrubTarget,
    required this.scrubImage,
    required this.seekFocus,
    required this.onSeekKey,
  });

  final Duration? scrubTarget;
  final ui.Image? scrubImage;
  final FocusNode seekFocus;
  final FocusOnKeyEventCallback onSeekKey;
  final String title;
  final String detail;
  final Player player;
  final FocusNode playFocus;
  final AspectMode aspect;
  final VoidCallback onBack;
  final VoidCallback onRestart;
  final VoidCallback onSettings;
  final VoidCallback onDecoder;
  final VoidCallback onAspect;
  final VoidCallback onSpeed;
  final VoidCallback onAudio;
  final VoidCallback onSubtitles;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        // Top bar: back, title, decoder badge, restart, settings.
        Container(
          color: const Color(0xD9000000),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: [
                  _RoundIconButton(icon: Icons.arrow_back, tooltip: 'Back', onPressed: onBack),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleLarge?.copyWith(color: Colors.white)),
                        if (detail.isNotEmpty)
                          Text(detail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodyMedium?.copyWith(color: Colors.white70)),
                      ],
                    ),
                  ),
                  ValueListenableBuilder<PlayerSettings>(
                    valueListenable: SettingsStore.instance,
                    builder: (_, s, _) => _BadgeButton(label: s.videoDecoder.badge, onPressed: onDecoder),
                  ),
                  const SizedBox(width: 12),
                  _RoundIconButton(icon: Icons.replay, tooltip: 'Start over', onPressed: onRestart),
                  const SizedBox(width: 12),
                  _RoundIconButton(icon: Icons.settings, tooltip: 'Settings', onPressed: onSettings),
                ],
              ),
            ),
          ),
        ),
        const Spacer(),
        if (scrubTarget != null && player.state.duration > Duration.zero)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 120),
            child: Align(
              alignment: Alignment(
                (scrubTarget!.inMilliseconds / player.state.duration.inMilliseconds).clamp(0.0, 1.0) * 2 - 1,
                0,
              ),
              child: SeekPreviewBubble(
                target: scrubTarget!,
                current: player.state.position,
                duration: player.state.duration,
                image: scrubImage,
              ),
            ),
          ),
        // Seek bar.
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0x99000000)],
            ),
          ),
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 4),
          child: Row(
            children: [
              StreamBuilder<bool>(
                stream: player.stream.playing,
                initialData: player.state.playing,
                builder: (context, snap) => IconButton.filled(
                  focusNode: playFocus,
                  iconSize: 32,
                  onPressed: player.playOrPause,
                  icon: Icon(snap.data == true ? Icons.pause : Icons.play_arrow),
                  tooltip: snap.data == true ? 'Pause' : 'Play',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SeekBar(
                  player: player,
                  scrubTarget: scrubTarget,
                  focusNode: seekFocus,
                  onKey: onSeekKey,
                ),
              ),
            ],
          ),
        ),
        // Action row.
        Container(
          color: const Color(0xD9000000),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _ActionButton(icon: Icons.aspect_ratio, label: 'Aspect Ratio (${aspect.label})', onPressed: onAspect),
                    StreamBuilder<double>(
                      stream: player.stream.rate,
                      initialData: player.state.rate,
                      builder: (_, snap) => _ActionButton(
                        icon: Icons.speed,
                        label: 'Speed (${_fmtRate(snap.data ?? 1)}x)',
                        onPressed: onSpeed,
                      ),
                    ),
                    _ActionButton(icon: Icons.audiotrack, label: 'Audio', onPressed: onAudio),
                    _ActionButton(icon: Icons.closed_caption, label: 'Subtitles', onPressed: onSubtitles),
                  ],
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
  const _RoundIconButton({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon),
      style: IconButton.styleFrom(
        backgroundColor: Colors.white24,
        foregroundColor: Colors.white,
        focusColor: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

class _BadgeButton extends StatelessWidget {
  const _BadgeButton({required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: Colors.white54),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(52, 36),
      ),
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.icon, required this.label, required this.onPressed});
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 26),
        label: Text(label, style: const TextStyle(fontSize: 16)),
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
      ),
    );
  }
}

class _SeekBar extends StatelessWidget {
  const _SeekBar({
    required this.player,
    required this.scrubTarget,
    required this.focusNode,
    required this.onKey,
  });
  final Player player;
  final Duration? scrubTarget;
  final FocusNode focusNode;
  final FocusOnKeyEventCallback onKey;

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: Colors.white,
      fontSize: 16,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final primary = Theme.of(context).colorScheme.primary;
    return StreamBuilder<Duration>(
      stream: player.stream.position,
      initialData: player.state.position,
      builder: (_, snap) {
        final pos = scrubTarget ?? snap.data ?? Duration.zero;
        final dur = player.state.duration;
        if (dur <= Duration.zero) {
          return const Row(children: [
            Icon(Icons.circle, color: Colors.red, size: 12),
            SizedBox(width: 8),
            Text('LIVE', style: style),
          ]);
        }
        final value = (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0).toDouble();
        final focused = focusNode.hasFocus;
        return Row(
          children: [
            Text(_fmt(pos), style: style),
            const SizedBox(width: 12),
            Expanded(
              child: Focus(
                focusNode: focusNode,
                onKeyEvent: onKey,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: focused ? 18 : 10,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: focused ? Colors.white : Colors.transparent, width: 2),
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: value,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: primary, borderRadius: BorderRadius.circular(9)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(_fmt(dur), style: style),
          ],
        );
      },
    );
  }
}
