# Third-party notices

KibaPlayer includes software written by others. Each component below keeps its own
license, which applies to that component instead of KibaPlayer's own [LICENSE](LICENSE).
The same notices are shown in the app under **Settings > About > Open-source licenses**.

Full texts of the longer licenses are in [`assets/licenses/`](assets/licenses/):
[Apache-2.0](assets/licenses/Apache-2.0.txt),
[LGPL-2.1](assets/licenses/LGPL-2.1.txt),
[LGPL-3.0](assets/licenses/LGPL-3.0.txt) and the
[GPL-3.0](assets/licenses/GPL-3.0.txt) it builds on.

## Video engine: libmpv and FFmpeg (LGPL)

The mpv engine uses `libmpv.so` from
[media-kit/libmpv-android-video-build](https://github.com/media-kit/libmpv-android-video-build)
(the "default" flavour, through the `media_kit_libs_android_video` package). It is a
separate shared library inside the app. You can replace it with your own build of the
same libraries, as the LGPL allows.

That build is configured LGPL-only:
mpv is built with `-Dgpl=false`, and FFmpeg with `--disable-gpl --disable-nonfree --enable-version3`.

| Component | License | Copyright | Source |
|---|---|---|---|
| mpv (libmpv) | LGPL-2.1-or-later | the mpv developers | https://github.com/mpv-player/mpv |
| FFmpeg (libavcodec, libavformat, libavutil, libavfilter, libswscale, libswresample) | LGPL-3.0-or-later (as configured) | the FFmpeg developers | https://ffmpeg.org/download.html |
| libass | ISC | libass contributors | https://github.com/libass/libass |
| FriBidi | LGPL-2.1-or-later | FriBidi contributors | https://github.com/fribidi/fribidi |
| HarfBuzz | MIT ("Old MIT") | HarfBuzz contributors | https://github.com/harfbuzz/harfbuzz |
| FreeType | FreeType License (FTL) | The FreeType Project | https://freetype.org |
| dav1d | BSD-2-Clause | VideoLAN and dav1d authors | https://code.videolan.org/videolan/dav1d |
| Mbed TLS | Apache-2.0 | The Mbed TLS Contributors | https://github.com/Mbed-TLS/mbedtls |
| libxml2 | MIT | Daniel Veillard and contributors | https://gitlab.gnome.org/GNOME/libxml2 |

The exact source code for this build is published with the build scripts at
https://github.com/media-kit/libmpv-android-video-build (release v1.1.7). If that
source ever becomes unavailable, ask the KibaPlayer author for a copy; it will be provided
for at least three years after the version of KibaPlayer you received.

Portions of this software are copyright © The FreeType Project (https://freetype.org).
All rights reserved.

## Android libraries

| Component | License | Copyright | Source |
|---|---|---|---|
| AndroidX Media3 / ExoPlayer (exoplayer, hls, dash, datasource) | Apache-2.0 | The Android Open Source Project | https://github.com/androidx/media |
| AndroidX libraries | Apache-2.0 | The Android Open Source Project | https://developer.android.com/jetpack/androidx |
| Kotlin standard library, kotlinx.coroutines | Apache-2.0 | JetBrains s.r.o. and Kotlin contributors | https://github.com/Kotlin/kotlinx.coroutines |
| Google Play Billing Library | Android Software Development Kit License (not open source) | Google LLC | https://developer.android.com/google/play/billing |

## Flutter and Dart packages

| Component | License | Copyright |
|---|---|---|
| Flutter engine and framework | BSD-3-Clause | The Flutter Authors |
| media_kit, media_kit_video, media_kit_libs_video, media_kit_libs_android_video | MIT | Hitesh Kumar Saini |
| material_ui, shared_preferences, path_provider | BSD-3-Clause | The Flutter Authors |
| flutter_secure_storage | BSD-3-Clause | German Saprykin |
| crypto | BSD-3-Clause | the Dart project authors |

The app's license screen lists every Dart package it includes, with each license text,
generated from the packages themselves. Run `flutter pub deps` for the full list.

## Services

Online subtitles come from the [OpenSubtitles.com](https://www.opensubtitles.com) API and
are subject to OpenSubtitles' own terms. KibaPlayer is not affiliated with OpenSubtitles.

---

## Short license texts

### MIT (media_kit, HarfBuzz, libxml2)

Permission is hereby granted, free of charge, to any person obtaining a copy of this
software and associated documentation files (the "Software"), to deal in the Software
without restriction, including without limitation the rights to use, copy, modify, merge,
publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons
to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or
substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.

### ISC (libass)

Permission to use, copy, modify, and/or distribute this software for any purpose with or
without fee is hereby granted, provided that the above copyright notice and this
permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO
THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS. IN NO EVENT
SHALL THE AUTHOR BE LIABLE FOR ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR
ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF
CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE
OR PERFORMANCE OF THIS SOFTWARE.

### BSD-2-Clause (dav1d)

Redistribution and use in source and binary forms, with or without modification, are
permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this list of
   conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright notice, this list of
   conditions and the following disclaimer in the documentation and/or other materials
   provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS
OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR
TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

### BSD-3-Clause (Flutter, Dart packages)

Redistribution and use in source and binary forms, with or without modification, are
permitted provided that the following conditions are met: (1) redistributions of source
code must retain the copyright notice, this list of conditions and the following
disclaimer; (2) redistributions in binary form must reproduce the copyright notice, this
list of conditions and the following disclaimer in the documentation and/or other
materials provided with the distribution; (3) neither the name of the copyright holder nor
the names of its contributors may be used to endorse or promote products derived from this
software without specific prior written permission. The software is provided "as is",
without warranty of any kind; see each package's LICENSE file (shown in the app) for the
full text.

### FreeType License (FTL)

FreeType is used under the FreeType License (https://freetype.org/license.html), which
requires the credit line given above.
