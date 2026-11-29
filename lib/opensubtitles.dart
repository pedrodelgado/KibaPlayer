import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Subtitle search on opensubtitles.com (REST API v1).
///
/// The API key is passed at build time and never lives in the repository:
///   flutter build apk --dart-define-from-file=.env      (local, .env is git-ignored)
///   --dart-define=OPENSUBTITLES_API_KEY=${{ secrets.OPENSUBTITLES_API_KEY }}   (CI)
class OpenSubtitles {
  OpenSubtitles({String? apiKey}) : _apiKey = apiKey ?? _buildKey;

  static const _buildKey = String.fromEnvironment('OPENSUBTITLES_API_KEY');
  static const _base = 'https://api.opensubtitles.com/api/v1';
  static const _userAgent = 'KibaPlayer v1.0.0';
  static const _timeout = Duration(seconds: 20);

  final String _apiKey;

  /// False when the build has no API key, so the search can explain itself instead of failing.
  bool get configured => _apiKey.isNotEmpty;

  Future<HttpClientResponse> _send(String method, Uri uri, {Object? body}) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final req = await client.openUrl(method, uri).timeout(_timeout);
      req.headers
        ..set('Api-Key', _apiKey)
        ..set(HttpHeaders.userAgentHeader, _userAgent)
        ..set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      return await req.close().timeout(_timeout);
    } finally {
      client.close();
    }
  }

  Future<Map<String, Object?>> _json(HttpClientResponse res) async {
    final text = await res.transform(utf8.decoder).join().timeout(_timeout);
    final decoded = text.isEmpty ? <String, Object?>{} : jsonDecode(text);
    final map = decoded is Map<String, Object?> ? decoded : <String, Object?>{};
    if (res.statusCode >= 400) {
      final msg = map['message'] ?? map['errors'] ?? 'HTTP ${res.statusCode}';
      throw OpenSubtitlesException(res.statusCode, '$msg');
    }
    return map;
  }

  /// Searches by title. [languages] are 2-letter codes, e.g. ['en'] or ['fr', 'en'].
  Future<List<SubtitleResult>> search(String query, {List<String> languages = const ['en']}) async {
    if (!configured) throw const OpenSubtitlesException(0, 'This build has no OpenSubtitles API key.');
    // The API wants parameters sorted and lower case, or it redirects.
    final params = <String, String>{
      'languages': (languages.map((l) => l.toLowerCase()).toSet().toList()..sort()).join(','),
      'order_by': 'download_count',
      'query': query.trim().toLowerCase(),
    };
    final uri = Uri.parse('$_base/subtitles').replace(queryParameters: params);
    final map = await _json(await _send('GET', uri));
    final data = (map['data'] as List?) ?? const [];
    final results = <SubtitleResult>[];
    for (final item in data.whereType<Map<String, Object?>>()) {
      final r = SubtitleResult.fromApi(item);
      if (r != null) results.add(r);
    }
    return results;
  }

  /// Downloads one result and returns the local file path, ready for the player.
  Future<String> download(SubtitleResult r) async {
    final map = await _json(await _send('POST', Uri.parse('$_base/download'), body: {'file_id': r.fileId}));
    final link = map['link'] as String?;
    if (link == null || link.isEmpty) {
      throw OpenSubtitlesException(0, '${map['message'] ?? 'No download link returned.'}');
    }
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final req = await client.getUrl(Uri.parse(link)).timeout(_timeout);
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final res = await req.close().timeout(_timeout);
      if (res.statusCode >= 400) throw OpenSubtitlesException(res.statusCode, 'Download failed.');
      final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(_timeout);
      final dir = Directory('${(await getTemporaryDirectory()).path}/subtitles');
      await dir.create(recursive: true);
      final name = (map['file_name'] as String? ?? r.fileName).replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
      final file = File('${dir.path}/${r.fileId}_${name.isEmpty ? 'subtitle.srt' : name}');
      await file.writeAsBytes(bytes);
      return file.path;
    } finally {
      client.close();
    }
  }
}

class OpenSubtitlesException implements Exception {
  const OpenSubtitlesException(this.status, this.message);
  final int status;
  final String message;

  /// Plain words for the TV screen.
  String get friendly => switch (status) {
        401 || 403 => 'OpenSubtitles refused the API key.',
        406 || 429 => 'Download limit reached for today. Try again later.',
        _ => message,
      };

  @override
  String toString() => 'OpenSubtitlesException($status, $message)';
}

class SubtitleResult {
  const SubtitleResult({
    required this.fileId,
    required this.fileName,
    required this.language,
    required this.release,
    required this.title,
    required this.downloads,
    required this.hearingImpaired,
    required this.machineTranslated,
  });

  final int fileId;
  final String fileName;
  final String language;
  final String release;
  final String title;
  final int downloads;
  final bool hearingImpaired;
  final bool machineTranslated;

  static SubtitleResult? fromApi(Map<String, Object?> item) {
    final a = item['attributes'];
    if (a is! Map<String, Object?>) return null;
    final files = (a['files'] as List?)?.whereType<Map<String, Object?>>().toList() ?? const [];
    if (files.isEmpty) return null;
    final id = files.first['file_id'];
    if (id is! num) return null;
    final f = a['feature_details'];
    final details = f is Map<String, Object?> ? f : const <String, Object?>{};
    final season = details['season_number'];
    final episode = details['episode_number'];
    final name = '${details['title'] ?? details['movie_name'] ?? ''}'.trim();
    final year = details['year'];
    final ep = season is num && episode is num && season > 0
        ? ' S${season.toInt().toString().padLeft(2, '0')}E${episode.toInt().toString().padLeft(2, '0')}'
        : '';
    return SubtitleResult(
      fileId: id.toInt(),
      fileName: '${files.first['file_name'] ?? ''}',
      language: '${a['language'] ?? ''}',
      release: '${a['release'] ?? ''}'.trim(),
      title: '$name${year is num && year > 0 ? ' (${year.toInt()})' : ''}$ep',
      downloads: (a['download_count'] as num?)?.toInt() ?? 0,
      hearingImpaired: a['hearing_impaired'] == true,
      machineTranslated: a['machine_translated'] == true || a['ai_translated'] == true,
    );
  }
}
