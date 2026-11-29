import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/opensubtitles.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('migrates an existing account to secure storage and removes it on sign-out', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'opensubtitles.username': 'example-user',
      'opensubtitles.password': 'example-password',
    });

    expect(await OpenSubtitlesAccount.load(), ('example-user', 'example-password'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('opensubtitles.username'), isFalse);
    expect(prefs.containsKey('opensubtitles.password'), isFalse);
    expect(await OpenSubtitlesAccount.load(), ('example-user', 'example-password'));

    await OpenSubtitlesAccount.clear();
    expect(await OpenSubtitlesAccount.load(), isNull);
    expect(OpenSubtitles.signedIn, isFalse);
  });

  test('feature search can identify Breeder without a movie subtitle count', () {
    final feature = Feature.fromApi({
      'attributes': {
        'feature_id': '3119300',
        'title': 'breeder',
        'year': '2026',
      },
    }, requestedType: SubtitleTitleType.movie)!;

    expect(feature.id, 3119300);
    expect(feature.displayTitle, 'Breeder');
    expect(feature.year, 2026);
    expect(feature.subtitlesCount, isNull);
    expect(feature.isShow, isFalse);
  });

  test('feature search uses the requested type when a show has no type field', () {
    final feature = Feature.fromApi({
      'attributes': {
        'feature_id': '1073691',
        'title': 'breeders',
        'year': '2020',
        'subtitles_count': 16,
      },
    }, requestedType: SubtitleTitleType.tvshow)!;

    expect(feature.isShow, isTrue);
    expect(feature.subtitlesCount, 16);
  });
}
