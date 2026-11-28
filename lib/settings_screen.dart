import 'package:material_ui/material_ui.dart';

import 'settings.dart';

/// The audio and video options, laid out like MX Player / VLC settings.
/// Used full screen from the home screen and inside the in-player menu.
class SettingsList extends StatelessWidget {
  const SettingsList({super.key, this.leading = const [], this.trailing = const []});

  /// Extra tiles shown first (the in-player menu puts track pickers here).
  final List<Widget> leading;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final store = SettingsStore.instance;
    return ValueListenableBuilder<PlayerSettings>(
      valueListenable: store,
      builder: (context, s, _) {
        final passthrough = s.audioDecoding == AudioDecoding.passthrough;
        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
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
            SwitchListTile(
              title: const Text('Seek preview thumbnails'),
              subtitle: const Text('Shows a picture of where you will land while seeking movies and series. '
                  'Turn off if your provider allows only one connection at a time.'),
              value: s.seekPreview,
              onChanged: (v) => store.update((s) => s.copyWith(seekPreview: v)),
            ),
            const SectionHeader('Video'),
            ChoiceTile<VideoDecoder>(
              title: 'Decoder',
              value: s.videoDecoder,
              values: VideoDecoder.values,
              label: (v) => '${v.badge}  ${v.label}',
              description: (v) => v.description,
              onChanged: (v) => store.update((s) => s.copyWith(videoDecoder: v)),
            ),
            ChoiceTile<ScalingQuality>(
              title: 'Scaling quality (GPU)',
              value: s.scaling,
              values: ScalingQuality.values,
              label: (v) => v.label,
              description: (v) => v.description,
              onChanged: (v) => store.update((s) => s.copyWith(scaling: v)),
            ),
            ChoiceTile<SharpenLevel>(
              title: 'Sharpening (GPU)',
              subtitleHint: s.videoDecoder == VideoDecoder.hardware && s.sharpen != SharpenLevel.off
                  ? 'If you see no change, switch the decoder to HW+.'
                  : null,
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
              onChanged: (v) => store.update((s) => s.copyWith(deband: v)),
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
            ...trailing,
          ],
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
class _CenterMixTile extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = enabled ? null : theme.disabledColor;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(multichannel ? 'Center channel boost' : 'Downmix: center mix level',
              style: theme.textTheme.bodyLarge?.copyWith(color: muted)),
          const SizedBox(height: 2),
          Text(
            !enabled
                ? 'Applies when Speaker output is Stereo, 2.1, 5.1 or 7.1.'
                : multichannel
                    ? '${CenterMix.label(db)}. Raises the center (dialogue) channel before it is sent '
                        'to your soundbar.'
                    : '${CenterMix.label(db)}. Raises the center (dialogue) channel when 5.1 is mixed '
                        'down, relative to the standard -3 dB.',
            style: theme.textTheme.bodyMedium?.copyWith(color: muted ?? theme.hintColor),
          ),
          Slider(
            value: db.toDouble(),
            min: CenterMix.minDb.toDouble(),
            max: CenterMix.maxDb.toDouble(),
            divisions: CenterMix.maxDb - CenterMix.minDb,
            label: CenterMix.label(db),
            onChanged: enabled ? (v) => onChanged(v.round()) : null,
          ),
        ],
      ),
    );
  }
}
