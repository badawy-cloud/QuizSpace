// Home/dashboard rotation 19:25, slice A (home + categories), third
// pass: padded-id offer/coupon hygiene, honest search errors, Arabic
// count agreement, Latin keyword word-boundaries in track matching,
// category/tags feeding the tracks, unknown-track crash, trimmed-id
// dedupe across category pages, and count labels that admit paging.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/billing_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/categories_screen.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';

QuizModel _quiz(String id, String title,
        {String description = '',
        String category = 'عام',
        List<String> tags = const []}) =>
    QuizModel(
        id: id,
        title: title,
        description: description,
        category: category,
        tags: tags);

BillingOffer _offer(String id, {String slug = 'offer'}) =>
    BillingOffer(id: id, slug: slug, title: 'عرض', body: '');

/// The app's Arabic fonts, so text measures as it does on the phone
/// instead of the test fallback face (which overflows rows the real
/// font fits).
Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
}

void main() {
  setUpAll(_loadFonts);
  group('homeFreshOffers padded ids', () {
    test('a seen id stored padded still suppresses the offer', () {
      expect(homeFreshOffers([_offer('abc')], const [' abc ']), isEmpty);
    });

    test('a padded offer id is suppressed by the plain seen id', () {
      expect(homeFreshOffers([_offer(' abc')], const ['abc']), isEmpty);
    });

    test('a duplicated server row raises the offer once', () {
      final fresh = homeFreshOffers(
          [_offer('abc'), _offer(' abc '), _offer('def')], const []);
      expect(fresh.map((o) => o.id.trim()), ['abc', 'def']);
    });
  });

  group('homeTrimSeenOffers', () {
    test('padded and plain copies are one trimmed entry', () {
      expect(homeTrimSeenOffers(const [' abc', 'def', 'abc ']),
          ['def', 'abc']);
    });
  });

  group('homeCouponWithTrimmedCode', () {
    test('the code billing receives carries no padding', () {
      const coupon = ActiveCoupon(code: ' SAVE10 ', percent: 10);
      final trimmed = homeCouponWithTrimmedCode(coupon);
      expect(trimmed.code, 'SAVE10');
      expect(trimmed.percent, 10);
      expect(homeCouponIsDisplayable(trimmed, DateTime(2027, 1, 2)), isTrue);
    });
  });

  group('homeSearchErrorText', () {
    test('the server reason is named, not a generic network line', () {
      expect(
          homeSearchErrorText(
              const MobileSessionException('جلستك انتهت. سجّل دخولك تاني.')),
          'جلستك انتهت. سجّل دخولك تاني.');
    });

    test('a blank server message falls back to the retry line', () {
      expect(homeSearchErrorText(const MobileSessionException('  ')),
          contains('جرّب تاني'));
    });

    test('an unknown error gets the retry line', () {
      expect(homeSearchErrorText(StateError('boom')), contains('جرّب تاني'));
    });
  });

  group('homeCountPhrase', () {
    String attempts(int n) => homeCountPhrase(n,
        one: 'محاولة واحدة', two: 'محاولتين', few: 'محاولات', many: 'محاولة');

    test('one and two carry no numeral', () {
      expect(attempts(1), 'محاولة واحدة');
      expect(attempts(2), 'محاولتين');
    });

    test('3-10 take the plural, 11+ the singular', () {
      expect(attempts(3), '3 محاولات');
      expect(attempts(10), '10 محاولات');
      expect(attempts(11), '11 محاولة');
      expect(attempts(0), '0 محاولة');
    });

    test('a negative count never prints below zero', () {
      expect(attempts(-4), '0 محاولة');
    });
  });

  group('quizzesByTrack keyword matching', () {
    test('Latin keywords inside other words do not claim a track', () {
      final byTrack = quizzesByTrack([
        _quiz('1', 'Daily English and email basics'),
        _quiz('2', 'Workspace organisation'),
        _quiz('3', 'Software updates and candidates'),
        _quiz('4', 'Agriculture in Egypt'),
      ]);
      expect(byTrack['ai'], isEmpty);
      expect(byTrack['physics'], isEmpty);
      expect(byTrack['history'], isEmpty);
      expect(byTrack['general']!.length, 4);
    });

    test('real keyword words still land in their tracks', () {
      final byTrack = quizzesByTrack([
        _quiz('1', 'AI basics'),
        _quiz('2', 'ChatGPT prompts'),
        _quiz('3', 'HTML5 and CSS3'),
        _quiz('4', 'Building websites'),
        _quiz('5', 'Space and physics'),
        _quiz('6', 'World history dates'),
      ]);
      expect(byTrack['ai']!.map((q) => q.id), containsAll(['1', '2']));
      expect(byTrack['web']!.map((q) => q.id), containsAll(['3', '4']));
      expect(byTrack['physics']!.map((q) => q.id), ['5']);
      expect(byTrack['history']!.map((q) => q.id), ['6']);
    });

    test('Arabic keywords still match inside the definite form', () {
      final byTrack = quizzesByTrack([_quiz('1', 'مدخل إلى الفيزياء')]);
      expect(byTrack['physics']!.map((q) => q.id), ['1']);
    });

    test('the server category and tags feed the tracks', () {
      final byTrack = quizzesByTrack([
        _quiz('1', 'اختبار ١', category: 'فيزياء'),
        _quiz('2', 'اختبار ٢', tags: const ['history']),
      ]);
      expect(byTrack['physics']!.map((q) => q.id), ['1']);
      expect(byTrack['history']!.map((q) => q.id), ['2']);
      expect(byTrack['general'], isEmpty);
    });
  });

  group('categories unknown track', () {
    test('quizzesInTrack answers empty instead of crashing', () {
      expect(quizzesInTrack('retired-track', [_quiz('1', 'عام')]), isEmpty);
    });

    test('categoriesResolveSelected falls back to all', () {
      expect(categoriesResolveSelected('retired-track'), isNull);
      expect(categoriesResolveSelected(null), isNull);
      expect(categoriesResolveSelected('ai'), 'ai');
    });
  });

  group('categories dedupe', () {
    test('padded duplicates and blank ids leave the list', () {
      final deduped = categoriesDedupeQuizzes(
          [_quiz(' abc', 'أ'), _quiz('abc', 'ب'), _quiz('  ', 'ج')]);
      expect(deduped.map((q) => q.title), ['أ']);
    });

    test('a page merging over the seam does not repeat a quiz', () {
      final merged = categoriesMergePage(
          [_quiz('a', 'أ'), _quiz('b', 'ب')], [_quiz(' b ', 'ب٢'), _quiz('c', 'ج')]);
      expect(merged.map((q) => q.id.trim()), ['a', 'b', 'c']);
    });
  });

  group('categories count labels', () {
    test('the noun agrees with the number', () {
      expect(categoriesAvailableLabel(1, hasMore: false), 'اختبار واحد متاح');
      expect(categoriesAvailableLabel(2, hasMore: false), 'اختباران متاحان');
      expect(categoriesAvailableLabel(5, hasMore: false), '5 اختبارات متاحة');
      expect(categoriesAvailableLabel(15, hasMore: false), '15 اختبار متاح');
      expect(categoriesQuizNoun(2), 'اختباران');
      expect(categoriesQuizNoun(7), 'اختبارات');
      expect(categoriesQuizNoun(20), 'اختبار');
    });

    test('while pages remain the count admits it is partial', () {
      expect(categoriesAvailableLabel(40, hasMore: true),
          '40 اختبار متاح لحد دلوقتي');
    });
  });

  testWidgets('an unknown selected track draws all quizzes, no crash',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 900 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: CategoriesView(
          quizzes: [_quiz('1', 'اختبار عام')],
          loading: false,
          errorMessage: null,
          onRetry: () {},
          selectedCategory: 'retired-track',
          onSelectCategory: (_) {},
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 800));
    expect(tester.takeException(), isNull);
    expect(find.text('اختبار عام'), findsOneWidget);
  });
}
