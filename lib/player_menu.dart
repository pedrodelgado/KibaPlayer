import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'playback.dart';
import 'player_engine.dart';
import 'settings_screen.dart';

// ---- Track helpers, shared with the player's action row ----

List<VideoTrack> videoTracksOf(Playback p) =>
    [VideoTrack.no(), ...p.tracks.video.where((t) => t.id != 'auto' && t.id != 'no')];

List<AudioTrack> audioTracksOf(Playback p) =>
    p.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();

List<SubtitleTrack> subtitleTracksOf(Playback p) =>
    [SubtitleTrack.no(), ...p.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no')];

T _current<T>(String id, List<T> tracks, String Function(T) idOf) =>
    tracks.firstWhere((t) => idOf(t) == id, orElse: () => tracks.first);

/// The playing video track. While mpv picks it by itself the id is "auto"; that means the
/// first real track is playing, not "Disable".
VideoTrack currentVideo(Playback p, List<VideoTrack> t) {
  final id = p.track.video.id;
  if (id == 'auto' && t.length > 1) return t[1];
  return _current(id, t, (x) => x.id);
}

AudioTrack currentAudio(Playback p, List<AudioTrack> t) {
  final id = p.track.audio.id;
  if (id == 'auto' && t.isNotEmpty) {
    return t.firstWhere((x) => x.isDefault == true, orElse: () => t.first);
  }
  return _current(id, t, (x) => x.id);
}
SubtitleTrack currentSubtitle(Playback p, List<SubtitleTrack> t) =>
    _current(p.track.subtitle.id, t, (x) => x.id);

String videoTrackLabel(VideoTrack t) {
  if (t.id == 'no') return 'Disable';
  return [
    t.id,
    if (t.codec != null) t.codec!,
    if (t.w != null && t.h != null) '${t.w} x ${t.h}',
    if (t.fps != null) '${t.fps!.toStringAsFixed(t.fps! % 1 == 0 ? 0 : 3)} fps',
    if (t.title != null) t.title!,
  ].join(', ');
}

String audioTrackLabel(AudioTrack t) {
  return [
    t.id,
    if (t.codec != null) t.codec!,
    if (t.channels != null) t.channels! else if (t.channelscount != null) '${t.channelscount} ch',
    if (t.bitrate != null && t.bitrate! > 0) '${(t.bitrate! / 1000).round()} kb/s',
    if (t.samplerate != null) '${t.samplerate} Hz',
    t.language ?? 'und',
    if (t.title != null) t.title!,
  ].join(', ');
}

String subtitleTrackLabel(SubtitleTrack t) {
  if (t.id == 'no') return 'Disable';
  return [
    t.id,
    if (t.codec != null) t.codec!,
    t.language ?? 'und',
    if (t.title != null) t.title!,
    if (t.uri) 'external',
  ].join(', ');
}

/// Settings panel that slides in from the right: tracks, then audio and video options,
/// then live playback info.
Future<void> showPlayerMenu(BuildContext context, Playback player) {
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close settings',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, _, _) => Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: (MediaQuery.sizeOf(context).width * 0.9).clamp(300.0, 520.0),
        height: double.infinity,
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: SafeArea(child: _PlayerMenu(player: player)),
        ),
      ),
    ),
    transitionBuilder: (context, anim, _, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero)
          .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
      child: child,
    ),
  );
}

class _PlayerMenu extends StatelessWidget {
  const _PlayerMenu({required this.player});
  final Playback player;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              IconButton.filled(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Back',
              ),
              const SizedBox(width: 16),
              Text('Settings', style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
        ),
        Divider(height: 1, color: scheme.outlineVariant),
        Expanded(
          child: StreamBuilder<Track>(
            stream: player.trackStream,
            initialData: player.track,
            builder: (context, _) => StreamBuilder<Tracks>(
              stream: player.tracksStream,
              initialData: player.tracks,
              builder: (context, _) {
                final video = videoTracksOf(player);
                final audio = audioTracksOf(player);
                final subs = subtitleTracksOf(player);
                final firstFocus = audio.isNotEmpty ? currentAudio(player, audio) : null;
                return SettingsList(
                  subtitleTiming: ListTile(
                    leading: const Icon(Icons.av_timer),
                    title: const Text('Subtitle timing'),
                    subtitle: Text(player.isMpv ? 'Adjust timing for this video' : 'Available with the mpv engine'),
                    trailing: const Icon(Icons.chevron_right),
                    enabled: player.isMpv,
                    onTap: player.isMpv
                        ? () => showDialog<void>(
                              context: context,
                              builder: (_) => SubtitleDelayDialog(playback: player),
                            )
                        : null,
                  ),
                  leading: [
                    _TrackSection<VideoTrack>(
                      icon: Icons.movie_outlined,
                      title: 'Video Tracks',
                      tracks: video,
                      current: currentVideo(player, video),
                      label: videoTrackLabel,
                      onSelect: player.setVideoTrack,
                    ),
                    _TrackSection<AudioTrack>(
                      icon: Icons.music_note,
                      title: 'Audio Tracks',
                      tracks: audio,
                      current: firstFocus,
                      autofocusCurrent: true,
                      label: audioTrackLabel,
                      onSelect: player.setAudioTrack,
                    ),
                    _TrackSection<SubtitleTrack>(
                      icon: Icons.closed_caption_outlined,
                      title: 'Subtitle Tracks',
                      tracks: subs,
                      current: currentSubtitle(player, subs),
                      autofocusCurrent: firstFocus == null,
                      label: subtitleTrackLabel,
                      onSelect: player.setSubtitleTrack,
                    ),
                  ],
                  trailing: [
                    const SectionHeader('Playback info'),
                    _InfoPanel(playback: player),
                    const SizedBox(height: 24),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// A heading with an icon, then one radio row per track, like the reference layout.
class _TrackSection<T> extends StatelessWidget {
  const _TrackSection({
    required this.icon,
    required this.title,
    required this.tracks,
    required this.current,
    required this.label,
    required this.onSelect,
    this.autofocusCurrent = false,
  });

  final IconData icon;
  final String title;
  final List<T> tracks;
  final T? current;
  final String Function(T) label;
  final Future<void> Function(T) onSelect;
  final bool autofocusCurrent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Row(children: [
            Icon(icon, size: 26),
            const SizedBox(width: 12),
            Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
          ]),
        ),
        if (tracks.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(56, 4, 16, 8),
            child: Text('None in this stream', style: TextStyle(color: Colors.white60)),
          ),
        for (final t in tracks)
          ListTile(
            dense: true,
            selected: t == current,
            autofocus: autofocusCurrent && t == current,
            contentPadding: const EdgeInsets.only(left: 24, right: 16),
            leading: Icon(
              t == current ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              color: t == current ? theme.colorScheme.primary : Colors.white70,
            ),
            title: Text(label(t), style: const TextStyle(fontSize: 15)),
            onTap: () => onSelect(t),
          ),
      ],
    );
  }
}

/// Live readout so you can confirm the decoder and the real speaker layout being sent out.
class _InfoPanel extends StatefulWidget {
  const _InfoPanel({required this.playback});
  final Playback playback;

  @override
  State<_InfoPanel> createState() => _InfoPanelState();
}

class _InfoPanelState extends State<_InfoPanel> {
  PlaybackInfo? _info;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  Future<void> _refresh() async {
    final info = await widget.playback.info();
    if (mounted) setState(() => _info = info);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i = _info;
    if (i == null) return const SizedBox(height: 48);
    String or(String v) => v.isEmpty ? '-' : v;
    final rows = <(String, String)>[
      ('Video', '${or(i.videoCodec)}  ${i.resolution == 'x' ? '' : i.resolution}'),
      ('Frame rate', or(i.fps)),
      ('Decoder', i.decoderLabel),
      ('Audio in', '${or(i.audioCodec)}  ${i.audioIn}'),
      (
        'Audio out',
        i.isPassthrough
            ? 'Passthrough (${i.audioOutFormat})'
            : '${or(i.audioOut)}  ${i.sampleRate.isEmpty ? '' : '${i.sampleRate} Hz'}'
      ),
    ];
    final style = Theme.of(context).textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          for (final (k, v) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 96, child: Text(k, style: style?.copyWith(color: Colors.white60))),
                  Expanded(child: Text(v, style: style)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Netflix-style stream details over the video, for the "Stream info overlay" setting.
class StreamInfoPanel extends StatefulWidget {
  const StreamInfoPanel({super.key, required this.playback});
  final Playback playback;

  @override
  State<StreamInfoPanel> createState() => _StreamInfoPanelState();
}

class _StreamInfoPanelState extends State<StreamInfoPanel> {
  PlaybackInfo? _info;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  Future<void> _refresh() async {
    final info = await widget.playback.info();
    if (!mounted) return;
    setState(() {
      _info = info;
      _position = widget.playback.position;
      _duration = widget.playback.duration;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String _t(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final i = _info;
    if (i == null) return const SizedBox.shrink();
    String or(String v) => v.isEmpty ? '-' : v;
    final fps = double.tryParse(i.fps);
    final rows = <(String, String)>[
      ('Video', '${or(i.videoCodec)}  ${i.resolution == 'x' ? '' : i.resolution}'),
      ('Frame rate', fps == null ? '-' : '${fps.toStringAsFixed(fps % 1 == 0 ? 0 : 3)} fps'),
      ('Range', '${or(i.dynamicRange)}${i.primaries.isEmpty ? '' : '  ${i.primaries}'}'),
      ('Decoder', i.decoderLabel),
      ('Container', or(i.container)),
      ('Bitrate', or(PlaybackInfo.kbps(i.videoBitrate))),
      ('Audio', '${or(i.audioCodec)}  ${i.audioIn}'),
      (
        'Audio out',
        i.isPassthrough
            ? 'Passthrough (${i.audioOutFormat})'
            : 'Decoded  ${or(i.audioOut)}  ${i.sampleRate.isEmpty ? '' : '${i.sampleRate} Hz'}'
      ),
      ('Position', '${_t(_position)} / ${_duration > Duration.zero ? _t(_duration) : 'live'}'),
      ('Buffer', or(i.bufferLabel)),
      ('Dropped', '${or(i.droppedFrames)} frames${i.decoderDrops.isEmpty ? '' : ', ${i.decoderDrops} by decoder'}'),
    ];
    const style = TextStyle(fontFamily: 'monospace', fontSize: 13, color: Colors.white, height: 1.35);
    return Container(
      width: 380,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (k, v) in rows)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 96, child: Text(k, style: style.copyWith(color: Colors.white60))),
              Expanded(child: Text(v, style: style)),
            ]),
        ],
      ),
    );
  }
}

/// Moves subtitles earlier or later for this video only, in 0.1 s steps.
class SubtitleDelayDialog extends StatefulWidget {
  const SubtitleDelayDialog({super.key, required this.playback});
  final Playback playback;

  @override
  State<SubtitleDelayDialog> createState() => _SubtitleDelayDialogState();
}

class _SubtitleDelayDialogState extends State<SubtitleDelayDialog> {
  double _delay = 0;

  @override
  void initState() {
    super.initState();
    widget.playback.subtitleDelay().then((d) {
      if (mounted) setState(() => _delay = d);
    });
  }

  Future<void> _set(double v) async {
    v = (v * 10).roundToDouble() / 10;
    final d = await widget.playback.subtitleDelay(v);
    if (mounted) setState(() => _delay = d);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.playback.isMpv) {
      return AlertDialog(
        title: const Text('Subtitle timing'),
        content: const Text('Subtitle timing works with the mpv engine. Switch the engine in Settings, '
            'or press the decoder button to change to HW.'),
        actions: [FilledButton(autofocus: true, onPressed: () => Navigator.of(context).pop(), child: const Text('OK'))],
      );
    }
    final label = _delay == 0
        ? 'In sync'
        : _delay > 0
            ? 'Subtitles ${_delay.toStringAsFixed(1)} s later'
            : 'Subtitles ${(-_delay).toStringAsFixed(1)} s earlier';
    return AlertDialog(
      title: const Text('Subtitle timing'),
      content: Text(label, style: Theme.of(context).textTheme.titleLarge),
      actions: [
        TextButton(onPressed: () => _set(_delay - 0.1), child: const Text('Earlier  -0.1 s')),
        TextButton(autofocus: true, onPressed: () => _set(_delay + 0.1), child: const Text('Later  +0.1 s')),
        TextButton(onPressed: () => _set(0), child: const Text('Reset')),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
      ],
    );
  }
}
