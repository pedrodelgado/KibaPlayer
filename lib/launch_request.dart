import 'dart:async';

import 'package:flutter/services.dart';

/// A stream handed to KibaPlayer by another app (IPTV Smarters, TiviMate, a file manager...).
class LaunchRequest {
  const LaunchRequest({
    required this.uri,
    this.title,
    this.mimeType,
    this.startPosition = Duration.zero,
    this.headers = const {},
    this.subtitles = const [],
    this.enabledSubtitle,
    this.returnResult = true,
    this.caller,
    this.extras = const {},
  });

  final String uri;
  final String? title;
  final String? mimeType;
  final Duration startPosition;
  final Map<String, String> headers;
  final List<ExternalSubtitle> subtitles;
  final String? enabledSubtitle;
  final bool returnResult;
  final String? caller;

  /// Every simple extra the calling app sent (series, season, episode, year, ids...).
  final Map<String, String> extras;

  /// Title to show: the one the calling app sent, otherwise a cleaned-up file name.
  /// Never the link itself, which can contain the account username and password.
  String get displayTitle {
    final t = title?.trim();
    if (t != null && t.isNotEmpty) return t;
    final named = _firstExtra(const ['name', 'show', 'series', 'seriesName', 'programTitle']);
    if (named != null) return named;
    return cleanFileTitle(uri);
  }

  /// "The.Movie.2019.1080p.mkv" -> "The Movie 2019 1080p". A name that is only an id
  /// (Xtream links such as `/series/user/pass/12345.mkv`) is shown as it is, "12345.mkv",
  /// so there is always something at the top. Only the last part of the link is used.
  static String cleanFileTitle(String link) {
    final parsed = Uri.tryParse(link);
    var file = parsed?.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
    try {
      file = Uri.decodeComponent(file);
    } catch (_) {}
    var name = file;
    final dot = name.lastIndexOf('.');
    if (dot > 0 && name.length - dot <= 6) name = name.substring(0, dot);
    name = name.replaceAll(RegExp(r'[._]+'), ' ').trim();
    if (name.isEmpty || RegExp(r'^[0-9 -]+$').hasMatch(name)) return file;
    return name;
  }

  /// Metadata to show under the title, such as series, season, episode and year.
  String get detailLine {
    final parts = <String>[];
    final series = _firstExtra(const ['series', 'seriesName', 'show']);
    final season = _firstExtra(const ['season', 'seasonNumber', 'season_num']);
    final episode = _firstExtra(const ['episode', 'episodeNumber', 'episode_num']);
    final year = _firstExtra(const ['year', 'releaseYear']);
    if (series != null) parts.add(series);
    if (season != null && episode != null) {
      parts.add('S${season.padLeft(2, '0')}E${episode.padLeft(2, '0')}');
    } else if (episode != null) {
      parts.add('Episode $episode');
    }
    if (year != null) parts.add(year);
    return parts.join('  ·  ');
  }

  String? _firstExtra(List<String> keys) {
    for (final k in keys) {
      final v = extras[k]?.trim();
      if (v != null && v.isNotEmpty) return v;
      for (final e in extras.entries) {
        if (e.key.toLowerCase() == k.toLowerCase() && e.value.trim().isNotEmpty) return e.value.trim();
      }
    }
    return null;
  }

  static LaunchRequest? fromMap(Map<Object?, Object?>? map) {
    if (map == null) return null;
    final uri = map['uri'] as String?;
    if (uri == null || uri.isEmpty) return null;

    final rawHeaders = (map['headers'] as Map?) ?? const {};
    final subUris = ((map['subtitles'] as List?) ?? const []).cast<String>();
    final subNames = ((map['subtitleNames'] as List?) ?? const []).cast<String>();

    return LaunchRequest(
      uri: uri,
      title: map['title'] as String?,
      mimeType: map['mimeType'] as String?,
      startPosition: Duration(milliseconds: (map['positionMs'] as num?)?.toInt() ?? 0),
      headers: {
        for (final e in rawHeaders.entries) '${e.key}': '${e.value}',
      },
      subtitles: [
        for (var i = 0; i < subUris.length; i++)
          ExternalSubtitle(subUris[i], i < subNames.length ? subNames[i] : null),
      ],
      enabledSubtitle: map['enabledSubtitle'] as String?,
      returnResult: map['returnResult'] as bool? ?? true,
      caller: map['caller'] as String?,
      extras: {
        for (final e in ((map['extras'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}',
      },
    );
  }
}

class ExternalSubtitle {
  const ExternalSubtitle(this.uri, this.name);
  final String uri;
  final String? name;
}

/// Talks to the Android side (MainActivity.kt).
class LaunchChannel {
  LaunchChannel._() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'newLaunchRequest':
          final req = LaunchRequest.fromMap(call.arguments as Map<Object?, Object?>?);
          if (req != null) _incoming.add(req);
      }
    });
  }

  static final LaunchChannel instance = LaunchChannel._();

  static const _channel = MethodChannel('kibaplayer/launch');
  final _incoming = StreamController<LaunchRequest>.broadcast();

  /// Streams sent while KibaPlayer is already open.
  Stream<LaunchRequest> get incoming => _incoming.stream;

  Future<LaunchRequest?> pickMedia() async {
    final file = await _channel.invokeMapMethod<String, String?>('pickMedia');
    final uri = file?['uri'];
    if (uri == null) return null;
    final name = file?['fileName'];
    final subtitle = file?['subtitleUri'];
    return LaunchRequest(
      uri: uri,
      title: name == null ? 'Local media' : LaunchRequest.cleanFileTitle(Uri(path: name).toString()),
      subtitles: [
        if (subtitle != null) ExternalSubtitle(subtitle, file?['subtitleName']),
      ],
      returnResult: false,
    );
  }

  Future<LaunchRequest?> initialRequest() async {
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>('getLaunchRequest');
      return LaunchRequest.fromMap(map);
    } on MissingPluginException {
      return null; // Not on Android.
    }
  }

  /// Device model, Android version and the video decoders it lists.
  Future<Map<String, Object?>?> deviceInfo() async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('deviceInfo');
      return map;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Closes the player and tells the calling app where playback stopped.
  Future<void> finish({
    required Duration position,
    required Duration duration,
    required bool completed,
  }) async {
    try {
      await _channel.invokeMethod('finish', {
        'position': position.inMilliseconds,
        'duration': duration.inMilliseconds,
        'completed': completed,
      });
    } on MissingPluginException {
      await SystemNavigator.pop();
    }
  }
}
