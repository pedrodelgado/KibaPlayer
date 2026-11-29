import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/diagnostics.dart';
import 'package:kibaplayer/resume_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  test('keeps old and new playback positions beyond ten and clears only resume data', () async {
    SharedPreferences.setMockInitialValues({
      'resume.v1': '[{"k":"${ResumeStore.keyFor('/old.mkv')}","t":"Old","p":60000,"d":180000,"at":0}]',
      'settings.seekStepSeconds': 30,
    });
    await Future.wait([
      for (var i = 0; i < 25; i++)
        ResumeStore.record(
          uri: '/video-$i.mkv',
          title: 'Video $i',
          position: const Duration(minutes: 1),
          duration: const Duration(minutes: 3),
        ),
    ]);
    expect((await ResumeStore.find('/old.mkv'))?.position, const Duration(minutes: 1));
    for (var i = 0; i < 25; i++) {
      expect((await ResumeStore.find('/video-$i.mkv'))?.position, const Duration(minutes: 1));
    }
    await ResumeStore.clear();
    expect(await ResumeStore.find('/old.mkv'), isNull);
    expect(await ResumeStore.find('/video-24.mkv'), isNull);
    expect((await SharedPreferences.getInstance()).getInt('settings.seekStepSeconds'), 30);
  });
}
