import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pro_billing.dart';
import 'settings.dart';

enum SubtitleTitleType { all, movie, tvshow }

/// Subtitle search on opensubtitles.com (REST API v1).
///
/// The API key is passed at build time and never lives in the repository:
///   flutter build apk --dart-define-from-file=.env      (local, .env is git-ignored)
class OpenSubtitles {
  OpenSubtitles({String? apiKey}) : _apiKey = apiKey ?? _buildKey;

  static const _buildKey = String.fromEnvironment('OPENSUBTITLES_API_KEY');
  static const _defaultHost = 'api.opensubtitles.com';
  static const _userAgent = 'KibaPlayer v1.0.0';
  static const _timeout = Duration(seconds: 20);

  final String _apiKey;

  /// Session for a signed-in account (higher download limit). Shared for the app's lifetime.
  static String? _token;
  static String _host = _defaultHost;
  static int _sessionRevision = 0;

  String get _base => 'https://$_host/api/v1';

  /// False when the build has no API key, so the search can explain itself instead of failing.
  bool get configured => _apiKey.isNotEmpty;

  void _checkPro() {
    if (!ProBilling.hasPro) {
      throw const OpenSubtitlesException(0, 'Online subtitles require KibaPlayer Pro.');
    }
  }

  Future<void> _authorizeLookup() async {
    _checkPro();
    if (!configured) throw const OpenSubtitlesException(0, 'This build has no OpenSubtitles API key.');
    await OpenSubtitlesAccount.ensureSignedIn(this);
    _checkPro();
    if (kStoreBuild && !signedIn) {
      throw const OpenSubtitlesException(0, 'Sign in to OpenSubtitles to search or download subtitles.');
    }
  }

  /// Sends one request and returns the JSON answer. Reads the whole body before the
  /// connection closes. Never logs headers (they hold the key and the session token).
  Future<Map<String, Object?>> _request(String method, Uri uri, {Object? body, bool auth = false}) async {
    _checkPro();
    final token = _token;
    if (kStoreBuild && auth && token == null) {
      throw const OpenSubtitlesException(0, 'Sign in to OpenSubtitles to search or download subtitles.');
    }
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final req = await client.openUrl(method, uri).timeout(_timeout);
      _checkPro();
      if (kStoreBuild && auth && _token != token) {
        throw const OpenSubtitlesException(0, 'The OpenSubtitles session changed. Try again.');
      }
      req.headers
        ..set('Api-Key', _apiKey)
        ..set(HttpHeaders.userAgentHeader, _userAgent)
        ..set(HttpHeaders.acceptHeader, 'application/json');
      if (auth && token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(_timeout);
      final text = await res.transform(utf8.decoder).join().timeout(_timeout);
      if (res.statusCode == 401 && auth && token != null) {
        if (_token == token) signOut();
        throw const OpenSubtitlesException(0, 'OpenSubtitles sign-in expired. Try again to reconnect.');
      }
      final decoded = text.isEmpty ? <String, Object?>{} : jsonDecode(text);
      final map = decoded is Map<String, Object?> ? decoded : <String, Object?>{};
      if (res.statusCode >= 400) {
        final msg = map['message'] ?? map['errors'] ?? 'HTTP ${res.statusCode}';
        throw OpenSubtitlesException(res.statusCode, '$msg');
      }
      return map;
    } finally {
      client.close();
    }
  }

  /// Signs in with an opensubtitles.com account. Returns the downloads allowed per day.
  Future<int?> signIn(String username, String password) async {
    if (!configured) throw const OpenSubtitlesException(0, 'This build has no OpenSubtitles API key.');
    final revision = ++_sessionRevision;
    final map = await _request('POST', Uri.https(_defaultHost, '/api/v1/login'),
        body: {'username': username, 'password': password});
    final token = map['token'] as String?;
    if (token == null || token.isEmpty) throw const OpenSubtitlesException(401, 'Sign-in failed.');
    if (revision != _sessionRevision) return null;
    final base = (map['base_url'] as String?)?.trim() ?? '';
    final uri = Uri.tryParse(base.contains('://') ? base : 'https://$base');
    final host = uri?.host ?? '';
    _host = uri?.scheme == 'https' &&
            (host == 'opensubtitles.com' || host.endsWith('.opensubtitles.com'))
        ? host
        : _defaultHost;
    _token = token;
    remainingToday = null;
    final user = map['user'];
    if (user is Map<String, Object?>) {
      final left = user['remaining_downloads'];
      if (left is num) remainingToday = left.toInt();
      final allowed = user['allowed_downloads'];
      if (allowed is num) return allowed.toInt();
    }
    return null;
  }

  static void signOut() {
    _sessionRevision++;
    _token = null;
    _host = _defaultHost;
    remainingToday = null;
  }

  static bool get signedIn => _token != null;

  /// Titles matching [query], with exact matches first, then newest first.
  Future<List<Feature>> searchTitles(String query, {SubtitleTitleType type = SubtitleTitleType.all}) async {
    await _authorizeLookup();
    final q = query.trim().toLowerCase();
    final found = <int, Feature>{};
    final types = type == SubtitleTitleType.all ? const [SubtitleTitleType.movie, SubtitleTitleType.tvshow] : [type];
    for (final requestedType in types) {
      // The API wants parameters sorted and lower case, or it redirects.
      final uri = Uri.parse('$_base/features').replace(queryParameters: {'query': q, 'type': requestedType.name});
      final map = await _request('GET', uri, auth: true);
      for (final item in ((map['data'] as List?) ?? const []).whereType<Map<String, Object?>>()) {
        final f = Feature.fromApi(item, requestedType: requestedType);
        if (f != null && f.subtitlesCount != 0) found[f.id] = f;
      }
    }
    return found.values.toList()
      ..sort((a, b) {
        final aExact = a.title.toLowerCase() == q;
        final bExact = b.title.toLowerCase() == q;
        if (aExact != bExact) return aExact ? -1 : 1;
        final byYear = b.year.compareTo(a.year);
        return byYear != 0 ? byYear : (b.subtitlesCount ?? 0).compareTo(a.subtitlesCount ?? 0);
      });
  }

  /// Subtitle files for one movie or show, most downloaded first.
  Future<List<SubtitleResult>> subtitlesFor(Feature f, {List<String> languages = const ['en']}) =>
      _subtitles({f.isShow ? 'parent_feature_id' : 'id': '${f.id}'}, languages);

  /// Searches subtitle files by text. [languages] are 2-letter codes, e.g. ['en'] or ['fr', 'en'].
  Future<List<SubtitleResult>> search(String query, {List<String> languages = const ['en']}) =>
      _subtitles({'query': query.trim().toLowerCase()}, languages);

  /// Subtitle files that OpenSubtitles associated with this exact video hash.
  Future<List<SubtitleResult>> subtitlesForHash(String hash, {List<String> languages = const ['en']}) =>
      _subtitles({'moviehash': hash}, languages, exactHashOnly: true);

  Future<List<SubtitleResult>> _subtitles(
      Map<String, String> filter, List<String> languages, {bool exactHashOnly = false}) async {
    await _authorizeLookup();
    final params = <String, String>{
      ...filter,
      'languages': (languages.map((l) => l.toLowerCase()).toSet().toList()..sort()).join(','),
      'order_by': 'download_count',
    };
    final sorted = Map.fromEntries(params.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
    final uri = Uri.parse('$_base/subtitles').replace(queryParameters: sorted);
    final map = await _request('GET', uri, auth: true);
    final data = (map['data'] as List?) ?? const [];
    final results = <SubtitleResult>[];
    for (final item in data.whereType<Map<String, Object?>>()) {
      final attributes = item['attributes'];
      if (exactHashOnly && (attributes is! Map || attributes['moviehash_match'] != true)) continue;
      final r = SubtitleResult.fromApi(item);
      if (r != null) results.add(r);
    }
    return results;
  }

  /// Downloads left today, from the last download answer (null until one is made).
  static int? remainingToday;

  /// Kept between launches so a subtitle already fetched never uses up another download
  /// (the free API allows only a few per day).
  static Future<Directory> _cacheDir() async {
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/subtitles');
    await dir.create(recursive: true);
    return dir;
  }

  /// The local copy of [r] if it was downloaded before.
  static Future<String?> cached(SubtitleResult r) async {
    final dir = await _cacheDir();
    await for (final e in dir.list()) {
      if (e is File && e.uri.pathSegments.last.startsWith('${r.fileId}_')) return e.path;
    }
    return null;
  }

  static Future<void> clearCache() async {
    final dir = await _cacheDir();
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is File) await entry.delete();
    }
  }

  /// Downloads one result (or reuses the saved copy) and returns the local file path.
  Future<String> download(SubtitleResult r) async {
    final saved = await cached(r);
    if (saved != null) return saved;
    await _authorizeLookup();
    final map = await _request('POST', Uri.parse('$_base/download'), body: {'file_id': r.fileId}, auth: true);
    final left = map['remaining'];
    if (left is num) remainingToday = left.toInt();
    final link = map['link'] as String?;
    if (link == null || link.isEmpty) {
      throw OpenSubtitlesException(0, '${map['message'] ?? 'No download link returned.'}');
    }
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      _checkPro();
      final req = await client.getUrl(Uri.parse(link)).timeout(_timeout);
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final res = await req.close().timeout(_timeout);
      if (res.statusCode >= 400) throw OpenSubtitlesException(res.statusCode, 'Download failed.');
      final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(_timeout);
      final dir = await _cacheDir();
      final name = (map['file_name'] as String? ?? r.fileName).replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
      final file = File('${dir.path}/${r.fileId}_${name.isEmpty ? 'subtitle.srt' : name}');
      await file.writeAsBytes(bytes);
      await _trimCache(dir);
      return file.path;
    } finally {
      client.close();
    }
  }

  /// Keeps the 50 newest subtitle files.
  static Future<void> _trimCache(Directory dir) async {
    final files = await dir.list().where((e) => e is File).cast<File>().toList();
    if (files.length <= 50) return;
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    for (final f in files.skip(50)) {
      await f.delete();
    }
  }
}

class OpenSubtitlesException implements Exception {
  const OpenSubtitlesException(this.status, this.message);
  final int status;
  final String message;

  /// Plain words for the TV screen.
  String get friendly => switch (status) {
        401 when OpenSubtitles.signedIn => 'OpenSubtitles sign-in expired. Check the account in Settings.',
        401 || 403 => 'OpenSubtitles refused the API key or the account details.',
        406 || 429 => 'Today\'s OpenSubtitles download limit is used up. Subtitles you already '
            'downloaded still work; new ones are available again tomorrow. Signing in to an '
            'OpenSubtitles account in Settings raises the limit.',
        _ => message,
      };

  @override
  String toString() => 'OpenSubtitlesException($status, $message)';
}

/// A movie or show on opensubtitles.com.
class Feature {
  const Feature({
    required this.id,
    required this.title,
    required this.year,
    required this.type,
    required this.subtitlesCount,
  });

  final int id;
  final String title;
  final int year;
  final String type;
  final int? subtitlesCount;

  bool get isShow => type.toLowerCase().contains('tv');

  /// Title-case "spider-man: brand new day" for display.
  String get displayTitle => title
      .split(' ')
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');

  static Feature? fromApi(Map<String, Object?> item, {required SubtitleTitleType requestedType}) {
    final a = item['attributes'];
    if (a is! Map<String, Object?>) return null;
    final id = int.tryParse('${a['feature_id'] ?? item['id']}');
    if (id == null) return null;
    final type = '${a['feature_type'] ?? requestedType.name}';
    if (type.toLowerCase() == 'episode') return null;
    return Feature(
      id: id,
      title: '${a['title'] ?? a['original_title'] ?? ''}'.trim(),
      year: int.tryParse('${a['year'] ?? ''}') ?? 0,
      type: type,
      subtitlesCount: int.tryParse('${a['subtitles_count']}'),
    );
  }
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


/// The optional opensubtitles.com account, kept only on this device.
class OpenSubtitlesAccount {
  static const _storage = FlutterSecureStorage();
  static const _accountKey = 'opensubtitles.account';
  static const _userKey = 'opensubtitles.username';
  static const _passKey = 'opensubtitles.password';
  static Future<void>? _signingIn;

  static Future<(String, String)?> load() async {
    final saved = await _storage.read(key: _accountKey);
    if (saved != null) {
      final values = jsonDecode(saved) as List;
      return (values[0] as String, values[1] as String);
    }
    final prefs = await SharedPreferences.getInstance();
    final u = prefs.getString(_userKey) ?? '';
    final p = prefs.getString(_passKey) ?? '';
    if (u.isEmpty || p.isEmpty) return null;
    await save(u, p);
    return (u, p);
  }

  static Future<void> save(String username, String password) async {
    await _storage.write(key: _accountKey, value: jsonEncode([username, password]));
    await _clearLegacy();
  }

  static Future<void> _clearLegacy() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_userKey);
    await prefs.remove(_passKey);
  }

  static Future<void> clear() async {
    try {
      await _clearLegacy();
      await _storage.delete(key: _accountKey);
    } finally {
      OpenSubtitles.signOut();
    }
  }

  /// Tries to restore a saved session. The caller decides whether a session is required.
  static Future<void> ensureSignedIn(OpenSubtitles api) async {
    if (OpenSubtitles.signedIn || !api.configured) return;
    final request = _signingIn ??= _restore(api);
    try {
      await request;
    } finally {
      if (identical(_signingIn, request)) _signingIn = null;
    }
  }

  static Future<void> _restore(OpenSubtitles api) async {
    final revision = OpenSubtitles._sessionRevision;
    try {
      final account = await load();
      if (account != null && revision == OpenSubtitles._sessionRevision) {
        await api.signIn(account.$1, account.$2);
      }
    } catch (_) {
      // Let the caller decide whether to prompt the user to sign in.
    }
  }
}
