import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds the native libraries to Flutter's license screen (Settings > About >
/// Open-source licenses). Dart packages are listed there automatically; libmpv, FFmpeg,
/// their helpers and the Android libraries are not, so they are registered here.
/// THIRD_PARTY_NOTICES.md in the repository holds the same information.
void registerThirdPartyLicenses() {
  LicenseRegistry.addLicense(() async* {
    Future<String> text(String name) => rootBundle.loadString('assets/licenses/$name');

    yield const LicenseEntryWithLineBreaks(['libmpv (mpv)'], '''
mpv, built as libmpv with -Dgpl=false, is licensed under the GNU Lesser General Public
License, version 2.1 or later. Copyright (C) the mpv developers.
Source: https://github.com/mpv-player/mpv
Build used by KibaPlayer: https://github.com/media-kit/libmpv-android-video-build (v1.1.7).
libmpv.so is a separate shared library in this app and may be replaced with your own build.''');

    yield const LicenseEntryWithLineBreaks(['FFmpeg'], '''
FFmpeg (libavcodec, libavformat, libavutil, libavfilter, libswscale, libswresample),
configured with --disable-gpl --disable-nonfree --enable-version3, is licensed under the
GNU Lesser General Public License, version 3 or later. Copyright (c) the FFmpeg developers.
Source: https://ffmpeg.org/download.html''');

    yield const LicenseEntryWithLineBreaks(['libass'], '''
Copyright (C) libass contributors. ISC License.
Permission to use, copy, modify, and/or distribute this software for any purpose with or
without fee is hereby granted, provided that the above copyright notice and this permission
notice appear in all copies. THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL
WARRANTIES WITH REGARD TO THIS SOFTWARE.''');

    yield const LicenseEntryWithLineBreaks(['FriBidi'], '''
Copyright (C) FriBidi contributors. GNU Lesser General Public License, version 2.1 or later.
Source: https://github.com/fribidi/fribidi''');

    yield const LicenseEntryWithLineBreaks(['HarfBuzz'], '''
Copyright (C) HarfBuzz contributors. HarfBuzz is licensed under the so-called "Old MIT"
license: permission is hereby granted, without written agreement and without license or
royalty fees, to use, copy, modify, and distribute this software and its documentation for
any purpose, provided that the above copyright notice and the following two paragraphs appear
in all copies of this software. The software is provided "as is", without warranty.''');

    yield const LicenseEntryWithLineBreaks(['FreeType'], '''
Portions of this software are copyright (C) The FreeType Project (https://freetype.org).
All rights reserved. Used under the FreeType License (FTL).''');

    yield const LicenseEntryWithLineBreaks(['dav1d'], '''
Copyright (C) VideoLAN and dav1d authors. BSD 2-Clause License.
Redistribution and use in source and binary forms, with or without modification, are
permitted provided that the copyright notice, this list of conditions and the disclaimer
are retained. THIS SOFTWARE IS PROVIDED "AS IS", WITHOUT ANY WARRANTY.''');

    yield const LicenseEntryWithLineBreaks(['libxml2'], '''
Copyright (C) Daniel Veillard and contributors. MIT License.
Permission is hereby granted, free of charge, to any person obtaining a copy of this
software, to deal in the Software without restriction, subject to including the copyright
notice and this permission notice. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY.''');

    yield LicenseEntryWithLineBreaks(
      ['Mbed TLS', 'AndroidX Media3 / ExoPlayer', 'AndroidX', 'Kotlin, kotlinx.coroutines'],
      'Copyright (C) The Mbed TLS Contributors; The Android Open Source Project; '
      'JetBrains s.r.o. and Kotlin contributors.\n\n${await text('Apache-2.0.txt')}',
    );

    yield LicenseEntryWithLineBreaks(['libmpv (mpv)', 'FriBidi'], await text('LGPL-2.1.txt'));
    yield LicenseEntryWithLineBreaks(['FFmpeg'], await text('LGPL-3.0.txt'));
    yield LicenseEntryWithLineBreaks(['FFmpeg'], await text('GPL-3.0.txt'));

    yield const LicenseEntryWithLineBreaks(['Google Play Billing Library'], '''
Copyright (C) Google LLC. Used under the Android Software Development Kit License
Agreement. Not open source.''');

    yield const LicenseEntryWithLineBreaks(['OpenSubtitles'], '''
Online subtitles are provided by the OpenSubtitles.com API and are subject to OpenSubtitles'
own terms. KibaPlayer is not affiliated with OpenSubtitles.''');
  });
}
