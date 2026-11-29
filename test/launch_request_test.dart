import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/launch_request.dart';

void main() {
  test('parses an MX Player style hand-off from an IPTV app', () {
    final req = LaunchRequest.fromMap({
      'uri': 'http://example.com:8080/movie/user/pass/123.mkv',
      'title': 'Some Movie (2024)',
      'positionMs': 90500,
      'headers': {'User-Agent': 'IPTVSmartersPro'},
      'subtitles': ['http://example.com/a.srt', 'http://example.com/b.srt'],
      'subtitleNames': ['English'],
      'enabledSubtitle': 'http://example.com/b.srt',
      'returnResult': true,
    })!;

    expect(req.displayTitle, 'Some Movie (2024)');
    expect(req.startPosition, const Duration(milliseconds: 90500));
    expect(req.headers['User-Agent'], 'IPTVSmartersPro');
    expect(req.subtitles.length, 2);
    expect(req.subtitles[0].name, 'English');
    expect(req.subtitles[1].name, isNull);
    expect(req.enabledSubtitle, 'http://example.com/b.srt');
  });

  test('falls back to the file name when no title is sent', () {
    final req = LaunchRequest.fromMap({'uri': 'http://host/live/u/p/Channel%201.ts'})!;
    expect(req.displayTitle, 'Channel 1');
    // Xtream-style ids show the file name; the rest of the link (user/pass) never shows.
    expect(LaunchRequest.fromMap({'uri': 'http://host:8080/series/u/p/12345.mkv'})!.displayTitle, '12345.mkv');
    expect(LaunchRequest.cleanFileTitle('http://h/movie/The.Big.Film.2019.mkv'), 'The Big Film 2019');
    expect(req.startPosition, Duration.zero);
    expect(req.headers, isEmpty);
  });

  test('ignores launches without a stream', () {
    expect(LaunchRequest.fromMap(null), isNull);
    expect(LaunchRequest.fromMap({'title': 'x'}), isNull);
  });
}
