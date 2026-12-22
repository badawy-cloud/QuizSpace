// Slice F guards: the library share icon shares (it used to open the
// takers sheet), edit/delete reach their callbacks, library search filters,
// the home accuracy line is bidi-isolated (no «%0 دقة»), and the arcade
// lobby hands كلمة السر its actual stage so stars pay for the right level.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/quiz_library_screen.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

QuizModel _quiz(String id, String title, {String category = 'علوم'}) =>
    QuizModel(
      id: id,
      title: title,
      description: 'وصف $title',
      category: category,
      totalPlays: 3,
      averageRating: 4.5,
      questionsCount: 5,
      timeLimit: 5,
    );

ProfileModel _profile(List<QuizModel> quizzes) => ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: false,
      isFounder: false,
      xp: 2450,
      createdQuizzes: quizzes,
      completions: const [],
    );

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: home),
    );

Future<void> _pump(WidgetTester tester, Widget home,
    {double height = 1400}) async {
  tester.view.physicalSize = Size(390 * 2, height * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(home));
  await tester.pump(const Duration(milliseconds: 800));
}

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
  final quizzes = [
    _quiz('q1', 'اختبار الفيزياء'),
    _quiz('q2', 'اختبار التاريخ', category: 'تاريخ'),
  ];

  test('the share URL is the public quiz route', () {
    expect(quizShareUrl(quizzes.first), 'https://quiz-space.live/#/quiz/q1');
  });

  testWidgets('share icon shares — it does not open the takers',
      (tester) async {
    final shared = <String>[];
    final takers = <String>[];
    await _pump(
      tester,
      QuizLibraryView(
        profile: _profile(quizzes),
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
        onShowTakers: (quiz) => takers.add(quiz.id),
        onShare: (quiz) => shared.add(quiz.id),
      ),
    );
    expect(find.text('كل اختباراتك في مكان واحد — عدّل، شارك، وتابع الحالّين'),
        findsOneWidget);

    await tester.tap(find.byIcon(Icons.ios_share_rounded).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(shared, ['q1']);
    expect(takers, isEmpty, reason: 'share must not open takers');

    await tester.tap(find.byIcon(Icons.people_alt_outlined).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(takers, ['q1']);
  });

  testWidgets('the default share door opens the link sheet and copies',
      (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await _pump(
      tester,
      QuizLibraryView(
        profile: _profile(quizzes),
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
      ),
    );
    await tester.ensureVisible(find.byIcon(Icons.ios_share_rounded).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.ios_share_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(QuizShareSheet), findsOneWidget);
    expect(find.textContaining('quiz-space.live/#/quiz/q1'), findsOneWidget);
    expect(find.text('الأعضاء الذين حلوا الاختبار'), findsNothing);

    await tester.tap(find.text('انسخ الرابط'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(clipboard, 'https://quiz-space.live/#/quiz/q1');
    expect(find.text('اتنسخ الرابط'), findsOneWidget);
  });

  testWidgets('edit and delete reach their callbacks', (tester) async {
    final edited = <String>[];
    final deleted = <String>[];
    await _pump(
      tester,
      QuizLibraryView(
        profile: _profile(quizzes),
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
        onEdit: (quiz) => edited.add(quiz.id),
        onDelete: (quiz) => deleted.add(quiz.id),
      ),
    );
    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byIcon(Icons.delete_outline_rounded).last);
    await tester.pump(const Duration(milliseconds: 200));
    expect(edited, ['q1']);
    expect(deleted, ['q2']);
  });

  testWidgets('library search filters by title and category', (tester) async {
    await _pump(
      tester,
      QuizLibraryView(
        profile: _profile(quizzes),
        loading: false,
        errorMessage: null,
        onRefresh: () async {},
      ),
    );
    expect(find.text('اختبار الفيزياء'), findsOneWidget);
    expect(find.text('اختبار التاريخ'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'تاريخ');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('اختبار التاريخ'), findsOneWidget);
    expect(find.text('اختبار الفيزياء'), findsNothing);

    await tester.enterText(find.byType(TextField), 'كيمياء');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('مفيش اختبار بالاسم ده'), findsOneWidget);
    await tester.tap(find.text('امسح البحث'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('اختبار الفيزياء'), findsOneWidget);
  });

  testWidgets('home accuracy and XP lines are bidi-isolated', (tester) async {
    await _pump(
      tester,
      HomeDashboardView(
        profile: _profile(quizzes),
        onRefresh: () async {},
        onShowTakers: (_) {},
      ),
    );
    final texts = [
      for (final widget in tester.widgetList<Text>(find.byType(Text)))
        if (widget.data != null) widget.data!,
    ];
    // No completions yet is «الدقة —», not a 0% that would read as a score
    // (8074cdd made the dash the honest state). The isolation rule still
    // holds for the runs that do carry digits: the XP line below, and the
    // percent once there are completions.
    expect(texts, contains('الدقة —'));
    expect(texts, contains('\u20682450 XP\u2069'));
    expect(texts.join('\n'), isNot(contains('%0')));
    // The continue rail is there with the member's quizzes.
    expect(find.text('كمّل من حيث وقفت'), findsOneWidget);
  });

  testWidgets('the lobby hands كلمة السر its actual next stage',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester, ArcadeScreen(repository: _ArcadeStub()), height: 844);
    await tester.pump(const Duration(milliseconds: 500));

    // Second start door is كلمة السر; four stages cleared means stage 5.
    await tester.tap(find.text('ابدأ اللعب').at(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final room = tester.widget<SecretWordScreen>(find.byType(SecretWordScreen));
    expect(room.level, 5,
        reason: 'awardGameStars must be asked for the played level');
    expect(room.stageNumber, 5);
  });
}

class _ArcadeStub extends QuizSpaceRepository {
  _ArcadeStub()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 7, coins: 40);

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async =>
      const SecretWordProgress(cleared: {1: 3, 2: 3, 3: 2, 4: 3});

  @override
  Future<GameProgress?> loadGameProgress(String game) async => GameProgress(
        game: game,
        clearedLevels: 2,
        stars: 5,
        totalStars: 15,
      );
}
