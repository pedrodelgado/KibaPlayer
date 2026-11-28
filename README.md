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

## Remote / keyboard controls

| Key | Action |
|---|---|
| OK, Enter, Play/Pause | Play or pause |
| Left / Right, Rewind / Fast-forward | Seek 10 seconds |
| Up / Down / Menu | Show controls |
| Back | Close and return to the IPTV app |

On touch screens: tap to show controls, double-tap left or right to seek.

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

1. **External player hand-off** (this version)
2. Playback: hardware/software decoding switch, audio and subtitle track pickers
3. Audio: 5.1 passthrough or downmix to 2.1 / stereo, dialogue boost
4. OpenSubtitles search when a stream has no subtitles, then Play Store release
