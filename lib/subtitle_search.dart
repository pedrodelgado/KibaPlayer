import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// OpenSubtitles API key, passed at build time with --dart-define-from-file=env.json.
/// The key lives only in that untracked file. It is never logged or written to the repo.
const String _apiKey = String.fromEnvironment('OPENSUBTITLES_API_KEY');
const _base = 'https://api.opensubtitles.com/api/v1';
const _userAgent = 'KibaPlayer v1.0';

class OnlineSubtitle {
  const OnlineSubtitle({required this.fileId, required this.title, this.year = 0});
  final int fileId;
  final String title;

  /// Release year of the movie or episode, used to sort newest first. 0 when unknown.
  final int year;
}

/// A subtitle file ready to play: a local file path and a name for the menu.
class OnlineSubtitleFile {
  const OnlineSubtitleFile({required this.path, required this.title});
  final String path;
  final String title;
}

/// Thrown when the account has used its daily downloads (OpenSubtitles answers 406 or 429).
class SubtitleQuotaException implements Exception {
  const SubtitleQuotaException();
  @override
  String toString() => 'Daily subtitle download limit reached';
}

class SubtitleSearch {
  static bool get available => _apiKey.isNotEmpty;

  /// Downloads left today, from the last download response. Null until the first download.
  static int? remainingDownloads;

  static final Map<String, List<OnlineSubtitle>> _searchCache = {};

  /// Searches are free to repeat, so each query is cached for the session.
  static Future<List<OnlineSubtitle>> search(String query, {String language = 'en'}) async {
    final key = '${language}|${query.toLowerCase().trim()}';
    final cached = _searchCache[key];
    if (cached != null) return cached;

    final uri = Uri.parse('$_base/subtitles').replace(queryParameters: {
      'query': query,
      'languages': language,
      'order_by': 'upload_date',
      'order_direction': 'desc',
    });
    final json = await _request('GET', uri);
    final out = <OnlineSubtitle>[];
    for (final item in ((json['data'] as List?) ?? const []).whereType<Map>()) {
      final attr = (item['attributes'] as Map?) ?? const {};
      final files = (attr['files'] as List?) ?? const [];
      if (files.isEmpty || files.first is! Map) continue;
      final id = (files.first as Map)['file_id'];
      if (id is! int) continue;
      final release = attr['release'];
      final details = attr['feature_details'];
      final rawYear = details is Map ? details['year'] : null;
      final year = rawYear is int ? rawYear : int.tryParse('$rawYear') ?? 0;
      out.add(OnlineSubtitle(
        fileId: id,
        title: release is String && release.trim().isNotEmpty ? release.trim() : query,
        year: year,
      ));
    }
    // Newest movie or episode first, then the most recent uploads.
    out.sort((a, b) => b.year.compareTo(a.year));
    _searchCache[key] = out;
    return out;
  }

  /// Returns a local copy of the subtitle. A file already on disk is reused, so picking the
  /// same subtitle again does not use one of the daily downloads.
  static Future<OnlineSubtitleFile> download(OnlineSubtitle s) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/subtitles');
    final file = File('${dir.path}/${s.fileId}.srt');
    if (await file.exists() && await file.length() > 0) {
      return OnlineSubtitleFile(path: file.path, title: s.title);
    }

    final json = await _request('POST', Uri.parse('$_base/download'), body: {'file_id': s.fileId});
    final remaining = json['remaining'];
    if (remaining is int) remainingDownloads = remaining;
    final link = json['link'];
    if (link is! String || link.isEmpty) throw const HttpException('No download link');

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(link));
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('Subtitle file returned ${res.statusCode}');
      final bytes = await res.fold<List<int>>([], (acc, chunk) => acc..addAll(chunk));
      await dir.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    } finally {
      client.close(force: true);
    }
    return OnlineSubtitleFile(path: file.path, title: s.title);
  }

  static Future<Map<String, dynamic>> _request(String method, Uri uri, {Map<String, Object?>? body}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.openUrl(method, uri);
      req.headers.set('Api-Key', _apiKey);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      // 406 and 429 both mean the account has no downloads left for today.
      if (res.statusCode == 406 || res.statusCode == 429) throw const SubtitleQuotaException();
      if (res.statusCode != 200) throw HttpException('OpenSubtitles returned ${res.statusCode}');
      return jsonDecode(text) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }
}

/// Type a movie or show name, pick a result, and get back its subtitle file.
class SubtitleSearchDialog extends StatefulWidget {
  const SubtitleSearchDialog({super.key});

  @override
  State<SubtitleSearchDialog> createState() => _SubtitleSearchDialogState();
}

class _SubtitleSearchDialogState extends State<SubtitleSearchDialog> {
  final _query = TextEditingController();
  List<OnlineSubtitle>? _results;
  String? _message;
  bool _busy = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final results = await SubtitleSearch.search(q);
      if (!mounted) return;
      setState(() {
        _results = results;
        _message = results.isEmpty ? 'No English subtitles found.' : null;
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Search failed. Check the connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick(OnlineSubtitle s) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final file = await SubtitleSearch.download(s);
      if (mounted) Navigator.of(context).pop(file);
    } on SubtitleQuotaException {
      if (mounted) {
        setState(() => _message =
            'Today\'s subtitle download limit is used up (5 a day). Subtitles you already downloaded still work. Try again tomorrow.');
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'Download failed. Try another result.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    final left = SubtitleSearch.remainingDownloads;
    return AlertDialog(
      title: const Text('Find subtitles'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!SubtitleSearch.available)
              const Text('This build has no OpenSubtitles key, so search is off.')
            else ...[
              TextField(
                controller: _query,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: const InputDecoration(hintText: 'Movie or show name'),
              ),
              const SizedBox(height: 8),
              Text(
                left == null
                    ? 'Downloads are limited to 5 a day. Searching is free.'
                    : 'Downloads left today: $left of 5. Searching is free.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              if (_busy) const LinearProgressIndicator(),
              if (_message != null) Padding(padding: const EdgeInsets.all(8), child: Text(_message!)),
              if (results != null)
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final r in results)
                        ListTile(
                          dense: true,
                          title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: r.year > 0 ? Text('${r.year}') : null,
                          onTap: _busy ? null : () => _pick(r),
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
        if (SubtitleSearch.available)
          FilledButton(onPressed: _busy ? null : _search, child: const Text('Search')),
      ],
    );
  }
}
