import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'player_engine.dart';
import 'settings_screen.dart';

// ---- Track helpers, shared with the player's action row ----

List<VideoTrack> videoTracksOf(Player p) =>
    [VideoTrack.no(), ...p.state.tracks.video.where((t) => t.id != 'auto' && t.id != 'no')];

List<AudioTrack> audioTracksOf(Player p) =>
    p.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();

List<SubtitleTrack> subtitleTracksOf(Player p) =>
    [SubtitleTrack.no(), ...p.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no')];

T _current<T>(String id, List<T> tracks, String Function(T) idOf) =>
    tracks.firstWhere((t) => idOf(t) == id, orElse: () => tracks.first);

VideoTrack currentVideo(Player p, List<VideoTrack> t) => _current(p.state.track.video.id, t, (x) => x.id);
AudioTrack currentAudio(Player p, List<AudioTrack> t) => _current(p.state.track.audio.id, t, (x) => x.id);
SubtitleTrack currentSubtitle(Player p, List<SubtitleTrack> t) =>
    _current(p.state.track.subtitle.id, t, (x) => x.id);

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
Future<void> showPlayerMenu(BuildContext context, Player player, PlayerEngine engine) {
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
          color: const Color(0xF21C1C1E),
          child: SafeArea(child: _PlayerMenu(player: player, engine: engine)),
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
  const _PlayerMenu({required this.player, required this.engine});
  final Player player;
  final PlayerEngine engine;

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
            stream: player.stream.track,
            initialData: player.state.track,
            builder: (context, _) => StreamBuilder<Tracks>(
              stream: player.stream.tracks,
              initialData: player.state.tracks,
              builder: (context, _) {
                final video = videoTracksOf(player);
                final audio = audioTracksOf(player);
                final subs = subtitleTracksOf(player);
                final firstFocus = audio.isNotEmpty ? currentAudio(player, audio) : null;
                return SettingsList(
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
                    _InfoPanel(engine: engine),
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
  const _InfoPanel({required this.engine});
  final PlayerEngine engine;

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
    final info = await widget.engine.info();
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
