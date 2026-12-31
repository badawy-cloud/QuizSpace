// Parity Depth-3B unit tests: deep-link challenge/referral parsing,
// explore ordering (the web's five sorts + forYou scoring), recent
// searches, handle shape, referral/motivation/season model parsing,
// the level roadmap thresholds, preset catalogs and the challenge
// share text. Pure logic only; the surfaces are captured in
// parity_depth3b_frames_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/parity_depth3b_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart'
    show quizChallengeUrl, resultShareText;
import 'package:quizspace_mobile/services/deep_link_service.dart';
import 'package:quizspace_mobile/services/explore_ranking.dart';
import 'package:quizspace_mobile/services/parity_depth3b_stores.dart';

QuizModel _quiz(
  String id,
  String title, {
  String category = 'علوم',
  String creatorId = '',
  int plays = 0,
  double rating = 0,
  int ratingsCount = 0,
  List<String> tags = const [],
  String createdAt = '2026-12-01T10:00:00Z',
  int questions = 5,
}) =>
    QuizModel.fromMap({
      'id': id,
      'title': title,
      'category': category,
      'creator_id': creatorId,
      'total_plays': plays,
      'avg_rating': rating,
      'ratings_count': ratingsCount,
      'tags': tags,
      'created_at': createdAt,
      'questions_count': questions,
    });

void main() {
  group('deep links: challenge and referral', () {
    test('query quiz with challenge=true keeps the flag', () {
      final target =
          parseDeepLink('https://quiz-space.live/?quiz=q1&challenge=true');
      expect(target?.kind, DeepLinkKind.quiz);
      expect(target?.value, 'q1');
      expect(target?.challenge, isTrue);
    });

    test('hash quiz route with challenge query keeps the flag', () {
      final target =
          parseDeepLink('https://quiz-space.live/#/quiz/q2?challenge=true');
      expect(target?.kind, DeepLinkKind.quiz);
      expect(target?.challenge, isTrue);
    });

    test('plain quiz link is not a challenge', () {
      final target = parseDeepLink('https://quiz-space.live/#/quiz/q3');
      expect(target?.challenge, isFalse);
    });

    test('ref code opens the referral door', () {
      final target = parseDeepLink('https://quiz-space.live/?ref=ahmed_dev');
      expect(target?.kind, DeepLinkKind.referral);
      expect(target?.value, 'ahmed_dev');
    });

    test('customization and timed doors are shell tabs now', () {
      for (final tab in [
        'customization',
        'mock-exam',
        'error-bank',
        'knowledge-duel'
      ]) {
        final target =
            parseDeepLink('https://quiz-space.live/#/dashboard/$tab');
        expect(target?.kind, DeepLinkKind.tab, reason: tab);
        expect(target?.value, tab);
      }
    });
  });

  group('explore ordering', () {
    final now = DateTime.utc(2026, 12, 14, 12);
    final rows = [
      _quiz('a', 'أحياء الخلية',
          plays: 10,
          rating: 4.9,
          ratingsCount: 2,
          createdAt: '2026-12-01T10:00:00Z'),
      _quiz('b', 'بنية الذرة',
          plays: 50,
          rating: 3.0,
          ratingsCount: 9,
          createdAt: '2026-12-13T10:00:00Z'),
      _quiz('c', 'جغرافيا مصر',
          plays: 100,
          rating: 4.0,
          ratingsCount: 4,
          createdAt: '2026-12-02T10:00:00Z'),
    ];

    List<String> ids(ExploreSort sort,
            {ExploreSignals signals = const ExploreSignals()}) =>
        rankExploreQuizzes(rows, sort, signals: signals, now: now)
            .map((row) => row.quiz.id)
            .toList();

    test('newest / topRated / mostSolved / alpha match the web orders', () {
      expect(ids(ExploreSort.newest), ['b', 'c', 'a']);
      expect(ids(ExploreSort.topRated), ['a', 'c', 'b']);
      expect(ids(ExploreSort.mostSolved), ['c', 'b', 'a']);
      expect(ids(ExploreSort.alpha), ['a', 'b', 'c']);
    });

    test('alpha folds hamza and taa marbuta variants', () {
      expect(arabicSortKey('إحياء'), arabicSortKey('احياء'));
      expect(arabicSortKey('مدرسة'), arabicSortKey('مدرسه'));
      expect(arabicSortKey('الخلــية'), arabicSortKey('الخلية'));
    });

    test('forYou lifts a followed creator and sinks a completed quiz', () {
      final catalog = [
        _quiz('done', 'خلصته',
            plays: 500,
            creatorId: 'someone',
            createdAt: '2026-12-13T10:00:00Z'),
        _quiz('followed', 'من متابَع',
            plays: 1, creatorId: 'friend', createdAt: '2026-11-01T10:00:00Z'),
        _quiz('plain', 'عادي', plays: 30, createdAt: '2026-12-13T10:00:00Z'),
      ];
      final ranked = rankExploreQuizzes(
        catalog,
        ExploreSort.forYou,
        signals: const ExploreSignals(
          completedQuizIds: {'done'},
          followedCreatorIds: {'friend'},
        ),
        now: now,
      );
      expect(ranked.first.quiz.id, 'followed');
      expect(ranked.first.reasonLabel, 'من صانع تتابعه');
      expect(ranked.last.quiz.id, 'done');
    });

    test('top tags come from the catalog by frequency, capped', () {
      final catalog = [
        _quiz('1', 'واحد', tags: ['أحياء', 'امتحان']),
        _quiz('2', 'اتنين', tags: ['أحياء']),
        _quiz('3', 'تلاتة', tags: ['كيمياء', 'أحياء']),
      ];
      expect(exploreTopTags(catalog), ['أحياء', 'امتحان', 'كيمياء']);
      expect(exploreTopTags(catalog, cap: 1), ['أحياء']);
    });
  });

  group('recent searches', () {
    test('merge dedupes case-insensitively, newest first, capped', () {
      var recents = RecentSearchesStore.merge(const [], 'أحياء');
      recents = RecentSearchesStore.merge(recents, 'كيمياء');
      recents = RecentSearchesStore.merge(recents, 'أحياء');
      expect(recents, ['أحياء', 'كيمياء']);
      for (var i = 0; i < 12; i++) {
        recents = RecentSearchesStore.merge(recents, 'بحث $i');
      }
      expect(recents.length, RecentSearchesStore.cap);
      expect(recents.first, 'بحث 11');
      expect(RecentSearchesStore.merge(recents, '  '), recents);
    });
  });

  group('handle shape', () {
    test('the web alphabet, 3-24, @ stripped', () {
      expect(qsHandleShapeValid('@ahmed_dev'), isTrue);
      expect(qsHandleShapeValid('ab'), isFalse);
      expect(qsHandleShapeValid('Ahmed Dev'), isFalse);
      expect(qsHandleShapeValid('أحمد'), isFalse);
      expect(qsNormalizeHandle('@Ahmed_Dev '), 'ahmed_dev');
    });

    test('reserved platform words mirror the server list', () {
      expect(qsHandleReserved('admin'), isTrue);
      expect(qsHandleReserved('@Cosmo'), isTrue);
      expect(qsHandleReserved('ahmed_dev'), isFalse);
    });
  });

  group('models parse defensively', () {
    test('platform gate: admin bypasses both blocks', () {
      const member = PlatformGate(maintenanceMode: true, isSuspended: true);
      expect(member.maintenanceBlocks, isTrue);
      expect(member.suspensionBlocks, isTrue);
      const admin =
          PlatformGate(maintenanceMode: true, isSuspended: true, isAdmin: true);
      expect(admin.maintenanceBlocks, isFalse);
      expect(admin.suspensionBlocks, isFalse);
      expect(PlatformGate.fromMap(const {}).maintenanceBlocks, isFalse);
    });

    test('referral status keeps server numbers and builds the link', () {
      final status = ReferralStatus.fromMap(const {
        'code': 'ahmed_dev',
        'handle': 'ahmed_dev',
        'referrals_total': 3,
        'referrals_this_month': 2,
        'monthly_cap': 5,
        'points_each': 50,
        'already_referred': true,
        'referred_by_name': 'سارة',
      });
      expect(status.inviteLink, 'https://quiz-space.live/?ref=ahmed_dev');
      expect(status.referralsThisMonth, 2);
      expect(status.alreadyReferred, isTrue);
    });

    test('motivation sections survive a partial payload', () {
      final motivation = MotivationStatus.fromMap(const {
        'streak': {'current_streak': 6, 'checked_in_today': true},
        'brain_challenge': {'question': 'كم ساعة في اليوم؟'},
        'happy_hour': {'is_happy_hour': true, 'multiplier': 2.0},
      });
      expect(motivation.streak.currentStreak, 6);
      expect(motivation.brain.question, contains('ساعة'));
      expect(motivation.happyHour.isHappyHour, isTrue);
      expect(motivation.happyHour.startHour, 0); // absent reads empty
    });

    test('season board: no season reads as no season', () {
      expect(SeasonBoard.fromMap(const {'season': null}).hasSeason, isFalse);
      final board = SeasonBoard.fromMap(const {
        'season': {'id': 's1', 'name_ar': 'موسم الشتاء', 'members_count': 2},
        'entries': [
          {'rank': 1, 'user_id': 'u1', 'name': 'أحمد', 'total_score': 90},
        ],
        'enrolled': true,
        'my_rank': 1,
      });
      expect(board.name, 'موسم الشتاء');
      expect(board.entries.single.totalScore, 90);
      expect(board.enrolled, isTrue);
    });

    test('site-relative preset paths resolve to the site origin', () {
      expect(qsAbsoluteAssetUrl('/covers/profile-cover-1.webp'),
          'https://quiz-space.live/covers/profile-cover-1.webp');
      expect(qsAbsoluteAssetUrl('https://example.com/a.png'),
          'https://example.com/a.png');
      expect(qsAbsoluteAssetUrl(''), '');
    });
  });

  group('preset catalogs match the web lists', () {
    test('23 avatar presets, 8 of them SVG, all site paths', () {
      expect(qsAvatarPresets.length, 23);
      expect(qsAvatarPresets.where((preset) => preset.isSvg).length, 8);
      for (final preset in qsAvatarPresets) {
        expect(preset.path, startsWith('clean-assets-replacement/'));
        expect(preset.url, startsWith('https://quiz-space.live/'));
      }
    });

    test('14 cover presets under covers/', () {
      expect(qsCoverPresets.length, 14);
      for (final preset in qsCoverPresets) {
        expect(preset.path, startsWith('covers/profile-cover-'));
      }
    });
  });

  group('level roadmap thresholds are the web ones', () {
    test('level 1 at 0, level 2 at 100, level 100 at a million', () {
      expect(LevelRoadmap.thresholds[1], 0);
      expect(LevelRoadmap.thresholds[2], 100);
      expect(LevelRoadmap.thresholds[100], 1000000);
      expect(LevelRoadmap.levelForXp(0), 1);
      expect(LevelRoadmap.levelForXp(99), 1);
      expect(LevelRoadmap.levelForXp(100), 2);
      expect(LevelRoadmap.levelForXp(1000000), 100);
      expect(LevelRoadmap.divisionTitle(1), 'مستكشف صاعد');
      expect(LevelRoadmap.divisionTitle(100), 'أسطورة الفضاء الأعظم');
    });
  });

  group('challenge share text', () {
    test('challenge result carries the challenge link back', () {
      final text = resultShareText(
        quizTitle: 'أحياء الخلية',
        score: 8,
        total: 10,
        pendingEssay: false,
        quizId: 'q1',
        challenge: true,
      );
      expect(text, contains('قبلت التحدي'));
      expect(text, contains('challenge=true'));
      expect(quizChallengeUrl('q 1'),
          'https://quiz-space.live/?quiz=q+1&challenge=true');
    });

    test('plain result keeps its old wording, plus the plain link', () {
      final text = resultShareText(
        quizTitle: 'أحياء الخلية',
        score: 8,
        total: 10,
        pendingEssay: false,
        quizId: 'q1',
      );
      expect(text, contains('جرّبه وقولّي جبت كام'));
      expect(text, isNot(contains('challenge=true')));
    });
  });
}
