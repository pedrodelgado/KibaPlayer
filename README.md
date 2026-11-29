# KibaPlayer

An Android video player (phones, tablets and Android TV) built to be used as an
**external player** by IPTV apps such as IPTV Smarters Pro and TiviMate, the same way
MX Player is. Built with Flutter and [media_kit](https://github.com/media-kit/media-kit)
(libmpv underneath).

## Using it with IPTV Smarters Pro

1. Install KibaPlayer.
2. In IPTV Smarters: **Settings > External Players > Add**, pick **KibaPlayer**.
3. Under **Settings > Player selection**, choose KibaPlayer for Live TV, Movies, Series or Catch-up.

When you press Back, KibaPlayer tells the IPTV app where you stopped so it can resume.

## What it accepts from other apps

KibaPlayer understands the MX Player intent extras, so any app that supports MX Player
works without changes:

| Extra | Type | Meaning |
|---|---|---|
| `title` | String | Title shown in the player |
| `position` | int (ms) | Where to start playback |
| `headers` | String[] | Alternating HTTP header names and values |
| `subs` | Uri[] | External subtitle files |
| `subs.name` | String[] | Names for those subtitles |
| `subs.enable` | Uri[] | Which subtitle to turn on |

It answers with `com.mxtech.intent.result.VIEW` holding `position`, `duration` and `end_by`.

## Seeking

MX Player style seeking with a thumbnail preview of where you will land (movies and series):
- **Remote:** Left / Right (or Rewind / Fast-forward) move the target by the seek step; hold to speed up. Playback jumps 0.8 s after the last press, or press OK to jump now.
- **Touch:** swipe left / right anywhere (a full-width swipe is 2 minutes), drag the seek bar, or double-tap the left / right half to jump.
- Previews come from a second, silent connection to the stream that closes after a few idle seconds. Turn them off in Settings > Playback if your provider allows only one connection.

## Audio and video settings

Open them from the home screen, or the gear icon / Menu button while playing.

**Video**
- **Decoder:** HW (hardware, MediaCodec), HW+ (hardware with frames copied back so GPU effects always apply), SW (software). The badge in the player's top bar cycles through them.
- **Scaling quality (GPU):** Fast (bilinear), Balanced (spline36), High (EWA Lanczos Sharp + sigmoid upscaling).
- **Sharpening (GPU):** adaptive sharpening shader, Off / Low / Medium / High.
- **Debanding (GPU).**

**Audio**
- **Sound system connection:** TV speakers, soundbar via HDMI ARC, soundbar via eARC, optical, AV receiver. Picking one applies recommended settings (ARC/optical: decode to stereo; eARC: decode to 5.1).
- **Audio decoding:** decode in KibaPlayer, or pass Dolby / DTS through to the receiver (choose AC3, E-AC3, DTS, TrueHD).
- **Speaker output:** Auto, Stereo, 2.1, 5.1, 7.1.
- **Downmix: center mix level:** -10 to +30 dB relative to the standard -3 dB, the same model as Kodi's setting. Center gain = 10^((-3 dB + boost) / 20), passed to libswresample. With 5.1 / 7.1 output the same boost is applied to the center channel itself.
- **Surround channels** level, **Subwoofer in stereo** (mix in or drop), **Maintain original volume on downmix** (as in Kodi).

The settings panel also shows live playback info: the decoder in use and the real
output layout (for example `5.1 in, 2.1 out`), so you can confirm the downmix.

## Remote / keyboard controls

| Key | Action |
|---|---|
| OK / Up / Down (controls hidden) | Show controls |
| Left / Right (controls hidden) | Seek 10 seconds |
| D-pad (controls shown) | Move between buttons |
| Menu / Info | Settings panel |
| Play/Pause, Rewind, Fast-forward, Stop | Work any time |
| Back | Hide controls, then close and return to the IPTV app |

On touch screens: tap to show controls, double-tap left or right to seek.

## License

KibaPlayer is source-available, not open source. You may view, build and modify it for
your own personal, non-commercial use and for learning. You may not distribute it, publish
it or any app built from it to an app store, or offer it as a service without written
permission. See [LICENSE](LICENSE). Third-party components keep their own licenses, listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Editions

<!-- TODO(Pedro): confirm the feature split before merging. The lists below are a draft. -->

- **KibaPlayer Lite:** the player, external-player intents, resume, subtitles from files, and the audio and video settings. No OpenSubtitles search.
- **KibaPlayer (paid):** everything in Lite, plus OpenSubtitles subtitle search and the optional OpenSubtitles account.

## Building

You need the Flutter SDK (3.50 or newer) and the Android SDK (via Android Studio).

```sh
flutter pub get
flutter run            # on a connected phone, Android TV or emulator
flutter build apk      # build/app/outputs/flutter-apk/app-release.apk
```

Every push also builds an APK on GitHub Actions. Download it from the run's
**Artifacts** section.

## Roadmap

1. External player hand-off
2. Playback: hardware/software decoding switch, audio and subtitle track pickers
3. Audio: 5.1 passthrough or downmix to 2.1 / stereo, center mix level
4. OpenSubtitles search when a stream has no subtitles, then Play Store release
