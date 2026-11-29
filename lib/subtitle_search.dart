import 'package:material_ui/material_ui.dart';

import 'diagnostics.dart';
import 'opensubtitles.dart';
import 'settings.dart';

/// A downloaded subtitle, ready to hand to the player.
class FoundSubtitle {
  const FoundSubtitle(this.path, this.title, this.language);
  final String path;
  final String title;
  final String language;
}

/// Type a movie or show name, pick the title (newest first), then a subtitle file, and it loads.
class SubtitleSearchDialog extends StatefulWidget {
  const SubtitleSearchDialog({super.key, required this.initialQuery, required this.language});

  final String initialQuery;

  /// 2-letter code to search first (English is always added).
  final String language;

  @override
  State<SubtitleSearchDialog> createState() => _SubtitleSearchDialogState();
}

class _SubtitleSearchDialogState extends State<SubtitleSearchDialog> {
  final _api = OpenSubtitles();
  late final _query = TextEditingController(text: widget.initialQuery);
  final _searchFocus = FocusNode(debugLabel: 'sub-search-button');
  final _firstResult = FocusNode(debugLabel: 'sub-first-result');
  late String _language = widget.language.trim().toLowerCase();
  SubtitleTitleType _titleType = SubtitleTitleType.all;
  List<Feature> _titles = const [];
  Feature? _title; // chosen title: the list shows its subtitle files
  List<SubtitleResult> _results = const [];
  Set<int> _saved = const {};
  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    if (!_api.configured) {
      _status = 'Subtitle search isn\'t set up in this build (no OpenSubtitles API key).';
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _firstResult.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (!mounted) return;
    final q = _query.text.trim();
    if (q.isEmpty || _busy || !_api.configured) return;
    setState(() {
      _busy = true;
      _status = 'Searching…';
      _titles = const [];
      _title = null;
      _results = const [];
    });
    try {
      final titles = await _api.searchTitles(q, type: _titleType);
      DiagLog.add('SUBSEARCH "$q": ${titles.length} titles');
      if (!mounted) return;
      setState(() {
        _titles = titles;
        _status = titles.isEmpty ? 'Nothing found. Try a shorter name, or the original title.' : null;
      });
      if (titles.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _firstResult.requestFocus();
        });
      }
    } on OpenSubtitlesException catch (e) {
      DiagLog.add('SUBSEARCH failed: ${e.status} ${e.message}');
      if (mounted) setState(() => _status = e.friendly);
    } catch (e) {
      DiagLog.add('SUBSEARCH failed: $e');
      if (mounted) setState(() => _status = 'Search failed. Check the internet connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Shows the subtitle files for one title.
  Future<void> _openTitle(Feature f) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _title = f;
      _results = const [];
      _status = 'Loading subtitles for ${f.displayTitle}…';
    });
    try {
      final langs = {_language, 'en'}.toList();
      final results = await _api.subtitlesFor(f, languages: langs);
      DiagLog.add('SUBSEARCH title ${f.id} ${langs.join(',')}: ${results.length} files');
      if (!mounted) return;
      final saved = <int>{
        for (final r in results)
          if (await OpenSubtitles.cached(r) != null) r.fileId,
      };
      if (!mounted) return;
      final left = OpenSubtitles.remainingToday;
      setState(() {
        _results = results;
        _saved = saved;
        _status = results.isEmpty
            ? 'No ${langs.map(_languageName).join(' or ')} subtitles for this title.'
            : left == null
                ? (OpenSubtitles.signedIn
                    ? 'Signed in to OpenSubtitles. Files you already downloaded are reused for free.'
                    : 'Without an account, 5 downloads a day. Files you already downloaded are reused for free.')
                : '$left downloads left today. Files you already downloaded are reused for free.';
      });
      if (results.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _firstResult.requestFocus());
      }
    } on OpenSubtitlesException catch (e) {
      DiagLog.add('SUBSEARCH title failed: ${e.status} ${e.message}');
      if (mounted) setState(() => _status = e.friendly);
    } catch (e) {
      DiagLog.add('SUBSEARCH title failed: $e');
      if (mounted) setState(() => _status = 'Search failed. Check the internet connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _backToTitles() {
    setState(() {
      _title = null;
      _results = const [];
      _status = null;
    });
    if (_titles.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _firstResult.requestFocus());
    }
  }

  Future<void> _pick(SubtitleResult r) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'Downloading…';
    });
    try {
      final wasCached = await OpenSubtitles.cached(r) != null;
      if (!wasCached) await OpenSubtitlesAccount.ensureSignedIn(_api);
      final path = await _api.download(r);
      DiagLog.add('SUBSEARCH loaded ${r.language} file ${r.fileId}'
          '${wasCached ? ' (saved copy)' : ', ${OpenSubtitles.remainingToday ?? '?'} downloads left today'}');
      if (mounted) {
        Navigator.of(context).pop(FoundSubtitle(path, r.release.isEmpty ? r.title : r.release, r.language));
      }
    } on OpenSubtitlesException catch (e) {
      DiagLog.add('SUBSEARCH download failed: ${e.status} ${e.message}');
      if (mounted) setState(() => _status = e.friendly);
    } catch (e) {
      DiagLog.add('SUBSEARCH download failed: $e');
      if (mounted) setState(() => _status = 'Download failed. Check the internet connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _languageName(String code) =>
      subtitleLanguages.where((l) => l.$1 == code).firstOrNull?.$2 ?? code.toUpperCase();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final langChoices = [for (final l in subtitleLanguages) if (l.$1 != 'system' && l.$1 != 'none') l.$1];
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 80, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Find subtitles', style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text('From opensubtitles.com', style: theme.textTheme.bodySmall?.copyWith(color: Colors.white60)),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                children: [
                  for (final (type, label) in const [
                    (SubtitleTitleType.all, 'All'),
                    (SubtitleTitleType.movie, 'Movie'),
                    (SubtitleTitleType.tvshow, 'TV Show'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      autofocus: type == SubtitleTitleType.all,
                      selected: _titleType == type,
                      onSelected: _busy ? null : (selected) {
                        if (!selected) return;
                        setState(() {
                          _titleType = type;
                          _titles = const [];
                          _title = null;
                          _results = const [];
                          if (_api.configured) _status = null;
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _query,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search(),
                      decoration: const InputDecoration(
                        labelText: 'Movie or show name',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: _busy ? null : () {
                      final i = langChoices.indexOf(_language);
                      setState(() => _language = langChoices[(i + 1) % langChoices.length]);
                      final title = _title;
                      if (title != null) _openTitle(title);
                    },
                    child: Text(_languageName(_language)),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    focusNode: _searchFocus,
                    onPressed: _busy ? null : _search,
                    icon: const Icon(Icons.search),
                    label: const Text('Search'),
                  ),
                ],
              ),
              if (_status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Row(children: [
                    if (_busy) ...[
                      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 12),
                    ],
                    Expanded(child: Text(_status!, style: theme.textTheme.bodyLarge)),
                  ]),
                ),
              if (_title != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(children: [
                    TextButton.icon(
                      onPressed: _busy ? null : _backToTitles,
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('All titles'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_title!.displayTitle}${_title!.year > 0 ? ' (${_title!.year})' : ''}',
                        style: theme.textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ]),
                ),
              if (_title == null && _titles.isNotEmpty)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _titles.length,
                      itemBuilder: (_, i) {
                        final f = _titles[i];
                        final count = f.subtitlesCount;
                        final kind = f.isShow ? 'TV Show' : 'Movie';
                        return ListTile(
                          focusNode: i == 0 ? _firstResult : null,
                          leading: Icon(f.isShow ? Icons.tv : Icons.movie_outlined),
                          title: Text('${f.displayTitle}${f.year > 0 ? '  (${f.year})' : ''}',
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(count == null ? kind : '$kind  ·  $count subtitles'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _openTitle(f),
                        );
                      },
                    ),
                  ),
                ),
              if (_title != null && _results.isNotEmpty)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _results.length,
                      itemBuilder: (_, i) {
                        final r = _results[i];
                        final tags = [
                          if (_saved.contains(r.fileId)) 'saved, no download needed',
                          _languageName(r.language),
                          '${r.downloads} downloads',
                          if (r.hearingImpaired) 'HI',
                          if (r.machineTranslated) 'machine translated',
                        ].join('  ·  ');
                        return ListTile(
                          focusNode: i == 0 ? _firstResult : null,
                          leading: const Icon(Icons.closed_caption_outlined),
                          title: Text(r.release.isEmpty ? r.title : r.release,
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(r.release.isEmpty ? tags : '${r.title}\n$tags'),
                          isThreeLine: r.release.isNotEmpty,
                          onTap: () => _pick(r),
                        );
                      },
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
