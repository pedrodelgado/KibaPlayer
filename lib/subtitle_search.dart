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
  const SubtitleSearchDialog({super.key, required this.initialQuery, required this.language, this.hashVideo});

  final String initialQuery;

  /// 2-letter code to search first (English is always added).
  final String language;
  final Future<String?> Function()? hashVideo;

  @override
  State<SubtitleSearchDialog> createState() => _SubtitleSearchDialogState();
}

class _SubtitleSearchDialogState extends State<SubtitleSearchDialog> {
  final _api = OpenSubtitles();
  late final _query = TextEditingController(text: widget.initialQuery);
  final _searchFocus = FocusNode(debugLabel: 'sub-search-button');
  final _firstResult = FocusNode(debugLabel: 'sub-first-result');
  SubtitleTitleType _titleType = SubtitleTitleType.all;
  List<Feature> _titles = const [];
  List<SubtitleResult> _hashMatches = const [];
  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    if (!_api.configured) {
      _status = 'Subtitle search isn\'t set up in this build (no OpenSubtitles API key).';
    } else if (widget.hashVideo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkVideoOnOpen());
    }
  }

  Future<void> _checkVideoOnOpen() async {
    if (!mounted || _busy || ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      _busy = true;
      _status = 'Checking this video for subtitle matches…';
    });
    final matches = await _findHashMatches();
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      _busy = false;
      _hashMatches = matches;
      _status = matches.isEmpty ? 'No exact video matches. Search by title instead.' : null;
    });
    if (matches.isNotEmpty) {
      await _openFiles(
        title: 'Matches for this video',
        load: () async => matches,
        byVideoHash: true,
      );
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
    });
    try {
      final titles = await _api.searchTitles(q, type: _titleType);
      DiagLog.add('SUBSEARCH "$q": ${titles.length} titles');
      if (!mounted) return;
      setState(() {
        _titles = titles;
        _status = titles.isEmpty ? 'No titles found. Try the original title.' : null;
      });
      if (titles.isNotEmpty || _hashMatches.isNotEmpty) {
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

  List<String> get _languages => {widget.language.trim().toLowerCase(), 'en'}.toList();

  Future<List<SubtitleResult>> _findHashMatches() async {
    try {
      final hash = await widget.hashVideo?.call();
      if (hash == null) {
        DiagLog.add('SUBSEARCH video hash: source could not be read');
        return const [];
      }
      final matches = await _api.subtitlesForHash(hash, languages: _languages);
      DiagLog.add('SUBSEARCH video hash: ${matches.length} matching subtitle files');
      return matches;
    } on Exception catch (e) {
      DiagLog.add('SUBSEARCH video hash lookup failed: ${e.runtimeType}');
      return const [];
    }
  }

  Future<void> _openFiles({
    required String title,
    required Future<List<SubtitleResult>> Function() load,
    bool showEpisodeDetails = false,
    bool byVideoHash = false,
  }) async {
    if (_busy) return;
    final found = await showDialog<FoundSubtitle>(
      context: context,
      builder: (_) => _SubtitleFilesDialog(
        api: _api,
        title: title,
        load: load,
        languages: _languages,
        showEpisodeDetails: showEpisodeDetails,
        byVideoHash: byVideoHash,
      ),
    );
    if (found != null && mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(found);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
              if (_titles.isNotEmpty || _hashMatches.isNotEmpty)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _titles.length + (_hashMatches.isEmpty ? 0 : 1),
                      itemBuilder: (_, i) {
                        final matches = _hashMatches;
                        if (i == 0 && matches.isNotEmpty) {
                          return ListTile(
                            focusNode: _firstResult,
                            leading: const Icon(Icons.closed_caption_outlined),
                            title: const Text('Matches for this video'),
                            subtitle: Text('${matches.length} subtitle files matched by video hash'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _openFiles(title: 'Matches for this video', load: () async => matches),
                          );
                        }
                        final f = _titles[i - (matches.isEmpty ? 0 : 1)];
                        final count = f.subtitlesCount;
                        final kind = f.isShow ? 'TV Show' : 'Movie';
                        return ListTile(
                          focusNode: i == 0 ? _firstResult : null,
                          leading: Icon(f.isShow ? Icons.tv : Icons.movie_outlined),
                          title: Text('${f.displayTitle}${f.year > 0 ? '  (${f.year})' : ''}',
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(count == null ? kind : '$kind  ·  $count subtitles'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _openFiles(
                            title: '${f.displayTitle}${f.year > 0 ? ' (${f.year})' : ''}',
                            load: () => _api.subtitlesFor(f, languages: _languages),
                            showEpisodeDetails: f.isShow,
                          ),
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

class _SubtitleFilesDialog extends StatefulWidget {
  const _SubtitleFilesDialog({
    required this.api,
    required this.title,
    required this.load,
    required this.languages,
    required this.showEpisodeDetails,
    required this.byVideoHash,
  });

  final OpenSubtitles api;
  final String title;
  final Future<List<SubtitleResult>> Function() load;
  final List<String> languages;
  final bool showEpisodeDetails;
  final bool byVideoHash;

  @override
  State<_SubtitleFilesDialog> createState() => _SubtitleFilesDialogState();
}

class _SubtitleFilesDialogState extends State<_SubtitleFilesDialog> {
  final _firstResult = FocusNode(debugLabel: 'first-subtitle-file');
  List<SubtitleResult> _results = const [];
  Set<int> _saved = const {};
  bool _busy = true;
  String? _status = 'Loading subtitles…';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _firstResult.dispose();
    super.dispose();
  }

  /// Shows the subtitle files for one title.
  Future<void> _load() async {
    try {
      final results = await widget.load();
      DiagLog.add('SUBSEARCH ${widget.languages.join(',')}: ${results.length} files');
      if (!mounted) return;
      final saved = <int>{
        for (final r in results)
          if (await OpenSubtitles.cached(r) != null) r.fileId,
      };
      if (!mounted) return;
      setState(() {
        _results = results;
        _saved = saved;
        _status = results.isNotEmpty
            ? null
            : widget.byVideoHash
                ? 'No exact matches for this video. Try searching by title.'
                : 'No ${widget.languages.map(_languageName).join(' or ')} subtitles for this title.';
      });
      if (results.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ModalRoute.of(context)?.isCurrent == true) _firstResult.requestFocus();
        });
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

  Future<void> _pick(SubtitleResult r) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'Downloading…';
    });
    try {
      final wasCached = await OpenSubtitles.cached(r) != null;
      final path = await widget.api.download(r);
      DiagLog.add('SUBSEARCH loaded ${r.language} file ${r.fileId}'
          '${wasCached ? ' (saved copy)' : ', ${OpenSubtitles.remainingToday ?? '?'} downloads left today'}');
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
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
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.title, style: theme.textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
              Text(
                _results.isEmpty ? 'Subtitle files' : '${_results.length} subtitle files',
                style: theme.textTheme.bodyMedium,
              ),
              if (_status case final status?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(children: [
                    if (_busy) ...[
                      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 12),
                    ],
                    Expanded(child: Text(status)),
                  ]),
                ),
              if (_results.isNotEmpty)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _results.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final result = _results[i];
                        final metadata = [
                          if (widget.showEpisodeDetails && result.release.isNotEmpty && result.title.isNotEmpty)
                            result.title,
                          _languageName(result.language),
                          '${result.downloads} downloads',
                          if (_saved.contains(result.fileId)) 'Saved',
                          if (result.hearingImpaired) 'SDH',
                          if (result.machineTranslated) 'Machine translated',
                        ].join('  ·  ');
                        final release = result.release.isEmpty ? result.fileName : result.release;
                        return ListTile(
                          focusNode: i == 0 ? _firstResult : null,
                          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
                          leading: const Icon(Icons.closed_caption_outlined),
                          title: Text(release.isEmpty ? result.title : release,
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(metadata, maxLines: 1, overflow: TextOverflow.ellipsis),
                          onTap: () => _pick(result),
                        );
                      },
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  autofocus: true,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back),
                  label: Text(widget.byVideoHash ? 'Back to search' : 'Back to titles'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
