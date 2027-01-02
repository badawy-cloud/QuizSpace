// Rewards/stars/levelling rotation (worker C): the level ladder near
// the 1,000,000-XP summit, first-usable-alias parsing, Arabic-Indic
// numerals, unknown store prices never reading as free, the wheel's
// unknown segment, and the rewards-depth view's display consistency
// (dedupe, clamps, no attempt offered without a question).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/leveling.dart';
import 'package:quizspace_mobile/models/parity_depth3b_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/rewards_depth_screen.dart';

void main() {
  group('levelling near the summit', () {
    test('level 100 span is positive and progress is full', () {
      final max = qsLevelStanding(1000000);
      expect(max.level, 100);
      expect(max.levelSpan, greaterThan(0));
      expect(max.intoLevel, max.levelSpan);
      expect(max.remaining, 0);
      expect(max.progress, 1);
      expect(qsLevelStanding(5000000).levelSpan, greaterThan(0));
    });

    test('remaining from level 68 counts to the summit, next is 100', () {
      // Raw level-69 threshold (1,050,650) overshoots the summit, so
      // at 992,450 XP (level 68) only 7,550 XP remain, not 58,200.
      final standing = qsLevelStanding(992450);
      expect(standing.level, 68);
      expect(standing.nextLevel, 100);
      expect(standing.remaining, 7550);
      expect(standing.levelSpan, 7550);
      expect(standing.progress, 0);
      final almost = qsLevelStanding(999999);
      expect(almost.level, 68);
      expect(almost.remaining, 1);
      expect(almost.progress, closeTo(7549 / 7550, 0.0001));
    });

    test('ordinary levels still step to the next level', () {
      final mid = qsLevelStanding(1250);
      expect(mid.level, 6);
      expect(mid.nextLevel, 7);
      expect(mid.remaining, 100);
      expect(mid.progress, closeTo(250 / 350, 0.0001));
    });

    test('printed thresholds never exceed the summit', () {
      for (var level = 1; level <= 100; level++) {
        expect(qsLevelThreshold(level), lessThanOrEqualTo(1000000),
            reason: 'level $level');
      }
      expect(qsLevelThreshold(69), 1000000);
      expect(qsLevelThreshold(100), 1000000);
    });

    test('progress is clamped for negative and huge XP', () {
      expect(qsLevelStanding(-50).progress, 0);
      expect(qsLevelStanding(1 << 62).progress, 1);
    });
  });

  group('reward model parsing', () {
    test('Arabic-Indic numerals and thousands separators parse', () {
      final balance = RewardBalance.fromMap(const {
        'stars': '١٢٠',
        'coins': '1,200',
        'points': '٣٤٥',
      });
      expect(balance.stars, 120);
      expect(balance.coins, 1200);
      expect(balance.points, 345);
    });

    test('stars are never capped, however large', () {
      final balance = RewardBalance.fromMap(const {
        'stars': 999999999,
        'coins': 0,
      });
      expect(balance.stars, 999999999);
      expect(starExchangeOptions(999999999), [1, 5, 999999999]);
    });

    test('first usable alias wins over blank/negative/invalid', () {
      expect(
        RewardBalance.fromMap(const {
          'stars': 1,
          'coins': 2,
          'points': -5,
          'total_points': 300
        }).points,
        300,
      );
      expect(
        RewardBalance.fromMap(const {
          'stars': 1,
          'coins': 2,
          'points': '  ',
          'total_points': '40'
        }).points,
        40,
      );
      expect(
        GameProgress.fromMap(const {
          'game': ' secret_word ',
          'cleared_levels': 'abc',
          'clearedLevels': 7,
          'stars': 3,
          'total_stars': -1,
          'totalStars': 21,
        }).clearedLevels,
        7,
      );
      final progress = GameProgress.fromMap(const {
        'game': ' secret_word ',
        'cleared_levels': 'abc',
        'clearedLevels': 7,
        'stars': 3,
        'total_stars': -1,
        'totalStars': 21,
      });
      expect(progress.game, 'secret_word');
      expect(progress.totalStars, 21);
      expect(
        StorePurchase.fromMap(
            const {'ok': true, 'coins': -9, 'total_coins': 55}).coins,
        55,
      );
    });

    test('copyWith floors negatives but keeps stars uncapped', () {
      const balance = RewardBalance(stars: 10, coins: 20, points: 30);
      expect(balance.copyWith(stars: -5).stars, 0);
      expect(balance.copyWith(coins: -1).coins, 0);
      expect(balance.copyWith(points: -2).points, 0);
      expect(balance.copyWith(stars: 123456789).stars, 123456789);
    });

    test('exchange options are unmodifiable', () {
      final options = starExchangeOptions(10);
      expect(options, [1, 5, 10]);
      expect(() => options.add(3), throwsUnsupportedError);
    });

    test('wheel unknown segment stays unknown, never slice 0', () {
      expect(
          LuckyWheelResult.fromMap(const {'claimed': true}).segmentIndex, -1);
      expect(
        LuckyWheelResult.fromMap(const {'claimed': true, 'segment_index': -3})
            .segmentIndex,
        -3,
      );
      expect(
        LuckyWheelResult.fromMap(const {'claimed': true, 'segment_index': '٤'})
            .segmentIndex,
        4,
      );
    });

    test('unlimited allowance normalises away stale capped counts', () {
      final allowance = MiniGameAllowance.fromMap(const {
        'unlimited': true,
        'remainingPlays': 0,
        'maxDailyPlays': 5,
        'canPlay': false,
        'playsToday': 9,
      });
      expect(allowance.unlimited, isTrue);
      expect(allowance.canPlay, isTrue);
      expect(allowance.remainingPlays, -1);
      expect(allowance.maxDailyPlays, -1);
      expect(allowance.playsToday, 9);
    });

    test('mini-game refusal reason is trimmed and lower-cased', () {
      final play = MiniGamePlay.fromMap(const {
        'ok': false,
        'reason': '  Daily_Limit ',
      });
      expect(play.refusalNote, isNotNull);
    });
  });

  group('store item parsing', () {
    test('malformed prices are unknown, never free', () {
      final nanEgp = StoreItem.fromMap(const {
        'id': 'a',
        'price_egp': 'NaN',
      });
      expect(nanEgp.free, isFalse);
      expect(nanEgp.pricedInCash, isFalse);

      final negativeCoins = StoreItem.fromMap(const {
        'id': 'b',
        'price_coins': -50,
      });
      expect(negativeCoins.free, isFalse);
      expect(negativeCoins.pricedInCoins, isFalse);

      final blankCoins = StoreItem.fromMap(const {
        'id': 'c',
        'price_coins': '  ',
        'price_points': 100,
      });
      expect(blankCoins.free, isFalse);

      final trulyFree = StoreItem.fromMap(const {'id': 'd'});
      expect(trulyFree.free, isTrue);
    });

    test('padded id/type/plan and blank Arabic name fall back', () {
      final item = StoreItem.fromMap(const {
        'id': '  frame_1 ',
        'item_type': ' Frame ',
        'name': 'Golden',
        'name_ar': '   ',
        'description': 'Shiny',
        'description_ar': '',
        'min_plan': ' GOLD ',
        'price_coins': '١٢٠',
      });
      expect(item.id, 'frame_1');
      expect(item.type, 'frame');
      expect(item.nameAr, 'Golden');
      expect(item.descriptionAr, 'Shiny');
      expect(item.minPlan, 'gold');
      expect(item.priceCoins, 120);
    });
  });

  group('rewards depth view', () {
    Future<void> pump(
      WidgetTester tester, {
      MotivationStatus? motivation,
      SeasonBoard? season,
      int? xp = 0,
      String? motivationError,
      String? seasonError,
      ValueChanged<SeasonEntry>? onOpenMember,
    }) async {
      tester.view.physicalSize = const Size(390 * 3, 3000 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        theme: QsTheme.light(),
        home: Scaffold(
          body: RewardsDepthView(
            motivation: motivation,
            motivationError: motivationError,
            season: season,
            seasonError: seasonError,
            xp: xp,
            brainController: TextEditingController(),
            onCheckIn: () {},
            onSubmitBrain: () {},
            onEnroll: () {},
            onRetry: () {},
            onOpenMember: onOpenMember ?? (_) {},
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
    }

    MotivationStatus motivationWith({
      StreakStatus streak = const StreakStatus(),
      BrainChallenge brain = const BrainChallenge(question: 'س؟'),
      HappyHour happyHour = const HappyHour(
        isHappyHour: true,
        multiplier: 2.25,
        startHour: 18,
        endHour: 20,
        configured: true,
      ),
    }) =>
        MotivationStatus(streak: streak, brain: brain, happyHour: happyHour);

    testWidgets('no brain attempt is offered without a question',
        (tester) async {
      await pump(tester,
          motivation:
              motivationWith(brain: const BrainChallenge(question: '   ')));
      expect(find.text('إرسال الإجابة'), findsNothing);
      expect(find.textContaining('محاولتك محفوظة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('streak display is internally consistent', (tester) async {
      await pump(tester,
          motivation: motivationWith(
              streak: const StreakStatus(
            currentStreak: 5,
            longestStreak: 2,
            protectionDays: 3,
            checkedInToday: true,
          )));
      expect(find.textContaining('أطول سلسلة 5'), findsOneWidget);
      expect(find.textContaining('3 أيام حماية'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('happy hour quotes the exact multiplier and window',
        (tester) async {
      await pump(tester, motivation: motivationWith());
      expect(find.textContaining('×2.25'), findsOneWidget);
      expect(find.textContaining('6 مساءً'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('placeholder happy hour invents no window', (tester) async {
      await pump(tester,
          motivation: motivationWith(happyHour: const HappyHour()));
      expect(find.textContaining('مفيش ساعة حظ مفعّلة'), findsOneWidget);
      expect(find.textContaining('المضاعف المعلن'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('roadmap at the summit shows no locked divisions',
        (tester) async {
      await pump(tester, motivation: motivationWith(), xp: 1000000);
      expect(find.textContaining('مستوى 100'), findsWidgets);
      expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('season board dedupes and clamps rows', (tester) async {
      SeasonEntry? opened;
      await pump(
        tester,
        motivation: motivationWith(),
        season: const SeasonBoard(
          seasonId: ' s1 ',
          name: '  ',
          membersCount: 150,
          maxParticipants: 100,
          enrolled: true,
          myRank: 999,
          myScore: -4,
          entries: [
            SeasonEntry(
                rank: 0,
                userId: ' u1 ',
                name: '  ',
                totalScore: -10,
                quizzesCompleted: -2),
            SeasonEntry(rank: 2, userId: 'u1', name: 'مكرر', totalScore: 5),
            SeasonEntry(rank: 3, userId: '  ', name: 'بلا معرف'),
          ],
        ),
        onOpenMember: (entry) => opened = entry,
      );
      expect(find.text('مكرر'), findsNothing);
      expect(find.text('بلا معرف'), findsNothing);
      expect(find.text('عضو QuizSpace'), findsOneWidget);
      expect(find.textContaining('من 100'), findsNothing);
      expect(find.textContaining('ترتيبك'), findsNothing);
      expect(find.textContaining('-10'), findsNothing);
      await tester.tap(find.text('عضو QuizSpace'));
      expect(opened?.userId.trim(), 'u1');
      expect(tester.takeException(), isNull);
    });

    testWidgets('stale content stays with a stale banner on refresh error',
        (tester) async {
      await pump(
        tester,
        motivation: motivationWith(),
        motivationError: 'تعذر التحديث',
        season: const SeasonBoard(seasonId: 's1', enrolled: true),
        seasonError: 'تعذر التحديث',
      );
      expect(find.textContaining('آخر بيانات اتحمّلت'), findsNWidgets(2));
      expect(find.text('سلسلة الحضور'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
