import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/diagnostics.dart';
import 'package:kibaplayer/resume_store.dart';

void main() {
  test('log lines never keep account details from links', () {
    final line = DiagLog.redact('ERROR: could not open http://iptv.example:8080/movie/alice/s3cret/123.mkv?token=abc');
    expect(line, isNot(contains('alice')));
    expect(line, isNot(contains('s3cret')));
    expect(line, isNot(contains('token')));
    expect(line, contains('http://iptv.example:8080/…/*.mkv'));
  });

  test('resume keys are hashes and ignore changing tokens', () {
    final a = ResumeStore.keyFor('http://h/movie/u/p/1.mkv?token=1');
    final b = ResumeStore.keyFor('http://h/movie/u/p/1.mkv?token=2');
    expect(a, b);
    expect(a, hasLength(64));
    expect(a, isNot(contains('movie')));
  });

  test('resume only for videos started and not finished', () {
    const hour = Duration(hours: 1);
    expect(ResumeStore.worthResuming(const Duration(seconds: 10), hour), false);
    expect(ResumeStore.worthResuming(const Duration(minutes: 20), hour), true);
    expect(ResumeStore.worthResuming(const Duration(minutes: 58), hour), false);
  });
}
