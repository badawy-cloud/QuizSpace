// Home rotation 1325, second pass: discover + guest landing guards.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';
import 'package:quizspace_mobile/screens/guest_landing_screen.dart';

QuizModel quiz(String id, {List<String> tags = const []}) =>
    QuizModel(id: id, title: 'اختبار $id', tags: tags);

void main() {
  group('dedupeDiscoverQuizzes', () {
    test('drops id-less rows and later duplicates, keeps first', () {
      final rows = dedupeDiscoverQuizzes(
          [quiz('a'), quiz(''), quiz('  '), quiz('a'), quiz('b')]);
      expect(rows.map((q) => q.id), ['a', 'b']);
    });

    test('mergeDiscoverPage dedupes against the page and within it', () {
      final merged =
          mergeDiscoverPage([quiz('a'), quiz('b')], [quiz('b'), quiz('c'), quiz('c')]);
      expect(merged.map((q) => q.id), ['a', 'b', 'c']);
    });
  });

  group('quizMatchesDiscoverTag', () {
    test('a padded tag still matches its trimmed chip', () {
      expect(quizMatchesDiscoverTag(quiz('a', tags: [' علوم ']), 'علوم'),
          isTrue);
      expect(quizMatchesDiscoverTag(quiz('a', tags: ['تاريخ']), 'علوم'),
          isFalse);
      expect(quizMatchesDiscoverTag(quiz('a'), 'علوم'), isFalse);
    });
  });

  group('normalizeDiscoverFilter', () {
    test('blank and the all-label itself mean no filter', () {
      expect(normalizeDiscoverFilter('', 'الكل'), 'الكل');
      expect(normalizeDiscoverFilter('   ', 'الكل'), 'الكل');
      expect(normalizeDiscoverFilter(' الكل ', 'الكل'), 'الكل');
      expect(normalizeDiscoverFilter(' علوم ', 'الكل'), 'علوم');
    });
  });

  group('discoverSameAccount', () {
    test('only a non-empty uid that is still current adopts an answer', () {
      expect(discoverSameAccount('u1', 'u1'), isTrue);
      expect(discoverSameAccount('u1', 'u2'), isFalse);
      expect(discoverSameAccount('', ''), isFalse);
      expect(discoverSameAccount('', 'u1'), isFalse);
      expect(discoverSameAccount('u1', ''), isFalse);
    });
  });

  group('discoverCountLabel', () {
    test('Arabic number agreement', () {
      expect(discoverCountLabel(0), '');
      expect(discoverCountLabel(-3), '');
      expect(discoverCountLabel(1), 'اختبار واحد قدامك');
      expect(discoverCountLabel(2), 'اختبارين قدامك');
      expect(discoverCountLabel(5), contains('اختبارات قدامك'));
      expect(discoverCountLabel(20), contains('اختبار قدامك'));
      expect(discoverCountLabel(20), isNot(contains('اختبارات')));
    });
  });

  group('discoverEmptyCopy', () {
    test('an empty bank is not blamed on the search', () {
      final bank = discoverEmptyCopy(hasSearch: false, hasFilters: false);
      expect(bank.title, 'لسه مفيش اختبارات عامة');
      final search = discoverEmptyCopy(hasSearch: true, hasFilters: false);
      expect(search.title, 'مفيش اختبارات مطابقة');
      expect(search.body, contains('كلمة بحث'));
      final filtered = discoverEmptyCopy(hasSearch: false, hasFilters: true);
      expect(filtered.body, contains('فلتر'));
    });
  });

  group('guestDoubleTapBlocked', () {
    test('second tap inside the window is blocked, later one is not', () {
      final t0 = DateTime(2027, 1, 2, 13, 25);
      expect(guestDoubleTapBlocked(null, t0), isFalse);
      expect(
          guestDoubleTapBlocked(
              t0, t0.add(const Duration(milliseconds: 200))),
          isTrue);
      expect(
          guestDoubleTapBlocked(
              t0, t0.add(const Duration(milliseconds: 600))),
          isFalse);
      expect(guestDoubleTapBlocked(t0, t0.add(const Duration(seconds: 2))),
          isFalse);
    });
  });

  testWidgets('guest sign-in door fires once on a double tap',
      (tester) async {
    var signIns = 0;
    await tester.pumpWidget(MaterialApp(
      home: GuestLandingScreen(onSignIn: () => signIns++),
    ));
    await tester.pump(const Duration(milliseconds: 900));
    final button = find.text('إنشاء حساب مجاني أو تسجيل الدخول');
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    expect(signIns, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest legal door fires once on a double tap', (tester) async {
    var opens = 0;
    await tester.pumpWidget(MaterialApp(
      home: GuestLandingScreen(
        onSignIn: () {},
        onOpenLegal: (_) => opens++,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 900));
    final door = find.textContaining('شروط استخدام');
    await tester.scrollUntilVisible(door, 200);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(door);
    await tester.tap(door);
    await tester.pump();
    expect(opens, 1);
    expect(tester.takeException(), isNull);
  });
}
