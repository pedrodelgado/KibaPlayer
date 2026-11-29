import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// OpenSubtitles API key, passed at build time with --dart-define-from-file=env.json.
/// The key lives only in that untracked file. It is never logged or written to the repo.
const String _apiKey = String.fromEnvironment('OPENSUBTITLES_API_KEY');
const _base = 'https://api.opensubtitles.com/api/v1';
const _userAgent = 'KibaPlayer v1.0';

class OnlineSubtitle {
  const OnlineSubtitle({required this.fileId, required this.title});
  final int fileId;
  final String title;
}

/// A subtitle file ready to play: its download link and a name for the menu.
class OnlineSubtitleFile {
  const OnlineSubtitleFile({required this.url, required this.title});
  final String url;
  final String title;
}

class SubtitleSearch {
  static bool get available => _apiKey.isNotEmpty;

  static Future<List<OnlineSubtitle>> search(String query, {String language = 'en'}) async {
    final uri = Uri.parse('$_base/subtitles')
        .replace(queryParameters: {'query': query, 'languages': language});
    final json = await _request('GET', uri);
    final out = <OnlineSubtitle>[];
    for (final item in ((json['data'] as List?) ?? const []).whereType<Map>()) {
      final attr = (item['attributes'] as Map?) ?? const {};
      final files = (attr['files'] as List?) ?? const [];
      if (files.isEmpty || files.first is! Map) continue;
      final id = (files.first as Map)['file_id'];
      if (id is! int) continue;
      final release = attr['release'];
      out.add(OnlineSubtitle(
        fileId: id,
        title: release is String && release.trim().isNotEmpty ? release.trim() : query,
      ));
    }
    return out;
  }

  static Future<OnlineSubtitleFile> download(OnlineSubtitle s) async {
    final json = await _request('POST', Uri.parse('$_base/download'), body: {'file_id': s.fileId});
    final link = json['link'];
    if (link is! String || link.isEmpty) throw const HttpException('No download link');
    return OnlineSubtitleFile(url: link, title: s.title);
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
    } catch (_) {
      if (mounted) setState(() => _message = 'Download failed. Try another result.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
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
              const SizedBox(height: 12),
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
