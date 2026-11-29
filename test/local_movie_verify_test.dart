import 'package:flutter_test/flutter_test.dart';
import 'package:kibaplayer/movie_hash.dart';

void main() {
  const movie = String.fromEnvironment('LOCAL_MOVIE_PATH');
  test(
    'hashes the local reference movie to its known OpenSubtitles hash',
    () async {
      expect(await openSubtitlesMovieHash(movie), '7809b2824c45cdfa');
    },
    skip: movie.isEmpty ? 'Set LOCAL_MOVIE_PATH to the reference movie.' : false,
  );
}
