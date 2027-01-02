// Home/dashboard rotation 13:25 (a), second pass: coupon validity
// window (inactive / not-yet-started), offer rows with no slug,
// seen-offer list hygiene, taker attempt counts, the stale banner's
// words after a failed refresh, the double-tap gate under a clock
// set backwards, trimmed-id dedupe, a vanished category after a
// profile refresh, and a search error state that can retry.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';

QuizModel _quiz(String id,
        {String title = 'اختبار', String category = 'علوم'}) =>
    QuizModel(id: id, title: title, category: category);

ProfileModel _profile(List<QuizModel> quizzes) => ProfileModel(
      id: 'me',
      name: 'يوسف',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: false,
      isFounder: false,
      xp: 0,
      createdQuizzes: quizzes,
      completions: const [],
    );

BillingOffer _offer(String id,
        {String slug = 'offer', String title = 'عرض', String body = ''}) =>
    BillingOffer(id: id, slug: slug, title: title, body: body);

void main() {
  group('homeCouponIsDisplayable', () {
    final now = DateTime(2027, 1, 2, 12);
    ActiveCoupon coupon(
            {bool active = true, DateTime? validFrom, DateTime? validTo}) =>
        ActiveCoupon(
            code: 'SAVE10',
            percent: 10,
            active: active,
            validFrom: validFrom,
            validTo: validTo);

    test('an inactive coupon is never advertised', () {
      expect(homeCouponIsDisplayable(coupon(active: false), now), isFalse);
    });

    test('a coupon that has not started yet is not advertised early', () {
      expect(
          homeCouponIsDisplayable(
              coupon(validFrom: now.add(const Duration(hours: 1))), now),
          isFalse);
    });

    test('a coupon inside its window still shows', () {
      expect(
          homeCouponIsDisplayable(
              coupon(
                  validFrom: now.subtract(const Duration(hours: 1)),
                  validTo: now.add(const Duration(hours: 1))),
              now),
          isTrue);
    });
  });

  group('homeFreshOffers', () {
    test('drops blank-slug, blank-id, wordless and seen rows', () {
      final fresh = homeFreshOffers([
        _offer('no-slug', slug: '  '),
        _offer(''),
        _offer('wordless', title: ' ', body: ''),
        _offer('seen'),
        _offer('good'),
        _offer('body-only', title: '', body: 'خصم كبير'),
      ], const [
        'seen'
      ]);
      expect(fresh.map((o) => o.id), ['good', 'body-only']);
    });
  });

  group('homeTrimSeenOffers', () {
    test('drops blanks and repeats, keeping the newest position', () {
      expect(homeTrimSeenOffers(['a', '', 'b', 'a', '  ']), ['b', 'a']);
    });

    test('repeats cannot fill the cap and push real ids out', () {
      final seen = [
        for (var i = 0; i < 90; i++) 'same',
        for (var i = 0; i < 20; i++) 'offer-$i',
      ];
      final trimmed = homeTrimSeenOffers(seen);
      expect(trimmed.length, 21);
      expect(trimmed.first, 'same');
      expect(trimmed.last, 'offer-19');
    });

    test('keeps only the newest 100 unique ids', () {
      final trimmed =
          homeTrimSeenOffers([for (var i = 0; i < 130; i++) 'offer-$i']);
      expect(trimmed.length, 100);
      expect(trimmed.first, 'offer-30');
      expect(trimmed.last, 'offer-129');
    });
  });

  group('homeTakerAttempts', () {
    test('a listed taker attempted at least once', () {
      expect(homeTakerAttempts(0), 1);
      expect(homeTakerAttempts(-3), 1);
      expect(homeTakerAttempts(4), 4);
    });
  });

  group('homeStaleBannerText', () {
    test('only claims updating while a read is running', () {
      expect(homeStaleBannerText(refreshFailed: false),
          contains('بنحدّث بياناتك'));
      expect(homeStaleBannerText(refreshFailed: true),
          isNot(contains('بنحدّث بياناتك…')));
      expect(homeStaleBannerText(refreshFailed: true),
          contains('آخر نسخة محفوظة'));
    });
  });

  group('HomeActionGate', () {
    test('a clock set backwards does not shut the door', () {
      final gate = HomeActionGate();
      final noon = DateTime(2027, 1, 2, 12);
      expect(gate.claim('create', noon), isTrue);
      // Same door inside the window is still one tap landing twice.
      expect(gate.claim('create', noon.add(const Duration(milliseconds: 100))),
          isFalse);
      // The device clock jumps back an hour: the next tap is a new
      // intention, not a double tap from the future.
      expect(gate.claim('create', noon.subtract(const Duration(hours: 1))),
          isTrue);
    });
  });

  group('homeDedupeQuizzesById', () {
    test('ids differing only by padding are one quiz', () {
      final rows = homeDedupeQuizzesById([
        _quiz(' abc', title: 'الأول'),
        _quiz('abc', title: 'المكرر'),
        _quiz('abd'),
      ]);
      expect(rows.map((q) => q.id.trim()), ['abc', 'abd']);
      expect(rows.first.title, 'الأول');
    });
  });

  group('HomeDashboardView refresh behaviour', () {
    Future<void> pumpDashboard(
      WidgetTester tester,
      ProfileModel profile, {
      Future<List<QuizModel>> Function(
              {required String search, required String category})?
          onSearch,
    }) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: QsTheme.light(),
        home: Scaffold(
          body: HomeDashboardView(
            profile: profile,
            onRefresh: () async {},
            onShowTakers: (_) {},
            onSearch: onSearch,
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 800));
    }

    testWidgets('a failed search offers a retry that asks again',
        (tester) async {
      var calls = 0;
      await pumpDashboard(
        tester,
        _profile([_quiz('mine', title: 'اختباري')]),
        onSearch: ({required search, required category}) async {
          calls++;
          if (calls == 1) throw Exception('offline');
          return [_quiz('found', title: 'نتيجة البحث')];
        },
      );
      await tester.tap(find.text('بحث سريع'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField), 'فيزياء');
      // Debounce, then the failing read.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 1);
      expect(find.text('البحث مكملش'), findsOneWidget);
      await tester.tap(find.text('حاول تاني'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(calls, 2);
      expect(find.text('نتيجة البحث'), findsWidgets);
    });

    testWidgets(
        'a category the refreshed profile no longer carries '
        'falls back to الكل', (tester) async {
      final searchedCategories = <String>[];
      Future<List<QuizModel>> search(
          {required String search, required String category}) async {
        searchedCategories.add(category);
        return const [];
      }

      await pumpDashboard(
        tester,
        _profile([_quiz('mine', title: 'اختبار العلوم')]),
        onSearch: search,
      );
      await tester.tap(find.descendant(
          of: find.byType(QsFilterChips), matching: find.text('علوم')));
      await tester.pump(const Duration(milliseconds: 500));
      expect(searchedCategories, ['علوم']);

      // Same member, refreshed profile: the science quiz is gone and
      // only a maths quiz remains. The page must not stay filtered
      // by a category with no chip to unselect.
      await pumpDashboard(
        tester,
        _profile(
            [_quiz('other', title: 'اختبار الرياضيات', category: 'رياضيات')]),
        onSearch: search,
      );
      expect(find.text('اختبار الرياضيات'), findsWidgets);
      expect(find.text('مفيش نتائج للبحث ده'), findsNothing);
    });
  });
}
