// Home/dashboard rotation 06:55 (a): malformed server rows kept out of
// the dashboard numbers, blank-id quizzes dropped, coupon/offer
// display guards, the per-target double-tap gate, and a search with
// no server door wired saying so instead of searching forever.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';

QuizModel _quiz(
  String id, {
  String title = 'اختبار',
  String category = 'علوم',
  int totalPlays = 0,
  double averageRating = 0,
  int ratingsCount = 0,
  int questionsCount = 0,
}) =>
    QuizModel(
      id: id,
      title: title,
      category: category,
      totalPlays: totalPlays,
      averageRating: averageRating,
      ratingsCount: ratingsCount,
      questionsCount: questionsCount,
    );

ProfileModel _profile(List<QuizModel> quizzes) => ProfileModel(
      id: 'me',
      name: 'يوسف',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: false,
      isFounder: false,
      xp: -5,
      createdQuizzes: quizzes,
      completions: const [],
    );

void main() {
  group('homeDedupeQuizzesById', () {
    test('drops blank ids and keeps the first copy of a duplicate', () {
      final rows = homeDedupeQuizzesById([
        _quiz(''),
        _quiz('   '),
        _quiz('a', title: 'الأول'),
        _quiz('a', title: 'المكرر'),
        _quiz('b'),
      ]);
      expect(rows.map((q) => q.id), ['a', 'b']);
      expect(rows.first.title, 'الأول');
    });
  });

  group('homeDashboardStats', () {
    test('negative counts do not subtract from other quizzes', () {
      final stats = homeDashboardStats([
        _quiz('a', totalPlays: 10, questionsCount: 4),
        _quiz('b', totalPlays: -7, questionsCount: -3),
      ]);
      expect(stats.totalPlays, 10);
      expect(stats.totalQuestions, 4);
    });

    test('non-finite and over-scale ratings cannot poison the average',
        () {
      final stats = homeDashboardStats([
        _quiz('a', averageRating: double.infinity, ratingsCount: 3),
        _quiz('b', averageRating: double.nan, ratingsCount: 5),
        _quiz('c', averageRating: 4, ratingsCount: 1),
      ]);
      // Non-finite rows are ignored entirely (not read as 5 stars);
      // only the real 4-star row stands, finite for toStringAsFixed.
      expect(stats.averageRating, closeTo(4.0, 0.001));
      expect(stats.averageRating.isFinite, isTrue);
      // A finite over-scale row clamps to the 5-star top instead of
      // inflating the average past the scale.
      final overScale = homeDashboardStats([
        _quiz('a', averageRating: 9, ratingsCount: 1),
        _quiz('b', averageRating: 3, ratingsCount: 1),
      ]);
      expect(overScale.averageRating, closeTo(4.0, 0.001));
    });

    test('weighted rating still outweighs a lone 5-star', () {
      final stats = homeDashboardStats([
        _quiz('a', averageRating: 5, ratingsCount: 1),
        _quiz('b', averageRating: 3, ratingsCount: 50),
      ]);
      expect(stats.averageRating, closeTo(155 / 51, 0.001));
    });

    test('no ratings at all reads as no rating, not a crash', () {
      final stats = homeDashboardStats([_quiz('a'), _quiz('b')]);
      expect(stats.averageRating, 0);
    });

    test('continue rail order is deterministic when plays tie', () {
      final stats = homeDashboardStats([
        _quiz('z', title: 'ب', totalPlays: 5),
        _quiz('a', title: 'أ', totalPlays: 5),
        _quiz('m', title: 'ج', totalPlays: 9),
      ]);
      expect(stats.continueQuizzes.map((q) => q.id), ['m', 'a', 'z']);
    });

    test('categories are trimmed and deduplicated behind «الكل»', () {
      final stats = homeDashboardStats([
        _quiz('a', category: ' علوم '),
        _quiz('b', category: 'علوم'),
        _quiz('c', category: '  '),
      ]);
      expect(stats.categories, ['الكل', 'علوم']);
    });
  });

  group('homeCouponIsDisplayable', () {
    final now = DateTime(2027, 1, 2, 7);

    test('a live coupon shows', () {
      expect(
        homeCouponIsDisplayable(
          ActiveCoupon(
              code: 'SAVE10',
              percent: 10,
              validTo: now.add(const Duration(days: 1))),
          now,
        ),
        isTrue,
      );
    });

    test('expired, blank-code and out-of-range percents do not', () {
      expect(
        homeCouponIsDisplayable(
          ActiveCoupon(
              code: 'OLD',
              percent: 10,
              validTo: now.subtract(const Duration(minutes: 1))),
          now,
        ),
        isFalse,
      );
      expect(
        homeCouponIsDisplayable(
            const ActiveCoupon(code: '  ', percent: 10), now),
        isFalse,
      );
      expect(
        homeCouponIsDisplayable(
            const ActiveCoupon(code: 'X', percent: 0), now),
        isFalse,
      );
      expect(
        homeCouponIsDisplayable(
            const ActiveCoupon(code: 'X', percent: 150), now),
        isFalse,
      );
    });
  });

  group('homeOfferDiscountPercent', () {
    BillingOffer offer({bool hasCoupon = true, int? percent = 20}) =>
        BillingOffer(
          id: 'o1',
          slug: 'offer',
          title: 'عرض',
          body: '',
          hasCoupon: hasCoupon,
          discountPercent: percent,
        );

    test('a real percent passes, malformed ones claim nothing', () {
      expect(homeOfferDiscountPercent(offer()), 20);
      expect(homeOfferDiscountPercent(offer(percent: -5)), isNull);
      expect(homeOfferDiscountPercent(offer(percent: 150)), isNull);
      expect(homeOfferDiscountPercent(offer(percent: null)), isNull);
      expect(homeOfferDiscountPercent(offer(hasCoupon: false)), isNull);
    });
  });

  group('HomeActionGate', () {
    test('same door inside the window is one tap, another door is not',
        () {
      final gate = HomeActionGate();
      final t0 = DateTime(2027, 1, 2, 7);
      expect(gate.claim('open:a', t0), isTrue);
      expect(
          gate.claim('open:a', t0.add(const Duration(milliseconds: 100))),
          isFalse);
      // A different door right after must not be swallowed.
      expect(
          gate.claim('create', t0.add(const Duration(milliseconds: 100))),
          isTrue);
      expect(
          gate.claim('open:b', t0.add(const Duration(milliseconds: 100))),
          isTrue);
      // After the window the same door answers again.
      expect(
          gate.claim('open:a', t0.add(const Duration(milliseconds: 500))),
          isTrue);
    });
  });

  testWidgets('search with no server door wired reports, not spins',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(
        body: HomeDashboardView(
          profile: _profile([_quiz('mine', title: 'اختباري')]),
          onRefresh: () async {},
          onShowTakers: (_) {},
          // onSearch deliberately not wired.
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('بحث سريع'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'فيزياء');
    // Debounce (350ms) fires and the missing door is reported.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('بندوّر على السيرفر…'), findsNothing);
    expect(
        find.text('مش قادرين ندوّر على السيرفر دلوقتي. جرّب تاني.'),
        findsOneWidget);
  });
}
