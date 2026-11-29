import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where you stopped in the last few videos, so a video started again from an IPTV app
/// that sends no position can pick up where it left off.
///
/// IPTV links contain the account username and password, so the link itself is never
/// stored: only a SHA-256 of it, the title, the position and the length.
class ResumeStore {
  ResumeStore._();

  static const _key = 'resume.v1';
  static const maxEntries = 10;

  /// Not worth resuming before this point.
  static const minPosition = Duration(seconds: 30);

  /// The last 5% counts as finished (credits).
  static const finishedFraction = 0.95;

  /// The stable part of a link: no query or fragment (tokens and expiry change).
  static String keyFor(String uri) {
    final u = Uri.tryParse(uri);
    final normal = u == null
        ? uri
        : u.replace(query: '', fragment: '').toString().replaceAll(RegExp(r'[?#]+$'), '');
    return sha256.convert(utf8.encode(normal)).toString();
  }

  static Future<List<ResumePoint>> _all() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return [];
      return [
        for (final e in (jsonDecode(raw) as List).cast<Map<String, Object?>>()) ResumePoint.fromJson(e),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(List<ResumePoint> points) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode([for (final p in points) p.toJson()]));
    } catch (_) {}
  }

  /// The saved point for this link, if it is worth offering.
  static Future<ResumePoint?> find(String uri) async {
    final key = keyFor(uri);
    final p = (await _all()).where((p) => p.key == key).firstOrNull;
    if (p == null || !worthResuming(p.position, p.duration)) return null;
    return p;
  }

  static bool worthResuming(Duration position, Duration duration) {
    if (position < minPosition) return false;
    if (duration > Duration.zero && position.inMilliseconds >= duration.inMilliseconds * finishedFraction) {
      return false;
    }
    return true;
  }

  /// Records the position. Finished or barely started videos are removed instead.
  static Future<void> record({
    required String uri,
    required String title,
    required Duration position,
    required Duration duration,
  }) async {
    final key = keyFor(uri);
    final points = (await _all()).where((p) => p.key != key).toList();
    if (worthResuming(position, duration)) {
      points.insert(
        0,
        ResumePoint(
          key: key,
          title: title,
          position: position,
          duration: duration,
          savedAt: DateTime.now(),
        ),
      );
    }
    if (points.length > maxEntries) points.removeRange(maxEntries, points.length);
    await _save(points);
  }

  static Future<void> forget(String uri) async {
    final key = keyFor(uri);
    await _save((await _all()).where((p) => p.key != key).toList());
  }
}

class ResumePoint {
  const ResumePoint({
    required this.key,
    required this.title,
    required this.position,
    required this.duration,
    required this.savedAt,
  });

  final String key;
  final String title;
  final Duration position;
  final Duration duration;
  final DateTime savedAt;

  Map<String, Object> toJson() => {
        'k': key,
        't': title,
        'p': position.inMilliseconds,
        'd': duration.inMilliseconds,
        'at': savedAt.millisecondsSinceEpoch,
      };

  static ResumePoint fromJson(Map<String, Object?> j) => ResumePoint(
        key: j['k'] as String? ?? '',
        title: j['t'] as String? ?? '',
        position: Duration(milliseconds: (j['p'] as num?)?.toInt() ?? 0),
        duration: Duration(milliseconds: (j['d'] as num?)?.toInt() ?? 0),
        savedAt: DateTime.fromMillisecondsSinceEpoch((j['at'] as num?)?.toInt() ?? 0),
      );
}
