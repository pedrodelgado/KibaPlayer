import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'launch_request.dart';

/// Full-screen player. Works with touch on phones and with the D-pad on Android TV:
///   OK / Enter / Play-Pause  play or pause
///   Left / Right / Rewind / Fast-forward  seek 10 seconds
///   Up / Down / Menu  show the controls
///   Back  close and return to the IPTV app
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.request, required this.launchedExternally});

  final LaunchRequest request;

  /// True when another app opened us, so Back should return to it with a result.
  final bool launchedExternally;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  static const _seekStep = Duration(seconds: 10);
  static const _overlayTimeout = Duration(seconds: 4);

  late final Player _player = Player(
    configuration: const PlayerConfiguration(
      title: 'KibaPlayer',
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
    // Hardware decoding first. libmpv falls back to software decoding on its own
    // when the device can't handle a stream. A manual switch comes in step 2.
    configuration: const VideoControllerConfiguration(enableHardwareAcceleration: true),
  );

  final _focus = FocusNode();
  final _subs = <StreamSubscription>[];
  late LaunchRequest _request = widget.request;
  bool _overlay = true;
  bool _completed = false;
  bool _closing = false;
  String? _error;
  Timer? _hideTimer;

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
      _player.stream.error.listen((e) {
        if (mounted) setState(() => _error = e);
      }),
      _player.stream.playing.listen((_) => mounted ? setState(() {}) : null),
      LaunchChannel.instance.incoming.listen(_open),
    ]);
    _open(_request);
    _bumpOverlay();
  }

  Future<void> _open(LaunchRequest request) async {
    setState(() {
      _request = request;
      _error = null;
      _completed = false;
    });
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

  void _bumpOverlay() {
    _hideTimer?.cancel();
    if (!_overlay) setState(() => _overlay = true);
    _hideTimer = Timer(_overlayTimeout, () {
      if (mounted && _player.state.playing) setState(() => _overlay = false);
    });
  }

  void _seekBy(Duration delta) {
    final s = _player.state;
    var target = s.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (s.duration > Duration.zero && target > s.duration) target = s.duration;
    _player.seek(target);
    _bumpOverlay();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      if (event is KeyDownEvent) _player.playOrPause();
      _bumpOverlay();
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
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-_seekStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(_seekStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.contextMenu) {
      _bumpOverlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaStop) {
      _close();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    final s = _player.state;
    await _player.pause();
    if (widget.launchedExternally) {
      await LaunchChannel.instance.finish(
        position: s.position,
        duration: s.duration,
        completed: _completed,
      );
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _focus.dispose();
    _player.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (_overlay) {
                _hideTimer?.cancel();
                setState(() => _overlay = false);
              } else {
                _bumpOverlay();
              }
            },
            onDoubleTapDown: (d) {
              final half = MediaQuery.sizeOf(context).width / 2;
              _seekBy(d.localPosition.dx < half ? -_seekStep : _seekStep);
            },
            onDoubleTap: () {},
            child: Stack(
              fit: StackFit.expand,
              children: [
                Video(controller: _video, controls: NoVideoControls),
                _BufferingSpinner(player: _player),
                if (_error != null) _ErrorBanner(message: _error!),
                AnimatedOpacity(
                  opacity: _overlay ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: IgnorePointer(
                    ignoring: !_overlay,
                    child: _Overlay(
                      title: _request.displayTitle,
                      player: _player,
                      onPlayPause: () {
                        _player.playOrPause();
                        _bumpOverlay();
                      },
                      onSeekBack: () => _seekBy(-_seekStep),
                      onSeekForward: () => _seekBy(_seekStep),
                      onClose: _close,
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
        margin: const EdgeInsets.all(24),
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
    required this.player,
    required this.onPlayPause,
    required this.onSeekBack,
    required this.onSeekForward,
    required this.onClose,
  });

  final String title;
  final Player player;
  final VoidCallback onPlayPause;
  final VoidCallback onSeekBack;
  final VoidCallback onSeekForward;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xCC000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
          stops: [0, 0.25, 0.7, 1],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: onClose,
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    tooltip: 'Back',
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleLarge?.copyWith(color: Colors.white)),
                  ),
                ],
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    iconSize: 40,
                    onPressed: onSeekBack,
                    icon: const Icon(Icons.replay_10, color: Colors.white),
                  ),
                  const SizedBox(width: 24),
                  StreamBuilder<bool>(
                    stream: player.stream.playing,
                    initialData: player.state.playing,
                    builder: (_, snap) => IconButton(
                      iconSize: 56,
                      onPressed: onPlayPause,
                      icon: Icon(
                        snap.data == true ? Icons.pause_circle_filled : Icons.play_circle_filled,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 24),
                  IconButton(
                    iconSize: 40,
                    onPressed: onSeekForward,
                    icon: const Icon(Icons.forward_10, color: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _ProgressBar(player: player),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.player});
  final Player player;

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: player.stream.position,
      initialData: player.state.position,
      builder: (_, snap) {
        final pos = snap.data ?? Duration.zero;
        final dur = player.state.duration;
        final live = dur <= Duration.zero;
        final style = const TextStyle(color: Colors.white70, fontFeatures: [FontFeature.tabularFigures()]);
        if (live) {
          return Row(children: [
            const Icon(Icons.circle, color: Colors.red, size: 12),
            const SizedBox(width: 8),
            Text('LIVE', style: style),
          ]);
        }
        final value = (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
        return Row(
          children: [
            Text(_fmt(pos), style: style),
            const SizedBox(width: 12),
            Expanded(
              child: Slider(
                value: value,
                onChanged: (v) => player.seek(dur * v),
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
