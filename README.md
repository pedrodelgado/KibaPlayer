# KibaPlayer

A video player for Android TV, Fire TV, phones and tablets, built to be the **external
player** for IPTV apps such as IPTV Smarters Pro and TiviMate, the way MX Player is. It
also plays local files and links on its own. Built with Flutter, with two playback
engines: [mpv](https://mpv.io) (through [media_kit](https://github.com/media-kit/media-kit))
and Google's [ExoPlayer / Media3](https://developer.android.com/media/media3).

## Editions

KibaPlayer is free to download. A one-time **Pro** upgrade on Google Play adds online
subtitles.

| | KibaPlayer (free / Lite) | KibaPlayer Pro |
|---|:---:|:---:|
| External player for IPTV apps (MX Player hand-off, resume reported back) | ✓ | ✓ |
| Local files and network links | ✓ | ✓ |
| Netflix-style TV controls, title bar, resume prompt | ✓ | ✓ |
| mpv and ExoPlayer engines, HW / HW+ / SW decoding | ✓ | ✓ |
| GPU scaling, sharpening and debanding (mpv) | ✓ | ✓ |
| Audio passthrough and downmix (stereo, 2.1, 5.1, 7.1), dialogue boost | ✓ | ✓ |
| Subtitles in the video, beside local files, or sent by the IPTV app | ✓ | ✓ |
| Subtitle language, size, colour, outline, box, position and timing | ✓ | ✓ |
| Stream info overlay and saved diagnostics log | ✓ | ✓ |
| **Online subtitle search and download (OpenSubtitles)** | | ✓ |
| **OpenSubtitles account sign-in (higher daily download limit)** | | ✓ |

Pro is a one-time purchase, restored automatically on any device signed in to the same
Google Play account.

## Features

### Playback
- **Two engines** (Settings > Playback engine): **mpv** plays almost any file or stream
  and supports GPU picture effects; **ExoPlayer** uses Android's own hardware decoders and
  is the most compatible with HDR, Dolby Vision and TV boxes. If ExoPlayer can't play a
  file, KibaPlayer reopens it in mpv at the same spot.
- **Decoders (mpv):** HW (the device's video chip draws directly; smoothest, 4K and HDR),
  HW+ (hardware with frames copied to the GPU so effects apply), SW (software). If one
  fails, KibaPlayer steps HW+ → HW → SW automatically. The badge in the top bar cycles
  HW → HW+ → SW → EXO.
- **Resume:** KibaPlayer remembers where you stopped in the last 10 videos and asks
  "Resume from mm:ss / Start over", even when the IPTV app sends no position. Links are
  stored only as one-way hashes.
- **Stream buffer:** Small, Normal or Large, sized to the device's memory.
- **Aspect ratio:** Parent (the video's own shape), Fill, Stretch, 16:9, 4:3. Your last
  choice is used for new videos.
- **Title:** from the IPTV app, else the file's own title tag, else the file name.

### TV controls (Netflix style)
| Key | Action |
|---|---|
| OK (playing) | Pause and show the controls on the timeline |
| Up / Down | Move between rows: top (start over, decoder, settings), timeline, bottom (aspect, speed, audio, subtitles, timing) |
| Left / Right on the timeline | Seek; hold to speed up (step, then 30 s, then 60 s) |
| OK on the timeline | Resume, from the new spot if you moved it |
| Play/Pause | Pause or resume without showing the controls |
| Menu | Settings |
| Back | Close a menu, then the controls; press twice to leave the player |

The controls hide after 3, 5, 8 or 10 seconds, or never (Settings).

### Picture (mpv with HW+ or SW)
- Scaling quality: Fast (bilinear), Balanced (spline36), High (EWA Lanczos Sharp).
- Adaptive sharpening (Off / Low / Medium / High) and debanding.
- With HW or ExoPlayer the TV draws the picture itself, so use the TV's own picture
  settings (for example Sony's Reality Creation) instead.

### Audio
- **Sound system presets:** TV speakers, soundbar via HDMI ARC, eARC, optical, AV
  receiver. The ARC preset passes Dolby Digital through and sends everything else as 5.1
  for the TV to mix down.
- **Passthrough** of AC3, E-AC3 (Atmos), DTS / DTS-HD and TrueHD, or decoding in
  KibaPlayer.
- **Speaker output:** Auto, Stereo, 2.1, 5.1, 7.1, with a Kodi-style **center (dialogue)
  mix level** from -10 to +30 dB, surround level, subwoofer handling and "maintain
  original volume".

### Subtitles
- Preferred language (system language, then English).
- Netflix-style default: white text with a black outline and no box. Adjustable size,
  text colour, outline colour and thickness, background box and position, plus a
  per-video timing offset (mpv).
- Subtitles from the video, from the IPTV app, or a matching `.srt` beside a local file.
- **Pro:** search OpenSubtitles by name (newest titles first) or by the video itself, then
  download and load in one step. Downloaded files are kept, so picking one again costs
  no download.

### Diagnostics
- Stream info overlay: resolution, frame rate, codecs, HDR, decoder, bitrate, audio
  output, buffer and dropped frames.
- Diagnostics log on screen, optionally saved to a file. Every line strips account details
  from links.

## Using it with IPTV Smarters Pro

1. Install KibaPlayer.
2. In IPTV Smarters: **Settings > External Players > Add**, pick **KibaPlayer**.
3. Under **Settings > Player selection**, choose KibaPlayer for Live TV, Movies, Series or Catch-up.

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

## Building

You need the Flutter SDK (3.50 or newer) and the Android SDK (via Android Studio).

```sh
flutter pub get
flutter run            # on a connected phone, Android TV or emulator
flutter build apk      # build/app/outputs/flutter-apk/app-release.apk
```

Every push builds a public APK without an OpenSubtitles API key. Download it
from the run's **Artifacts** section for playback testing.
For a private TV test build with online subtitle search, use
`flutter build apk --release --dart-define-from-file=.env` with a local, git-ignored
`.env` containing your OpenSubtitles API key. Keep that APK private.

### Google Play Pro upgrade

Keep the app listing free and create a one-time product named `kibaplayer_pro`
with a **Buy** option at your intended $5 price. The app shows the price Google Play
returns for the user's region.

Build the signed Play bundle on a trusted machine or in private CI. Set the
`KIBA_KEYSTORE`, `KIBA_KEYSTORE_PASSWORD`, `KIBA_KEY_ALIAS`, and `KIBA_KEY_PASSWORD`
environment variables for release signing, and set `KIBA_PLAY_BILLING_PUBLIC_KEY`
to the app's Play Console licensing public key. Build with:

```sh
flutter build appbundle --release --dart-define=KIBA_STORE=true --dart-define-from-file=.env
```

In the Play release, online subtitle searches and downloads require Pro and a
signed-in OpenSubtitles account. Existing subtitle tracks still play for free.

Use a Play testing track and license-test accounts to verify purchase, pending payment,
and automatic restoration on another installation with the same Google Play account.

## License

KibaPlayer is **source-available, not open source**. You may view, build and modify it
for your own personal, non-commercial use and for learning. You may not distribute it,
publish it to an app store, offer it as a service or use it commercially without written
permission. See [LICENSE](LICENSE) for the full terms.

Third-party components keep their own licenses: media_kit (MIT), ExoPlayer / Media3
(Apache 2.0), and libmpv / FFmpeg (LGPL, shipped as a separate shared library). See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the full list, or
**Settings > About > Open-source licenses** in the app.
