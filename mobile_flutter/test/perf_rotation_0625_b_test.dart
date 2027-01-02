// Performance rotation 0625, agent B: pooled session HTTP client,
// leaderboard limit clamp, and explore alpha-sort key folding.
// Pure/unit checks only — no network is touched.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/security/pinned_http.dart';
import 'package:quizspace_mobile/services/explore_ranking.dart';

QuizModel _quiz(String id, String title,
        {String createdAt = '2026-12-01T10:00:00Z',
        List<String> tags = const []}) =>
    QuizModel.fromMap({
      'id': id,
      'title': title,
      'category': 'علوم',
      'created_at': createdAt,
      'tags': tags,
    });

void main() {
  group('shared session http client', () {
    test('consecutive calls reuse one pooled client', () {
      final first = QuizSpaceRepository.debugSharedSessionClient();
      final second = QuizSpaceRepository.debugSharedSessionClient();
      expect(identical(first, second), isTrue);
    });

    test('a pinning switch flip replaces the pooled client', () {
      final before = QuizSpaceRepository.debugSharedSessionClient();
      final wasPinned = pinningAllowed;
      addTearDown(() => setPinningAllowed(wasPinned));
      setPinningAllowed(!wasPinned);
      final afterFlip = QuizSpaceRepository.debugSharedSessionClient();
      expect(identical(before, afterFlip), isFalse,
          reason: 'a pooled client keeps its birth trust store, so '
              'reuse across a flip would keep the old pinning decision');
      // And the replacement is itself pooled until the next flip.
      expect(
          identical(afterFlip, QuizSpaceRepository.debugSharedSessionClient()),
          isTrue);
    });
  });

  group('leaderboard limit clamp', () {
    test('bounds the board size the client will ask for', () {
      expect(clampLeaderboardLimit(35), 35);
      expect(clampLeaderboardLimit(200), 200);
      expect(clampLeaderboardLimit(201), 200);
      expect(clampLeaderboardLimit(100000), 200);
      expect(clampLeaderboardLimit(0), 1);
      expect(clampLeaderboardLimit(-5), 1);
    });
  });

  group('explore alpha sort', () {
    test('orders by folded key, newest first on ties, stable after', () {
      final rows = [
        _quiz('b1', 'بنية الذرة', createdAt: '2026-12-01T10:00:00Z'),
        _quiz('a-old', 'أحياء', createdAt: '2026-12-01T10:00:00Z'),
        _quiz('a-new', 'احياء', createdAt: '2026-12-05T10:00:00Z'),
        _quiz('a-same', 'إحياء', createdAt: '2026-12-05T10:00:00Z'),
        _quiz('c1', 'جغرافيا', createdAt: '2026-12-03T10:00:00Z'),
      ];
      final ids = rankExploreQuizzes(rows, ExploreSort.alpha)
          .map((row) => row.quiz.id)
          .toList();
      // أحياء/احياء/إحياء fold to one key: newest first, and the two
      // same-instant rows keep their input order.
      expect(ids, ['a-new', 'a-same', 'a-old', 'b1', 'c1']);
    });

    test('sort key folding is unchanged', () {
      expect(arabicSortKey('إحياء'), 'احياء');
      expect(arabicSortKey('آمنة'), 'امنه');
      expect(arabicSortKey('ٱلخلية'), 'الخليه');
      expect(arabicSortKey('مدرسة'), 'مدرسه');
      expect(arabicSortKey('فتى'), 'فتي');
      expect(arabicSortKey('سؤال'), 'سوال');
      expect(arabicSortKey('الخلــية'), 'الخليه');
      expect(arabicSortKey('  Biology 101 '), 'biology 101');
      // Diacritics (fatha/shadda) strip without eating letters.
      expect(arabicSortKey('بِسْم'), 'بسم');
    });

    test('top tags tolerate a negative cap instead of throwing', () {
      final rows = [
        _quiz('1', 'واحد', tags: ['أحياء']),
      ];
      expect(exploreTopTags(rows, cap: -1), isEmpty);
      expect(exploreTopTags(rows, cap: 0), isEmpty);
      expect(exploreTopTags(rows, cap: 5), ['أحياء']);
    });
  });
}
