import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'diagnostics.dart';
import 'opensubtitles.dart';
import 'pro_billing.dart';
import 'resume_store.dart';
import 'settings.dart';

/// The audio and video options, laid out like MX Player / VLC settings.
/// Used full screen from the home screen and inside the in-player menu.
class SettingsList extends StatelessWidget {
  const SettingsList({super.key, this.leading = const [], this.subtitleTiming, this.diagnosticsDetails});

  /// Extra tiles shown first (the in-player menu puts track pickers here).
  final List<Widget> leading;
  final Widget? subtitleTiming;
  final Widget? diagnosticsDetails;

  @override
  Widget build(BuildContext context) {
    final store = SettingsStore.instance;
    return ValueListenableBuilder<PlayerSettings>(
      valueListenable: store,
      builder: (context, s, _) {
        final passthrough = s.audioDecoding == AudioDecoding.passthrough;
        // D-pad focus needs to see enabled rows beyond a run of disabled controls.
        // Keep all settings mounted so navigation can scroll to those rows.
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: ListBody(children: [
            ...leading,
            const SectionHeader('Playback'),
            ChoiceTile<int>(
              title: 'Seek step',
              value: s.seekStepSeconds,
              values: PlayerSettings.seekSteps,
              label: (v) => v < 60 ? '$v seconds' : '1 minute',
              description: (v) => 'How far Left/Right and double-tap jump. Holding the button speeds up.',
              onChanged: (v) => store.update((s) => s.copyWith(seekStepSeconds: v)),
              autofocus: leading.isEmpty,
            ),
            ChoiceTile<int>(
              title: 'Controls hide after',
              value: s.hideDelaySeconds,
              values: PlayerSettings.hideDelays,
              label: (v) => v == 0 ? 'Never' : '$v seconds',
              description: (v) => v == 0
                  ? 'The controls stay up until you press Back.'
                  : 'How long the controls stay up while a video plays.',
              onChanged: (v) => store.update((s) => s.copyWith(hideDelaySeconds: v)),
            ),
            ChoiceTile<BufferPreset>(
              title: 'Stream buffer',
              value: s.buffer,
              values: BufferPreset.values,
              label: (v) => v.label,
              description: (v) => v.description,
              onChanged: (v) => store.update((s) => s.copyWith(buffer: v)),
            ),
            const _ClearCacheTile(),
            const SectionHeader('Video'),
            ChoiceTile<PlaybackEngine>(
              title: 'Playback engine',
              value: s.engine,
              values: PlaybackEngine.values,
              label: (v) => v.label,
              description: (v) => v == PlaybackEngine.exoplayer
                  ? '${v.description} The decoder, GPU picture options and subtitle timing apply to mpv only.'
                  : v.description,
              onChanged: (v) => store.update((s) => s.copyWith(engine: v)),
            ),
            ChoiceTile<VideoDecoder>(
              title: 'Decoder',
              value: s.videoDecoder,
              values: VideoDecoder.values,
              label: (v) => '${v.badge}  ${v.label}',
              description: (v) => v.description,
              onChanged: (v) => store.update((s) => s.copyWith(videoDecoder: v)),
            ),
            if (s.videoDecoder == VideoDecoder.hardware || s.engine == PlaybackEngine.exoplayer)
              const ListTile(
                dense: true,
                leading: Icon(Icons.info_outline),
                title: Text('Scaling, sharpening and debanding need the mpv engine with HW+ or SW. With HW or '
                    'ExoPlayer the TV draws the picture itself; use your TV\'s own picture settings (for example '
                    'Reality Creation) instead.'),
              ),
            ChoiceTile<ScalingQuality>(
              enabled: s.videoDecoder != VideoDecoder.hardware && s.engine == PlaybackEngine.mpv,
              title: 'Scaling quality (GPU)',
              value: s.scaling,
              values: ScalingQuality.values,
              label: (v) => v.label,
              description: (v) => v.description,
              onChanged: (v) => store.update((s) => s.copyWith(scaling: v)),
            ),
            ChoiceTile<SharpenLevel>(
              enabled: s.videoDecoder != VideoDecoder.hardware && s.engine == PlaybackEngine.mpv,
              title: 'Sharpening (GPU)',
              value: s.sharpen,
              values: SharpenLevel.values,
              label: (v) => v.label,
              description: (v) => v == SharpenLevel.off
                  ? 'Picture as broadcast.'
                  : 'Adaptive sharpening that brings out fine detail without halos.',
              onChanged: (v) => store.update((s) => s.copyWith(sharpen: v)),
            ),
            SwitchListTile(
              title: const Text('Debanding (GPU)'),
              subtitle: const Text('Smooths colour banding in skies and dark scenes on compressed streams.'),
              value: s.deband,
              onChanged: s.videoDecoder == VideoDecoder.hardware || s.engine == PlaybackEngine.exoplayer
                  ? null
                  : (v) => store.update((s) => s.copyWith(deband: v)),
            ),
            const SectionHeader('Audio'),
            ChoiceTile<AudioConnection>(
              title: 'Sound system connection',
              value: s.connection,
              values: AudioConnection.values,
              label: (v) => v.label,
              description: (v) => v.description,
              onChanged: (v) => store.update((s) => v.applyTo(s)),
            ),
            ChoiceTile<AudioDecoding>(
              title: 'Audio decoding',
              value: s.audioDecoding,
              values: AudioDecoding.values,
              label: (v) => v.label,
              description: (v) => v.description,
              onChanged: (v) => store.update((s) => s.copyWith(audioDecoding: v)),
            ),
            if (passthrough) ...[
              _PassthroughSwitch('Dolby Digital (AC3)', s.passthroughAc3,
                  (v) => store.update((s) => s.copyWith(passthroughAc3: v))),
              _PassthroughSwitch('Dolby Digital Plus (E-AC3)', s.passthroughEac3,
                  (v) => store.update((s) => s.copyWith(passthroughEac3: v))),
              _PassthroughSwitch('DTS / DTS-HD', s.passthroughDts,
                  (v) => store.update((s) => s.copyWith(passthroughDts: v))),
              _PassthroughSwitch('Dolby TrueHD', s.passthroughTrueHd,
                  (v) => store.update((s) => s.copyWith(passthroughTrueHd: v))),
            ],
            ChoiceTile<AudioOutput>(
              title: 'Speaker output',
              value: s.audioOutput,
              values: AudioOutput.values,
              label: (v) => v.label,
              description: (v) => v.description,
              onChanged: (v) => store.update((s) => s.copyWith(audioOutput: v)),
            ),
            _CenterMixTile(
              enabled: s.audioOutput.downmixes || s.audioOutput.multichannel,
              multichannel: s.audioOutput.multichannel,
              db: s.centerMixDb,
              onChanged: (v) => store.update((s) => s.copyWith(centerMixDb: v)),
            ),
            ChoiceTile<SurroundMix>(
              title: 'Surround channels',
              enabled: s.audioOutput.downmixes,
              value: s.surroundMix,
              values: SurroundMix.values,
              label: (v) => v.label,
              description: (v) => 'Rear speakers mixed into left and right at ${v.label.toLowerCase()}.',
              onChanged: (v) => store.update((s) => s.copyWith(surroundMix: v)),
            ),
            ChoiceTile<BassInStereo>(
              title: 'Subwoofer (LFE) in stereo',
              enabled: s.audioOutput == AudioOutput.stereo,
              value: s.bassInStereo,
              values: BassInStereo.values,
              label: (v) => v.label,
              description: (v) => v == BassInStereo.mixIn
                  ? 'Keeps explosions and music bass when there is no subwoofer.'
                  : 'Standard Dolby behaviour. Bass-only content is lost.',
              onChanged: (v) => store.update((s) => s.copyWith(bassInStereo: v)),
            ),
            SwitchListTile(
              title: const Text('Maintain original volume on downmix'),
              subtitle: const Text(
                  'On: keeps full loudness so a center boost really lifts voices. Very loud scenes can clip. '
                  'Off: no clipping ever, but everything plays quieter.'),
              value: s.maintainVolume,
              onChanged: s.audioOutput.downmixes
                  ? (v) => store.update((s) => s.copyWith(maintainVolume: v))
                  : null,
            ),
            const SectionHeader('Subtitles'),
            ?subtitleTiming,
            const _OpenSubtitlesAccountTile(),
            ChoiceTile<String>(
              title: 'Preferred language',
              value: s.subtitleLanguage,
              values: [for (final l in subtitleLanguages) l.$1],
              label: (v) => subtitleLanguages.firstWhere((l) => l.$1 == v).$2,
              description: (v) => v == 'system'
                  ? 'Your TV\'s language, then English.'
                  : v == 'none'
                      ? 'Subtitles start off. You can still turn them on in the player.'
                      : 'Picks this language when a video has it, otherwise English.',
              onChanged: (v) => store.update((s) => s.copyWith(subtitleLanguage: v)),
            ),
            ChoiceTile<SubtitleSize>(
              title: 'Size',
              value: s.subtitleSize,
              values: SubtitleSize.values,
              label: (v) => v.label,
              onChanged: (v) => store.update((s) => s.copyWith(subtitleSize: v)),
            ),
            ChoiceTile<SubtitleColor>(
              title: 'Text colour',
              value: s.subtitleColor,
              values: SubtitleColor.values,
              label: (v) => v.label,
              onChanged: (v) => store.update((s) => s.copyWith(subtitleColor: v)),
            ),
            ChoiceTile<SubtitleOutline>(
              title: 'Outline colour',
              value: s.subtitleOutline,
              values: SubtitleOutline.values,
              label: (v) => v.label,
              onChanged: (v) => store.update((s) => s.copyWith(subtitleOutline: v)),
            ),
            ChoiceTile<SubtitleOutlineWidth>(
              title: 'Outline thickness',
              enabled: s.subtitleOutline != SubtitleOutline.none,
              value: s.subtitleOutlineWidth,
              values: SubtitleOutlineWidth.values,
              label: (v) => v.label,
              onChanged: (v) => store.update((s) => s.copyWith(subtitleOutlineWidth: v)),
            ),
            SwitchListTile(
              title: const Text('Background box'),
              subtitle: const Text('A see-through black box behind the text.'),
              value: s.subtitleBackground,
              onChanged: (v) => store.update((s) => s.copyWith(subtitleBackground: v)),
            ),
            ChoiceTile<int>(
              title: 'Position',
              value: s.subtitleLift,
              values: PlayerSettings.subtitleLifts,
              label: (v) => v == 0 ? 'Bottom' : 'Raised $v%',
              onChanged: (v) => store.update((s) => s.copyWith(subtitleLift: v)),
            ),
            SwitchListTile(
              title: const Text('Override styled subtitles'),
              subtitle: const Text('Use this look for subtitles that come with their own styling (ASS/SSA) too.'),
              value: s.overrideStyledSubtitles,
              onChanged: (v) => store.update((s) => s.copyWith(overrideStyledSubtitles: v)),
            ),
            const SectionHeader('About'),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Open-source licenses'),
              subtitle: const Text('libmpv, FFmpeg, ExoPlayer, Flutter and the other components KibaPlayer uses.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'KibaPlayer',
                applicationLegalese: 'Copyright (c) 2026 Pedro Delgado. Personal, non-commercial use only. '
                    'Third-party components keep their own licenses, listed below.',
              ),
            ),
            const SectionHeader('Diagnostics'),
            ListTile(
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text('View diagnostics log'),
              subtitle: ValueListenableBuilder(
                valueListenable: DiagLog.messageCount,
                builder: (_, count, _) => Text(switch (count) {
                  0 => 'No problems logged yet.',
                  1 => '1 message from the player.',
                  _ => '$count messages from the player.',
                }),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DiagnosticsScreen()),
              ),
            ),
            SwitchListTile(
              title: const Text('Stream info overlay'),
              subtitle: const Text('Shows resolution, frame rate, codecs, decoder, bitrate, buffer and dropped '
                  'frames while the controls are up.'),
              value: s.showStreamInfo,
              onChanged: (v) => store.update((s) => s.copyWith(showStreamInfo: v)),
            ),
            SwitchListTile(
              title: const Text('Save diagnostics log'),
              subtitle: const Text('Keeps the player log in a file so it survives a crash. Links are saved '
                  'without account details.'),
              value: s.saveLog,
              onChanged: (v) => store.update((s) => s.copyWith(saveLog: v)),
            ),
            ?diagnosticsDetails,
          ]),
        );
      },
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Player settings')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: const SettingsList(),
        ),
      ),
    );
  }
}

class _ClearCacheTile extends StatelessWidget {
  const _ClearCacheTile();

  Future<void> _clearTemporaryFiles() async {
    final directory = await getTemporaryDirectory();
    await for (final entry in directory.list(followLinks: false)) {
      await entry.delete(recursive: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.history),
      title: const Text('Clear cache'),
      subtitle: const Text('Removes temporary files, downloaded subtitles, and saved playback positions.'),
      onTap: () async {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Clear cache?'),
            content: const Text('Delete temporary files and downloaded subtitles, and clear saved playback positions?'),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Clear cache'),
              ),
            ],
          ),
        );
        if (confirmed != true || !context.mounted) return;
        String message;
        try {
          await Future.wait([_clearTemporaryFiles(), ResumeStore.clear(), OpenSubtitles.clearCache()]);
          message = 'Cache cleared.';
        } catch (_) {
          message = 'Could not clear the cache.';
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
        }
      },
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(text.toUpperCase(),
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
            letterSpacing: 1.2,
          )),
    );
  }
}

/// A row that shows the current choice and opens a picker, like VLC's list preferences.
class ChoiceTile<T> extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.title,
    required this.value,
    required this.values,
    required this.label,
    required this.onChanged,
    this.description,
    this.enabled = true,
    this.autofocus = false,
    this.subtitleHint,
  });

  final String title;
  final T value;
  final List<T> values;
  final String Function(T) label;
  final String Function(T)? description;
  final ValueChanged<T> onChanged;
  final bool enabled;
  final bool autofocus;
  final String? subtitleHint;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      enabled: enabled,
      autofocus: autofocus,
      title: Text(title),
      subtitle: Text(subtitleHint == null ? label(value) : '${label(value)}\n$subtitleHint'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final picked = await showDialog<T>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(title),
            children: [
              for (final v in values)
                _OptionRow<T>(
                  value: v,
                  selected: v == value,
                  label: label(v),
                  description: description?.call(v),
                ),
            ],
          ),
        );
        if (picked != null) onChanged(picked);
      },
    );
  }
}

class _OptionRow<T> extends StatelessWidget {
  const _OptionRow({
    required this.value,
    required this.selected,
    required this.label,
    this.description,
  });

  final T value;
  final bool selected;
  final String label;
  final String? description;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      autofocus: selected,
      selected: selected,
      leading: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          color: selected ? Theme.of(context).colorScheme.primary : null),
      title: Text(label),
      subtitle: description == null ? null : Text(description!),
      onTap: () => Navigator.of(context).pop(value),
    );
  }
}

class _PassthroughSwitch extends StatelessWidget {
  const _PassthroughSwitch(this.label, this.value, this.onChanged);
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: const EdgeInsets.only(left: 40, right: 16),
      title: Text('Pass through $label'),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// Kodi-style "Downmix: Center Mix Level" slider, -10 to +30 dB relative to the -3 dB default.
/// On a remote, Left and Right change it 1 dB at a time.
/// Center channel level, built for the TV remote.
///
/// Up / Down move between settings as normal. OK (or Right) selects the row and
/// turns on adjust mode. In adjust mode Left / Right change the value and OK or Back
/// leaves it. Up / Down also leave adjust mode and carry on moving between settings,
/// so the remote can never get stuck on this row.
class _CenterMixTile extends StatefulWidget {
  const _CenterMixTile({
    required this.enabled,
    required this.multichannel,
    required this.db,
    required this.onChanged,
  });
  final bool enabled;
  final bool multichannel;
  final int db;
  final ValueChanged<int> onChanged;

  @override
  State<_CenterMixTile> createState() => _CenterMixTileState();
}

class _CenterMixTileState extends State<_CenterMixTile> {
  final _focus = FocusNode(debugLabel: 'center-mix');
  bool _focused = false;
  bool _adjusting = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _setAdjusting(bool value) {
    if (_adjusting == value) return;
    setState(() => _adjusting = value);
  }

  void _nudge(int delta) {
    final next = (widget.db + delta).clamp(CenterMix.minDb, CenterMix.maxDb);
    if (next != widget.db) widget.onChanged(next);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final isOk = key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space;

    if (!_adjusting) {
      if (isOk && event is KeyDownEvent) {
        _setAdjusting(true);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight && event is KeyDownEvent) {
        _setAdjusting(true);
        return KeyEventResult.handled;
      }
      // Up / Down / Left fall through to normal focus movement.
      return KeyEventResult.ignored;
    }

    // Adjust mode.
    if (key == LogicalKeyboardKey.arrowLeft) {
      _nudge(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _nudge(1);
      return KeyEventResult.handled;
    }
    if (isOk || key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _setAdjusting(false);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      _setAdjusting(false);
      return KeyEventResult.ignored; // carry on moving between settings
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = widget.enabled;
    final muted = enabled ? null : theme.disabledColor;
    final active = _focused && enabled;
    final title = widget.multichannel ? 'Center channel boost' : 'Downmix: center mix level';
    final detail = !enabled
        ? 'Applies when Speaker output is Stereo, 2.1, 5.1 or 7.1.'
        : widget.multichannel
            ? 'Raises the center (dialogue) channel before it is sent to your soundbar.'
            : 'Raises the center (dialogue) channel when 5.1 is mixed down, relative to the standard -3 dB.';

    // PopScope: while adjusting, Back leaves adjust mode instead of closing the screen.
    return PopScope(
      canPop: !_adjusting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _setAdjusting(false);
      },
      child: Focus(
        focusNode: _focus,
        canRequestFocus: enabled,
        onKeyEvent: _onKey,
        onFocusChange: (f) {
          setState(() {
            _focused = f;
            if (!f) _adjusting = false;
          });
        },
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          decoration: BoxDecoration(
            color: _adjusting
                ? scheme.primaryContainer
                : active
                    ? theme.focusColor
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? scheme.onSurface : Colors.transparent,
              width: 2,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.bodyLarge?.copyWith(color: muted)),
                    const SizedBox(height: 2),
                    Text(detail,
                        style: theme.textTheme.bodyMedium?.copyWith(color: muted ?? theme.hintColor)),
                  ],
                ),
              ),
              if (enabled) ...[
                const SizedBox(width: 12),
                Icon(Icons.chevron_left,
                    color: _adjusting ? scheme.primary : Colors.transparent),
                SizedBox(
                  width: 96,
                  child: Text(
                    _shortDb(widget.db),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: _adjusting ? scheme.primary : null,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right,
                    color: _adjusting ? scheme.primary : Colors.transparent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _shortDb(int db) => db == 0 ? '0 dB' : '${db > 0 ? '+' : ''}$db dB';


/// Optional OpenSubtitles account for online subtitle searches and downloads.
class _OpenSubtitlesAccountTile extends StatefulWidget {
  const _OpenSubtitlesAccountTile();

  @override
  State<_OpenSubtitlesAccountTile> createState() => _OpenSubtitlesAccountTileState();
}

class _OpenSubtitlesAccountTileState extends State<_OpenSubtitlesAccountTile> {
  String? _username;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final a = await OpenSubtitlesAccount.load();
      if (mounted) setState(() => _username = a?.$1);
    } catch (_) {
      if (mounted) setState(() => _username = null);
    }
  }

  Future<void> _edit() async {
    if (!await ProBilling.requirePro(context) || !mounted) return;
    await showOpenSubtitlesAccount(context, username: _username);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.account_circle_outlined),
      title: const Text('OpenSubtitles account'),
      subtitle: Text(_username == null
          ? 'Sign in to use your account for online subtitles'
          : 'Account saved as $_username'),
      trailing: const Icon(Icons.chevron_right),
      onTap: _edit,
    );
  }
}

Future<bool> showOpenSubtitlesAccount(BuildContext context, {String? username}) async {
  final user = TextEditingController(text: username ?? '');
  final pass = TextEditingController();
  String? message;
  var busy = false;
  final navigator = Navigator.of(context, rootNavigator: true);
  final dialog = DialogRoute<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialog) => PopScope(
        canPop: !busy,
        child: AlertDialog(
          scrollable: true,
          title: const Text('OpenSubtitles account'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(kStoreBuild
                    ? 'Sign in with your OpenSubtitles.com account to search and download subtitles.'
                    : 'Sign in with your OpenSubtitles.com account to use your account for online subtitles.'),
                const SizedBox(height: 16),
                TextField(
                  controller: user,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Username', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pass,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
                ),
                if (message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(message!)),
              ],
            ),
          ),
          actions: [
            if (username != null)
              TextButton(
                onPressed: busy ? null : () async {
                  setDialog(() => busy = true);
                  try {
                    await OpenSubtitlesAccount.clear();
                    if (context.mounted) Navigator.of(context).pop();
                  } catch (_) {
                    if (context.mounted) {
                      setDialog(() {
                        busy = false;
                        message = 'Could not remove the saved account. Try again.';
                      });
                    }
                  }
                },
                child: const Text('Sign out'),
              ),
            TextButton(onPressed: busy ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
            FilledButton(
              onPressed: busy ? null : () async {
                final u = user.text.trim();
                final p = pass.text;
                if (u.isEmpty || p.isEmpty) {
                  setDialog(() => message = 'Enter your username and password.');
                  return;
                }
                setDialog(() {
                  busy = true;
                  message = 'Signing in…';
                });
                try {
                  final allowed = await OpenSubtitles().signIn(u, p);
                  await OpenSubtitlesAccount.save(u, p);
                  DiagLog.add('OPENSUBTITLES signed in${allowed == null ? '' : ', $allowed downloads a day'}');
                  if (context.mounted) Navigator.of(context).pop(true);
                } on OpenSubtitlesException catch (e) {
                  if (context.mounted) {
                    setDialog(() {
                      busy = false;
                      message = e.friendly;
                    });
                  }
                } catch (_) {
                  if (context.mounted) {
                    setDialog(() {
                      busy = false;
                      message = 'Could not sign in or save the account. Try again.';
                    });
                  }
                }
              },
              child: const Text('Sign in'),
            ),
          ],
        ),
      ),
    ),
  );
  final signedIn = await navigator.push(dialog);
  await dialog.completed;
  user.dispose();
  pass.dispose();
  return signedIn == true;
}
