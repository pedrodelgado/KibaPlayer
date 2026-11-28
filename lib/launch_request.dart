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

  /// Title to show: the one the calling app sent, otherwise the last part of the link.
  String get displayTitle {
    final t = title?.trim();
    if (t != null && t.isNotEmpty) return t;
    final parsed = Uri.tryParse(uri);
    final last = parsed?.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return last != null ? Uri.decodeComponent(last) : uri;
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
      if (call.method == 'newLaunchRequest') {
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

  Future<LaunchRequest?> initialRequest() async {
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>('getLaunchRequest');
      return LaunchRequest.fromMap(map);
    } on MissingPluginException {
      return null; // Not on Android.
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
