// Home/dashboard 3rd pass, slice C: bookmarks, library, profile.
// Owner-bound async results (a previous account's toggle/delete/save
// must never land on the next account), duplicate/blank rows,
// Arabic plural agreement, NaN/negative figures, honest prices.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/bookmarks_screen.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/screens/quiz_library_screen.dart';

QuizModel _quiz(String id, String title) => QuizModel(
      id: id,
      title: title,
      description: 'وصف $title',
      category: 'علوم',
      totalPlays: 3,
      averageRating: 4.5,
      questionsCount: 5,
      timeLimit: 5,
    );

StoreItem _frame({
  String id = 'frame_1',
  int priceCoins = 0,
  int pricePoints = 0,
  double priceEgp = 0,
}) =>
    StoreItem(
      id: id,
      type: 'frame',
      name: 'Frame',
      nameAr: 'إطار',
      description: '',
      descriptionAr: '',
      pricePoints: pricePoints,
      priceCoins: priceCoins,
      priceEgp: priceEgp,
      minPlan: '',
      featured: false,
      imageUrl: null,
      owned: false,
    );

class _FakeRepository extends QuizSpaceRepository {
  _FakeRepository()
      : super(supabaseUrl: 'https://example.invalid', supabaseAnonKey: 'test');

  final List<Future<BookmarksResult> Function()> bookmarkLoads = [];
  int _loadCalls = 0;
  Future<void> Function(String id)? onRemoveBookmark;

  @override
  Future<BookmarksResult> loadBookmarks() => bookmarkLoads[_loadCalls++]();

  @override
  Future<void> removeBookmark(String quizId) =>
      onRemoveBookmark?.call(quizId) ?? Future<void>.value();
}

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: home),
    );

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
  group('bookmarks helpers', () {
    test('count label agrees with the number', () {
      expect(bookmarksCountLabel(0), 'مفيش اختبارات محفوظة');
      expect(bookmarksCountLabel(1), 'اختبار محفوظ واحد');
      expect(bookmarksCountLabel(2), 'اختباران محفوظان');
      expect(bookmarksCountLabel(5), contains('اختبارات محفوظة'));
      expect(bookmarksCountLabel(11), contains('اختبارًا محفوظًا'));
      expect(bookmarksCountLabel(-3), 'مفيش اختبارات محفوظة');
    });

    test('blank and duplicate rows collapse, removals stay out', () {
      final items = [
        const BookmarkedQuiz(quizId: 'q1'),
        const BookmarkedQuiz(quizId: 'q1'),
        const BookmarkedQuiz(quizId: '  '),
        const BookmarkedQuiz(quizId: 'q2'),
        const BookmarkedQuiz(quizId: 'q3'),
      ];
      final visible = visibleBookmarkedQuizzes(items, {'q3'});
      expect(visible.map((item) => item.quizId), ['q1', 'q2']);
    });

    test('blank title is never quoted empty', () {
      expect(
        bookmarkQuizTitle(
            BookmarkedQuiz(quizId: 'q1', quiz: _quiz('q1', '  '))),
        'الاختبار',
      );
      expect(
        bookmarkQuizTitle(
            BookmarkedQuiz(quizId: 'q1', quiz: _quiz('q1', ' فيزياء '))),
        'فيزياء',
      );
      expect(bookmarkQuizTitle(const BookmarkedQuiz(quizId: 'q1')),
          'الاختبار');
    });
  });

  group('library helpers', () {
    test('count and search labels agree with the number', () {
      expect(libraryQuizCountLabel(1), 'اختبار واحد');
      expect(libraryQuizCountLabel(2), 'اختباران');
      expect(libraryQuizCountLabel(7), contains('اختبارات'));
      expect(libraryQuizCountLabel(20), contains('اختبارًا'));
      expect(librarySearchResultLabel(1), 'نتيجة واحدة للبحث');
      expect(librarySearchResultLabel(2), 'نتيجتان للبحث');
      expect(librarySearchResultLabel(4), contains('نتائج للبحث'));
      expect(librarySearchResultLabel(15), contains('نتيجة للبحث'));
    });

    test('blank and duplicate quizzes collapse, hidden stay out', () {
      final quizzes = [
        _quiz('q1', 'أ'),
        _quiz('q1', 'أ مكرر'),
        _quiz(' ', 'فاضي'),
        _quiz('q2', 'ب'),
        _quiz('q3', 'ج'),
      ];
      final visible = visibleLibraryQuizzes(quizzes, {'q3'});
      expect(visible.map((quiz) => quiz.id), ['q1', 'q2']);
      expect(visible.first.title, 'أ');
    });
  });

  group('profile helpers', () {
    test('upload fraction sanitises NaN and out-of-range ticks', () {
      expect(profileUploadFraction(double.nan), 0);
      expect(profileUploadFraction(double.infinity), 0);
      expect(profileUploadFraction(-0.5), 0);
      expect(profileUploadFraction(1.5), 1);
      expect(profileUploadFraction(0.42), 0.42);
      // The NaN tick used to throw inside round().
      expect(profileUploadProgressChanged(0, double.nan), isFalse);
      expect(profileUploadProgressChanged(0.401, 0.412), isTrue);
    });

    test('stats never read negative and created count dedupes', () {
      expect(profileStatCount(-2), 0);
      expect(profileAnsweredCount([10, -4, 5]), 15);
      expect(profileCreatedQuizCount(['q1', 'q1', ' ', 'q2']), 2);
    });

    test('whitespace name falls back, real name trims', () {
      expect(profileDisplayName('   '), 'عضو Quiz Space');
      expect(profileDisplayName(' يوسف '), 'يوسف');
    });

    test('frames dedupe and blank ids drop', () {
      final frames = visibleProfileFrames([
        _frame(id: 'f1'),
        _frame(id: 'f1'),
        _frame(id: ' '),
        _frame(id: 'f2'),
      ]);
      expect(frames.map((frame) => frame.id), ['f1', 'f2']);
    });

    test('frame price agrees and unknown is never free', () {
      expect(framePriceLabel(_frame(priceCoins: 1)), 'عملة واحدة');
      expect(framePriceLabel(_frame(priceCoins: 2)), 'عملتان');
      expect(framePriceLabel(_frame(priceCoins: 5)), '5 عملات');
      expect(framePriceLabel(_frame(priceCoins: 30)), '30 عملة');
      expect(framePriceLabel(_frame(pricePoints: 2)), 'نقطتان');
      expect(framePriceLabel(_frame(pricePoints: 9)), '9 نقاط');
      expect(framePriceLabel(_frame(priceEgp: 50)), '50 جنيه');
      expect(framePriceLabel(_frame()), 'مجاني');
      expect(framePriceLabel(_frame(priceCoins: -1)),
          'السعر مش معروف دلوقتي');
      expect(framePriceLabel(_frame(priceEgp: double.nan)),
          'السعر مش معروف دلوقتي');
    });
  });

  group('bookmark toggle owner binding', () {
    testWidgets(
        'previous account failed toggle does not revert new account',
        (tester) async {
      final repo = _FakeRepository();
      repo.bookmarkLoads.addAll([
        () async =>
            const BookmarksResult(quizIds: ['q1'], items: []),
        () async =>
            const BookmarksResult(quizIds: ['q1'], items: []),
      ]);
      final toggle = BookmarkToggle(repo);
      await toggle.load(() {});
      expect(toggle.isSaved('q1'), isTrue);

      late BuildContext captured;
      await tester.pumpWidget(_app(Builder(builder: (context) {
        captured = context;
        return const SizedBox.shrink();
      })));

      // Account A unsaves q1; the server call hangs.
      final gate = Completer<void>();
      repo.onRemoveBookmark = (_) => gate.future;
      final pending = toggle.toggle(captured, _quiz('q1', 'فيزياء'), () {});
      expect(toggle.isSaved('q1'), isFalse);

      // Account switch: reset, then B's own saved set loads (q1 saved).
      toggle.reset();
      await toggle.load(() {});
      expect(toggle.isSaved('q1'), isTrue);

      // A's call now fails. It must settle silently: B's set keeps
      // q1 and no error snackbar lands on B's screen.
      gate.completeError(const MobileSessionException('الاتصال وقع.'));
      await pending;
      await tester.pump();
      expect(toggle.isSaved('q1'), isTrue);
      expect(find.text('الاتصال وقع.'), findsNothing);
    });
  });

  group('views', () {
    testWidgets('bookmarks pill uses the dual for two saved',
        (tester) async {
      tester.view.physicalSize = const Size(390 * 2, 1600 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_app(BookmarksView(
        items: const [
          BookmarkedQuiz(quizId: 'q1'),
          BookmarkedQuiz(quizId: 'q2'),
        ],
        loading: false,
        failed: false,
        onRefresh: () async {},
        onOpen: (_) {},
        onRemove: (_) {},
      )));
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.text('اختباران محفوظان'), findsOneWidget);
    });

    testWidgets('library duplicates draw once and count once',
        (tester) async {
      tester.view.physicalSize = const Size(390 * 2, 1600 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final profile = ProfileModel(
        id: 'me',
        name: 'يوسف',
        customId: 'youssef',
        bio: '',
        location: '',
        photoUrl: '',
        isPremium: false,
        isFounder: false,
        xp: 0,
        createdQuizzes: [
          _quiz('q1', 'اختبار الفيزياء'),
          _quiz('q1', 'اختبار الفيزياء'),
          _quiz('q2', 'اختبار التاريخ'),
        ],
        completions: const [],
      );
      await tester.pumpWidget(_app(QuizLibraryView(
        profile: profile,
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
        onOpenQuiz: (_) {},
        onShowTakers: (_) {},
        onShare: (_) {},
        onEdit: (_) {},
        onDelete: (_) {},
      )));
      await tester.pumpAndSettle();
      expect(find.text('اختبار الفيزياء'), findsOneWidget);
      expect(find.text('اختباران'), findsOneWidget);
    });

    testWidgets('library pill stays hidden while first load runs',
        (tester) async {
      await tester.pumpWidget(_app(QuizLibraryView(
        profile: null,
        loading: true,
        errorMessage: null,
        onRefresh: () async {},
      )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('مفيش اختبارات'), findsNothing);
    });
  });
}
