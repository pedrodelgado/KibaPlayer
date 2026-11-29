import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/movie_hash.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final video = Uint8List(3 * 65536);
  final data = ByteData.sublistView(video);
  data.setInt64(0, -1, Endian.little);
  data.setInt64(65536, 42, Endian.little); // The middle is ignored.
  data.setInt64(video.length - 8, 5, Endian.little);
  const expected = '0000000000030004';

  test('hashes the byte ranges from an Android content URI', () async {
    const uri = 'content://example.documents/video';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('kibaplayer/launch'),
      (call) async {
        expect(call.method, 'readVideoHashRanges');
        expect(call.arguments, {'uri': uri});
        return {
          'size': video.length,
          'first': video.sublist(0, 65536),
          'last': video.sublist(video.length - 65536),
        };
      },
    );
    expect(await openSubtitlesMovieHash(uri), expected);
  });

  test('hashes the file ends with little-endian words and 64-bit wrapping', () async {
    final folder = await Directory.systemTemp.createTemp('kiba-movie-hash-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/video.mp4');
    await file.writeAsBytes(video);
    expect(await openSubtitlesMovieHash(file.uri.toString()), expected);
    await file.writeAsBytes([0, 1, 2]);
    expect(await openSubtitlesMovieHash(file.path), isNull);
  });

  test('streams only the two requested ranges and preserves playback headers', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final ranges = <String?>[];
      final headers = <String?>[];
      server.listen((request) async {
        final range = request.headers.value('range');
        ranges.add(range);
        headers.add(request.headers.value('x-video-test'));
        if (request.uri.path == '/no-range.mp4') {
          await request.response.close();
          return;
        }
        final start = ranges.length == 1 ? 0 : video.length - 65536;
        final end = start + 65535;
        request.response
          ..statusCode = HttpStatus.partialContent
          ..headers.set('content-range', 'bytes $start-$end/${video.length}')
          ..add(video.sublist(start, end + 1));
        await request.response.close();
      });
      final uri = 'http://127.0.0.1:${server.port}';
      expect(await openSubtitlesMovieHash('$uri/video.mp4', headers: {'x-video-test': 'yes'}), expected);
      expect(ranges, ['bytes=0-65535', 'bytes=131072-196607']);
      expect(headers, ['yes', 'yes']);
      expect(await openSubtitlesMovieHash('$uri/no-range.mp4'), isNull);
      expect(await openSubtitlesMovieHash('$uri/video.m3u8'), isNull);
      expect(ranges, hasLength(3));
    }, _RealHttp());
  });
}

class _RealHttp extends HttpOverrides {}
