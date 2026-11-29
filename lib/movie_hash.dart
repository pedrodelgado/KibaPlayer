import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

const _chunkSize = 64 * 1024;
const _timeout = Duration(seconds: 5);
const _android = MethodChannel('kibaplayer/launch');

/// OpenSubtitles hashes the file size and the first and last 64 KiB.
/// HTTP sources must serve exact byte ranges so playback can continue independently.
Future<String?> openSubtitlesMovieHash(String source, {Map<String, String> headers = const {}}) async {
  try {
    final uri = Uri.parse(source);
    if (uri.isScheme('content')) {
      final ranges = await _android.invokeMapMethod<String, Object?>('readVideoHashRanges', {'uri': source})
          .timeout(_timeout);
      final size = ranges?['size'];
      final first = ranges?['first'];
      final last = ranges?['last'];
      if (size is! int || size < _chunkSize * 2 || first is! Uint8List || last is! Uint8List) return null;
      return _hash(size, first, last);
    }
    if (uri.isScheme('file') || (!uri.hasScheme && source.startsWith('/'))) {
      final file = await (uri.hasScheme ? File.fromUri(uri) : File(source)).open();
      try {
        final size = await file.length();
        if (size < _chunkSize * 2) return null;
        final first = await file.read(_chunkSize);
        await file.setPosition(size - _chunkSize);
        return _hash(size, first, await file.read(_chunkSize));
      } finally {
        await file.close();
      }
    }
    if (!uri.isScheme('https') && !uri.isScheme('http')) return null;
    final path = uri.path.toLowerCase();
    if (path.endsWith('.m3u8') || path.endsWith('.mpd') || path.endsWith('.m3u')) return null;

    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = _timeout;
    try {
      return await _hashHttp(client, uri, headers).timeout(_timeout);
    } finally {
      client.close(force: true);
    }
  } on Exception {
    return null;
  }
}

Future<String?> _hashHttp(HttpClient client, Uri uri, Map<String, String> headers) async {
  final first = await _readRange(client, uri, headers, 0);
  if (first == null || first.size < _chunkSize * 2) return null;
  final last = await _readRange(client, uri, headers, first.size - _chunkSize);
  if (last == null || last.size != first.size) return null;
  return _hash(first.size, first.bytes, last.bytes);
}

Future<({int size, Uint8List bytes})?> _readRange(
    HttpClient client, Uri uri, Map<String, String> headers, int start) async {
  final end = start + _chunkSize - 1;
  final request = await client.getUrl(uri);
  request.followRedirects = false;
  headers.forEach(request.headers.set);
  request.headers
    ..set(HttpHeaders.rangeHeader, 'bytes=$start-$end')
    ..set(HttpHeaders.acceptEncodingHeader, 'identity');
  final response = await request.close();
  if (response.statusCode != HttpStatus.partialContent) return null;
  final encoding = response.headers.value(HttpHeaders.contentEncodingHeader)?.toLowerCase();
  if (encoding != null && encoding != 'identity') return null;
  final mime = response.headers.contentType?.mimeType;
  if (mime == 'application/dash+xml' || (mime?.contains('mpegurl') ?? false)) return null;
  final contentRange = response.headers.value('content-range') ?? '';
  final prefix = 'bytes $start-$end/';
  if (!contentRange.startsWith(prefix)) return null;
  final size = int.tryParse(contentRange.substring(prefix.length));
  if (size == null || size <= end) return null;
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > _chunkSize) return null;
    bytes.add(chunk);
  }
  return bytes.length == _chunkSize ? (size: size, bytes: bytes.takeBytes()) : null;
}

String? _hash(int size, Uint8List first, Uint8List last) {
  if (first.length != _chunkSize || last.length != _chunkSize) return null;
  var total = BigInt.from(size);
  for (final chunk in [first, last]) {
    final data = ByteData.sublistView(chunk);
    for (var i = 0; i < _chunkSize; i += 8) {
      total += BigInt.from(data.getInt64(i, Endian.little));
    }
  }
  return total.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}
