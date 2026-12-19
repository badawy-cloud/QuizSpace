import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_frames.dart';
import 'package:quizspace_mobile/design/qs_splash.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/quiz_library_screen.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/app_update_service.dart';
import 'package:quizspace_mobile/services/background_download_service.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/widgets/update_gate.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/widgets/nav_drawer.dart';
import 'package:quizspace_mobile/screens/whiteboard_screen.dart';
import 'package:quizspace_mobile/screens/categories_screen.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/screens/achievements_screen.dart';
import 'package:quizspace_mobile/screens/leaderboard_screen.dart';
import 'package:quizspace_mobile/screens/support_screen.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';
import 'package:quizspace_mobile/screens/mystery_box_screen.dart';
import 'package:quizspace_mobile/screens/lucky_wheel_screen.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/whiteboard/whiteboard_models.dart';

/// Renders the converted screens at a 390x844 phone viewport and writes PNGs
/// to `/tmp/qs_shots`, so each native screen can be put beside its web twin.
///
/// This is a capture harness, not a pixel assertion. Layout exceptions
/// (overflows, bad constraints) still fail the test, which is the part worth
/// guarding in CI.
void main() {
  final outputDir = Directory('/tmp/qs_shots');

  setUpAll(() async {
    // The app's own family, both faces, loaded the way pubspec declares them.
    final loader = FontLoader(QsFont.family);
    loader.addFont(rootBundle.load(QsFont.semiBoldAsset));
    loader.addFont(rootBundle.load(QsFont.heavyAsset));
    await loader.load();

    // Widget tests do not ship the Material icon font; load it from the SDK
    // so icons render as icons instead of tofu boxes.
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot != null) {
      final iconFile = File('$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (iconFile.existsSync()) {
        final bytes = iconFile.readAsBytesSync();
        final icons = FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
        await icons.load();
      }
    }
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

  final quiz = QuizModel(
    id: 'quiz-ai-intro',
    title: 'اختبار تاريخ الذكاء الاصطناعي والابتكار',
    description: 'اختبار رائع وممتع لتقييم معرفتك بنشأة الذكاء الاصطناعي وتطوره على مر التاريخ الحديث.',
    creatorName: 'فريق Quiz Space',
    category: 'ذكاء اصطناعي',
    totalPlays: 33,
    averageRating: 5.0,
    questionsCount: 3,
    timeLimit: 3,
  );

  final secondQuiz = QuizModel(
    id: 'quiz-web',
    title: 'تحدي البرمجة وتقنيات الويب الحديثة',
    description: 'اختبار شامل حول أحدث تقنيات React، TypeScript، HTML5.',
    creatorName: 'أكاديمية المطورين',
    category: 'برمجة',
    totalPlays: 22,
    averageRating: 5.0,
    questionsCount: 2,
    timeLimit: 3,
  );

  final profile = ProfileModel(
    id: 'user-1',
    name: 'Youssef Badawy',
    customId: 'youssef',
    bio: '',
    location: 'القاهرة',
    photoUrl: '',
    isPremium: true,
    isFounder: true,
    xp: 1067477,
    createdQuizzes: [quiz, secondQuiz],
    completions: const [
      CompletionModel(score: 3, totalQuestions: 3),
      CompletionModel(score: 2, totalQuestions: 3),
    ],
  );

  final detail = QuizDetailModel(
    id: quiz.id,
    title: quiz.title,
    description: quiz.description,
    category: quiz.category,
    timeLimit: 3,
    creatorName: quiz.creatorName,
    totalPlays: quiz.totalPlays,
    averageRating: quiz.averageRating,
    questions: const [
      QuizQuestionModel(
        text: 'من هو العالم الذي صاغ اختبار التورينج الشهير للذكاء الاصطناعي؟',
        options: ['آلان تورينج (Alan Turing)', 'جون ماكارتي', 'إيلون ماسك', 'ستيف جوبز'],
        correctAnswer: 'آلان تورينج (Alan Turing)',
        explanation: 'قدم آلان تورينج عام 1950 فكرة اختبار التورينج لقياس قدرة الآلة على التفكير.',
      ),
      QuizQuestionModel(
        text: 'ما معنى مصطلح LLM في مجالات الذكاء الاصطناعي الحالية؟',
        options: ['Large Language Model (نموذج لغوي ضخم)', 'Light Logic Machine', 'Linear Learning Method', 'Long Memory Matrix'],
        correctAnswer: 'Large Language Model (نموذج لغوي ضخم)',
      ),
      QuizQuestionModel(
        text: 'متى تم إطلاق ChatGPT لأول مرة؟',
        options: ['أواخر عام 2022', 'عام 2020', 'عام 2018', 'عام 2024'],
        correctAnswer: 'أواخر عام 2022',
      ),
    ],
  );


  Widget shell({required String title, required Widget body, required int selected, bool withNav = true}) {
    return Builder(
      builder: (context) {
        final t = context.qs;
        return Scaffold(
          backgroundColor: t.paper,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                QsHeaderBar(title: title, onMenu: () {}),
                Expanded(child: body),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> capture(
    WidgetTester tester,
    String name,
    Widget child, {
    Brightness brightness = Brightness.light,
    bool disableAnimations = false,
    double scrollBy = 0,
  }) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: brightness == Brightness.light ? QsTheme.light() : QsTheme.dark(),
          home: Builder(
            builder: (context) {
              final body = Directionality(textDirection: TextDirection.rtl, child: child);
              if (!disableAnimations) return body;
              // Freeze the shimmer so a "still" capture is comparable.
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: body,
              );
            },
          ),
        ),
      ),
    );
    // Asset images decode asynchronously in the test renderer; without this
    // the header logo paints as an empty rounded tile.
    await tester.runAsync(() async {
      final context = tester.element(find.byType(MaterialApp));
      await precacheImage(const AssetImage('assets/quizspace-logo.webp'), context);
      for (final rig in ['light', 'dark']) {
        for (final frame in ['00', '06', '12']) {
          await precacheImage(AssetImage('assets/chest/chest-$rig-$frame.png'), context);
        }
      }
      for (final id in ['ac1', 'ac2', 'ac3', 'ac4', 'ac5']) {
        await precacheImage(AssetImage('assets/badges/badge-$id.webp'), context);
      }
      await precacheImage(const AssetImage('assets/frames/frame-ice-dragon-transparent.webp'), context);
      final avatarFile = File('/tmp/avatar.webp');
      if (avatarFile.existsSync()) {
        await precacheImage(MemoryImage(avatarFile.readAsBytesSync()), context);
      }
    });
    await tester.pump();

    // Entrance animations settle inside this window; the skeleton shimmer
    // repeats forever, so a fixed pump is used instead of pumpAndSettle.
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));

    // Optional scroll, so a long page can be captured below the fold too.
    if (scrollBy > 0) {
      await tester.drag(find.byType(Scrollable).first, Offset(0, -scrollBy));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 300));
    }

    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${outputDir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  }

  Widget dashboard() => HomeDashboardView(
        profile: profile,
        onRefresh: () async {},
        onShowTakers: (_) {},
        onOpenQuiz: (_) {},
        onCreateQuiz: () {},
      );

  testWidgets('capture dashboard light', (tester) async {
    await capture(tester, 'native-01-dashboard', shell(title: 'الرئيسية', body: dashboard(), selected: 0));
  });

  testWidgets('capture quiz list', (tester) async {
    await capture(
      tester,
      'native-02-quiz-list',
      shell(
        title: 'اختباراتي',
        selected: 1,
        body: QuizLibraryView(
          profile: profile,
          loading: false,
          errorMessage: null,
          onRefresh: () async {},
          onOpenQuiz: (_) {},
          onShowTakers: (_) {},
        ),
      ),
    );
  });

  testWidgets('capture quiz list loading', (tester) async {
    await capture(
      tester,
      'native-02b-quiz-list-loading',
      shell(
        title: 'اختباراتي',
        selected: 1,
        body: QuizLibraryView(profile: null, loading: true, errorMessage: null, onRefresh: () async {}),
      ),
    );
  });

  testWidgets('capture quiz taking', (tester) async {
    await capture(
      tester,
      'native-03-quiz-taking',
      QuizSolveView(
        verdicts: const <int, bool>{0: true},
        checking: const <int>{},
        quiz: detail,
        page: 0,
        answers: const [null, null, null],
        remainingSeconds: 178,
        onSelect: (_) {},
        onNext: () async {},
        onPrevious: () {},
        onExit: () {},
      ),
    );
  });

  testWidgets('capture quiz answered wrong', (tester) async {
    await capture(
      tester,
      'native-03b-quiz-answered-wrong',
      QuizSolveView(
        verdicts: const <int, bool>{0: true},
        checking: const <int>{},
        quiz: detail,
        page: 0,
        answers: const ['جون ماكارتي', null, null],
        remainingSeconds: 171,
        onSelect: (_) {},
        onNext: () async {},
        onPrevious: () {},
        onExit: () {},
      ),
      brightness: Brightness.dark,
    );
  });

  testWidgets('capture result', (tester) async {
    await capture(
      tester,
      'native-04-result',
      QuizResultView(
        quiz: detail,
        answers: const ['آلان تورينج (Alan Turing)', 'Large Language Model (نموذج لغوي ضخم)', 'أواخر عام 2022'],
        verdicts: const <int, bool>{0: true, 1: true, 2: true},
        result: const {'score': 3, 'total_questions': 3},
        onExit: () {},
      ),
    );
  });

  testWidgets('capture dashboard night', (tester) async {
    await capture(
      tester,
      'native-05-dashboard-dark',
      shell(title: 'الرئيسية', body: dashboard(), selected: 0),
      brightness: Brightness.dark,
    );
  });

  testWidgets('capture creator', (tester) async {
    final formKey = GlobalKey<FormState>();
    final drafts = [QuizQuestionDraft(), QuizQuestionDraft()];
    drafts[0].question.text = 'من هو العالم الذي صاغ اختبار التورينج الشهير للذكاء الاصطناعي؟';
    drafts[0].options[0].text = 'آلان تورينج (Alan Turing)';
    drafts[0].options[1].text = 'جون ماكارتي';
    drafts[1].question.text = 'ما معنى مصطلح LLM في مجالات الذكاء الاصطناعي الحالية؟';
    drafts[1].options[0].text = 'Large Language Model (نموذج لغوي ضخم)';
    drafts[1].options[1].text = 'Light Logic Machine';
    await capture(
      tester,
      'native-06-creator',
      shell(
        title: 'إنشاء اختبار',
        selected: 2,
        body: QuizCreatorForm(
          formKey: formKey,
          titleController: TextEditingController(text: 'اختبار تاريخ الذكاء الاصطناعي'),
          descriptionController: TextEditingController(text: 'اختبار قصير على أهم محطات الذكاء الاصطناعي.'),
          categoryController: TextEditingController(text: 'ذكاء اصطناعي'),
          questions: drafts,
          saving: false,
          error: null,
          onAddQuestion: () {},
          onRemoveQuestion: (_) {},
          onSave: () async {},
        ),
      ),
    );
  });

  testWidgets('capture cosmo', (tester) async {
    await capture(
      tester,
      'native-07-cosmo',
      shell(
        title: 'Cosmo',
        selected: 3,
        body: CosmoView(
          messages: const [
            CosmoMessage(fromUser: false, text: 'أهلًا بيك! أنا Cosmo. اسألني في سؤال دراسي أو اطلب شرحًا خطوة بخطوة.'),
            CosmoMessage(fromUser: true, text: 'اشرحلي الفرق بين الذكاء الاصطناعي وتعلّم الآلة'),
            CosmoMessage(fromUser: false, text: 'الذكاء الاصطناعي هو المجال الأوسع: أي نظام بيحاكي قدرة ذهنية. تعلّم الآلة جزء منه، بيعتمد على تدريب النموذج على بيانات بدل قواعد مكتوبة.'),
          ],
          sending: false,
          inputController: TextEditingController(),
          onSend: () async {},
        ),
      ),
    );
  });

  testWidgets('capture profile', (tester) async {
    await capture(
      tester,
      'native-08-profile',
      shell(
        title: 'حسابي',
        selected: 5,
        body: ProfileView(
          profile: profile,
          loading: false,
          errorMessage: null,
          onRefresh: () async {},
        ),
      ),
    );
  });

  testWidgets('capture loading still', (tester) async {
    await capture(
      tester,
      'native-09-loading-still',
      shell(
        title: 'اختباراتي',
        selected: 1,
        body: QuizLibraryView(profile: null, loading: true, errorMessage: null, onRefresh: () async {}),
      ),
      disableAnimations: true,
    );
  });

  testWidgets('capture drawer', (tester) async {
    await capture(
      tester,
      'native-11-drawer',
      Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        body: Align(
          alignment: AlignmentDirectional.centerStart,
          child: QsNavDrawer(
            selectedId: 'landing',
            onSelectId: (_) {},
            groups: const [
              QsNavGroup(label: 'تعلّم', destinations: [
              QsNavDestination(id: 'landing', label: 'الرئيسية', icon: Icons.home_outlined, selectedIcon: Icons.home_rounded),
              QsNavDestination(id: 'explore', label: 'استكشاف', icon: Icons.public_outlined, selectedIcon: Icons.public_rounded),
              QsNavDestination(id: 'categories', label: 'التصنيفات', icon: Icons.layers_outlined, selectedIcon: Icons.layers_rounded),
              QsNavDestination(id: 'create', label: 'إنشاء اختبار', icon: Icons.auto_awesome_outlined, selectedIcon: Icons.auto_awesome_rounded),
              QsNavDestination(id: 'my-quizzes', label: 'اختباراتي', icon: Icons.menu_book_outlined, selectedIcon: Icons.menu_book_rounded),
              QsNavDestination(id: 'analytics', label: 'لوحة التحليلات', icon: Icons.insights_outlined, selectedIcon: Icons.insights_rounded),
              QsNavDestination(id: 'leaderboard', label: 'لوحة المتصدرين', icon: Icons.emoji_events_outlined, selectedIcon: Icons.emoji_events_rounded),
              QsNavDestination(id: 'achievements', label: 'سجل الإنجازات', icon: Icons.workspace_premium_outlined, selectedIcon: Icons.workspace_premium_rounded),
              QsNavDestination(id: 'aichat', label: 'المساعد كوزمو', icon: Icons.auto_fix_high_outlined, selectedIcon: Icons.auto_fix_high_rounded),
              QsNavDestination(id: 'whiteboard', label: 'السبورة الذكية', icon: Icons.draw_outlined, selectedIcon: Icons.draw_rounded),
              QsNavDestination(id: 'settings', label: 'الإعدادات', icon: Icons.settings_outlined, selectedIcon: Icons.settings_rounded),
              ]),
            ],
          ),
        ),
      ),
    );
  });

  testWidgets('capture whiteboard player', (tester) async {
    // A stubbed lesson opens the player without the network or the audio
    // plugin, so the playback controls, the ask bar and the chips can be
    // captured the way they look in the app.
    WhiteboardNode node(String id, String text, double y) =>
        WhiteboardNode(id: id, type: 'text', x: 160, y: y, color: 'primary', text: text, fontSize: 52);

    final lesson = WhiteboardLesson(
      id: 'lesson-fractions',
      title: 'جمع الكسور',
      lang: 'ar',
      canvasW: 1280,
      canvasH: 720,
      steps: [
        LessonStep(
          id: 's1',
          title: 'الفكرة الأساسية',
          narration: 'لنجمع كسرين نقيس أولاً مقامهما المشترك.',
          nodes: [node('n1', 'جمع الكسور', 140)],
        ),
        LessonStep(
          id: 's2',
          title: 'مقام مشترك',
          narration: 'نوحّد المقامين ثم نجمع البسطين.',
          nodes: [node('n2', 'نوحّد المقام', 140), node('n3', 'ثم نجمع البسطين', 260)],
        ),
        LessonStep(
          id: 's3',
          title: 'النتيجة',
          narration: 'نختصر الكسر إن أمكن.',
          nodes: [node('n4', 'النتيجة النهائية', 140)],
        ),
      ],
    );

    await capture(
      tester,
      'native-10-whiteboard',
      shell(
        title: 'السبورة',
        selected: 6,
        body: WhiteboardScreen(initialLesson: lesson, enableAudio: false, initialStepMs: 2600),
      ),
    );
  });

  testWidgets('capture categories', (tester) async {
    await capture(
      tester,
      'native-12-categories',
      shell(
        title: 'التصنيفات',
        selected: 2,
        body: CategoriesView(
          quizzes: [quiz, secondQuiz],
          loading: false,
          errorMessage: null,
          onRetry: () {},
          onOpenQuiz: (_) {},
        ),
      ),
    );
  });

  testWidgets('capture categories loading', (tester) async {
    await capture(
      tester,
      'native-12b-categories-loading',
      shell(
        title: 'التصنيفات',
        selected: 2,
        body: CategoriesView(
          quizzes: const [],
          loading: true,
          errorMessage: null,
          onRetry: () {},
        ),
      ),
      disableAnimations: true,
    );
  });

  testWidgets('capture achievements', (tester) async {
    await capture(
      tester,
      'native-13-achievements',
      shell(
        title: 'سجل الإنجازات',
        selected: 6,
        body: AchievementsView(
          profile: profile,
          loading: false,
          errorMessage: null,
          onRetry: () {},
        ),
      ),
    );
  });

  testWidgets('capture leaderboard', (tester) async {
    const users = [
      LeaderboardUser(userId: 'u1', name: 'يوسف بدوي', xp: 1067477, accuracy: 83, quizzesSolved: 55, isPremium: true),
      LeaderboardUser(userId: 'u2', name: 'سلمى عبد الرحمن', xp: 412900, accuracy: 91, quizzesSolved: 38),
      LeaderboardUser(userId: 'u3', name: 'كريم منصور', xp: 305400, accuracy: 76, quizzesSolved: 41),
      LeaderboardUser(userId: 'u4', name: 'نور الشريف', xp: 198220, accuracy: 88, quizzesSolved: 29),
      LeaderboardUser(userId: 'u5', name: 'أحمد فتحي', xp: 142800, accuracy: 64, quizzesSolved: 22),
      LeaderboardUser(userId: 'u6', name: 'مريم حسن', xp: 90300, accuracy: 95, quizzesSolved: 12),
    ];
    await capture(
      tester,
      'native-14-leaderboard',
      shell(
        title: 'لوحة المتصدرين',
        selected: 7,
        body: LeaderboardView(
          users: users,
          loading: false,
          errorMessage: null,
          onRetry: () {},
          criteria: LeaderboardCriteria.xp,
          onCriteria: (_) {},
        ),
      ),
    );
  });

  testWidgets('capture support', (tester) async {
    await capture(
      tester,
      'native-15-support',
      shell(title: 'الدعم الفني', selected: 11, body: const SupportScreen()),
    );
  });

  testWidgets('capture support bottom', (tester) async {
    await capture(
      tester,
      'native-15b-support-bottom',
      shell(title: 'الدعم الفني', selected: 11, body: const SupportScreen()),
      scrollBy: 700,
    );
  });

  testWidgets('capture store shelf', (tester) async {
    await capture(
      tester,
      'native-16-store',
      shell(
        title: 'المتجر',
        selected: 9,
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
          children: [
            StarsShelfView(
              balance: const RewardBalance(stars: 12, coins: 1040),
              onExchange: (_) {},
            ),
          ],
        ),
      ),
    );
  });

  testWidgets('capture arcade hub', (tester) async {
    await capture(
      tester,
      'native-17-arcade',
      shell(
        title: 'المكافآت',
        selected: 9,
        body: ArcadeView(
          onOpenWordHunter: (_) {},
          onOpenSecretWord: (_) {},
          onOpenMissingLetters: (_) {},
          onOpenMemory: (_) {},
          onOpenSequence: (_) {},
          onOpenWheel: (_) {},
          onOpenMysteryBox: (_) {},
          onOpenLeaderboard: (_) {},
          onOpenStore: (_) {},
        ),
      ),
    );
  });

  testWidgets('capture mystery box', (tester) async {
    await capture(
      tester,
      'native-19-mystery-box',
      shell(
        title: 'صندوق الغموض',
        selected: 9,
        body: MysteryBoxScreen(
          repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key'),
          previewDay: 3,
        ),
      ),
    );
  });

  testWidgets('capture mystery box new face', (tester) async {
    await capture(
      tester,
      'native-22-mystery-box-new',
      shell(
        title: 'صندوق الغموض',
        selected: 9,
        body: MysteryBoxScreen(
          repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key'),
          previewDay: 3,
        ),
      ),
    );
  });

  testWidgets('capture chest opened', (tester) async {
    await capture(
      tester,
      'native-23-chest-open',
      shell(
        title: 'صندوق الغموض',
        selected: 9,
        body: MysteryBoxScreen(
          repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key'),
          previewDay: 3,
          previewClaimed: true,
        ),
      ),
    );
  });

  testWidgets('capture lucky wheel', (tester) async {
    await capture(
      tester,
      'native-20-lucky-wheel',
      shell(
        title: 'عجلة الحظ',
        selected: 9,
        body: LuckyWheelScreen(
          // Wired exactly as the app wires it; the capture never spins.
          spin: () => QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key').claimLuckyWheel(),
        ),
      ),
    );
  });

  // Skipped: the board reads its daily play from the device allowance store,
  // and that future never settles inside the widget tester, so the case writes
  // its PNG and then waits out the per-test timeout. Run it by hand when the
  // screenshot is needed; the app itself is unaffected.
  testWidgets('capture secret word', skip: true, (tester) async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await capture(
      tester,
      'native-18-secret-word',
      shell(
        title: 'كلمة السر',
        selected: 9,
        body: SecretWordScreen(
          repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key'),
          seed: 7,
        ),
      ),
    );
  });
  // Byte-level proof for the font swap: the two strings, the app's own
  // styles, then the same strings with each bundled file loaded alone under a
  // probe family. The advance widths (printed by tool/font_probe_test.dart)
  // say which file each style resolves to.
  testWidgets('capture font specimen', (tester) async {
    final semi = FontLoader('ProbeSemi')..addFont(rootBundle.load(QsFont.semiBoldAsset));
    await semi.load();
    final heavy = FontLoader('ProbeHeavy')..addFont(rootBundle.load(QsFont.heavyAsset));
    await heavy.load();

    await capture(
      tester,
      'native-24-font-specimen',
      Builder(builder: (context) {
        final t = context.qs;
        const heading = 'صندوق الغموض اليومي';
        const line = 'صندوق واحد كل يوم، وسلسلة سبعة أيام';
        TextStyle probe(String family, double size) =>
            TextStyle(fontFamily: family, fontSize: size, height: 1.45, color: t.ink);

        Widget block(String label, String text, TextStyle style) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(label, style: QsType.micro(t).copyWith(fontSize: 9.5)),
                Text(text, style: style, textDirection: TextDirection.rtl, maxLines: 1),
                const SizedBox(height: 10),
              ],
            );

        return Scaffold(
          backgroundColor: t.paper,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(heading, style: QsType.hero(t), textDirection: TextDirection.rtl),
                  Text(line, style: QsType.body(t).copyWith(fontSize: 16), textDirection: TextDirection.rtl),
                  const SizedBox(height: 22),
                  Text('العنوان: أسلوب التطبيق (QsType.title) ثم كل ملف وحده', style: QsType.micro(t)),
                  const SizedBox(height: 6),
                  block('التطبيق — QsType.title', heading, QsType.title(t)),
                  block('ملف Heavy وحده', heading, probe('ProbeHeavy', 21)),
                  block('ملف SemiBold وحده', heading, probe('ProbeSemi', 21)),
                  const SizedBox(height: 6),
                  Text('السطر: أسلوب التطبيق (QsType.body) ثم كل ملف وحده', style: QsType.micro(t)),
                  const SizedBox(height: 6),
                  block('التطبيق — QsType.body', line, QsType.body(t)),
                  block('ملف SemiBold وحده', line, probe('ProbeSemi', 14)),
                  block('ملف Heavy وحده', line, probe('ProbeHeavy', 14)),
                ],
              ),
            ),
          ),
        );
      }),
    );
  });

  // The chest screen with the header fixed: the account's real photo, its
  // equipped web frame, and the drawn chest instead of the flat box. The photo
  // is read from /tmp so no personal image is committed to the repo; without it
  // the capture still shows the frame.
  testWidgets('capture mystery box dressed', (tester) async {
    final avatarFile = File('/tmp/avatar.webp');
    final avatar = avatarFile.existsSync() ? MemoryImage(avatarFile.readAsBytesSync()) : null;
    await capture(
      tester,
      'native-25-mystery-box-dressed',
      Builder(builder: (context) {
        final t = context.qs;
        return Scaffold(
          backgroundColor: t.paper,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                QsHeaderBar(
                  title: 'صندوق الغموض',
                  photoProvider: avatar,
                  frameAsset: QsFrames.assetFor('frame_ice_dragon'),
                  onMenu: () {},
                ),
                Expanded(
                  child: MysteryBoxScreen(
                    repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key'),
                    previewDay: 3,
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  });

  testWidgets('capture splash', (tester) async {
    await capture(tester, 'native-26-splash', const QsSplashView(label: 'بنجهّز مساحتك'));
  });

  testWidgets('capture login', (tester) async {
    await capture(
      tester,
      'native-27-login',
      AuthScreen(repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key')),
    );
  });

  testWidgets('capture chest open dressed', (tester) async {
    final avatarFile = File('/tmp/avatar.webp');
    final avatar = avatarFile.existsSync() ? MemoryImage(avatarFile.readAsBytesSync()) : null;
    await capture(
      tester,
      'native-28-chest-open-dressed',
      Builder(builder: (context) {
        final t = context.qs;
        return Scaffold(
          backgroundColor: t.paper,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                QsHeaderBar(
                  title: 'صندوق الغموض',
                  photoProvider: avatar,
                  frameAsset: QsFrames.assetFor('frame_ice_dragon'),
                  onMenu: () {},
                ),
                Expanded(
                  child: MysteryBoxScreen(
                    repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key'),
                    previewDay: 3,
                    previewClaimed: true,
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  });
  Widget boxScreen() {
    final avatarFile = File('/tmp/avatar.webp');
    final avatar = avatarFile.existsSync() ? MemoryImage(avatarFile.readAsBytesSync()) : null;
    return Builder(builder: (context) {
      final t = context.qs;
      return Scaffold(
        backgroundColor: t.paper,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              QsHeaderBar(
                title: 'صندوق الغموض',
                photoProvider: avatar,
                frameAsset: QsFrames.assetFor('frame_ice_dragon'),
                onMenu: () {},
              ),
              Expanded(
                child: MysteryBoxScreen(
                  repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key'),
                  previewDay: 3,
                  previewClaimed: true,
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget boxScreenClosed() {
    return Builder(builder: (context) {
      final t = context.qs;
      return Scaffold(
        backgroundColor: t.paper,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              QsHeaderBar(title: 'صندوق الغموض', photoProvider: null, frameAsset: null, onMenu: () {}),
              Expanded(
                child: MysteryBoxScreen(
                  repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key'),
                  previewDay: 3,
                  previewClaimed: false,
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  testWidgets('capture chest closed dark', (tester) async {
    await capture(tester, 'native-35-chest-closed-dark', boxScreenClosed(), brightness: Brightness.dark);
  });

  testWidgets('capture chest light', (tester) async {
    await capture(tester, 'native-33-chest-light', boxScreen(), brightness: Brightness.light);
  });

  testWidgets('capture chest dark', (tester) async {
    await capture(tester, 'native-34-chest-dark', boxScreen(), brightness: Brightness.dark);
  });

  testWidgets('capture cosmo empty', (tester) async {
    await capture(
      tester,
      'native-29-cosmo-empty',
      shell(
        title: 'Cosmo',
        selected: 3,
        body: CosmoView(
          messages: const [],
          sending: false,
          inputController: TextEditingController(),
          onSend: () async {},
        ),
      ),
    );
  });

  testWidgets('capture cosmo empty dark', (tester) async {
    await capture(
      tester,
      'native-36-cosmo-empty-dark',
      shell(
        title: 'Cosmo',
        selected: 3,
        body: CosmoView(
          messages: const [],
          sending: false,
          inputController: TextEditingController(),
          onSend: () async {},
        ),
      ),
      brightness: Brightness.dark,
    );
  });

  CosmoAttachment attachment(String name, String mimeType, int sizeBytes) =>
      CosmoAttachment(
          name: name, mimeType: mimeType, sizeBytes: sizeBytes, data: '');

  testWidgets('capture cosmo attachments light', (tester) async {
    await capture(
      tester,
      'native-37-cosmo-attachments',
      shell(
        title: 'Cosmo',
        selected: 3,
        body: CosmoView(
          messages: const [],
          sending: false,
          inputController: TextEditingController(),
          onSend: () async {},
          attachments: [
            attachment('محاضرة-الفيزياء-الثالثة.pdf', 'application/pdf', 1842000),
            attachment('مسائل-الواجب.png', 'image/png', 214000),
          ],
          onRemoveAttachment: (_) {},
          onAttach: () async {},
          onMic: () async {},
        ),
      ),
    );
  });

  testWidgets('capture cosmo attachments dark', (tester) async {
    await capture(
      tester,
      'native-38-cosmo-attachments-dark',
      shell(
        title: 'Cosmo',
        selected: 3,
        body: CosmoView(
          messages: const [],
          sending: false,
          inputController: TextEditingController(),
          onSend: () async {},
          attachments: [
            attachment('محاضرة-الفيزياء-الثالثة.pdf', 'application/pdf', 1842000),
            attachment('مسائل-الواجب.png', 'image/png', 214000),
          ],
          onRemoveAttachment: (_) {},
          onAttach: () async {},
          onMic: () async {},
        ),
      ),
      brightness: Brightness.dark,
    );
  });

  testWidgets('capture cosmo listening', (tester) async {
    await capture(
      tester,
      'native-39-cosmo-listening',
      shell(
        title: 'Cosmo',
        selected: 3,
        body: CosmoView(
          messages: const [],
          sending: false,
          inputController: TextEditingController(),
          onSend: () async {},
          listening: true,
          interim: 'اشرحلي قانون فارادي في الحث الكهرومغناطيسي',
          onAttach: () async {},
          onMic: () async {},
        ),
      ),
    );
  });

  testWidgets('capture cosmo attachment sent', (tester) async {
    await capture(
      tester,
      'native-40-cosmo-attachment-sent',
      shell(
        title: 'Cosmo',
        selected: 3,
        body: CosmoView(
          messages: const [
            CosmoMessage(
                fromUser: false,
                text:
                    'أهلًا بيك! أنا Cosmo. اسألني في سؤال دراسي أو اطلب شرحًا خطوة بخطوة.'),
            CosmoMessage(
                fromUser: true,
                text: 'مرفق: محاضرة-الفيزياء-الثالثة.pdf',
                attachmentName: 'محاضرة-الفيزياء-الثالثة.pdf'),
            CosmoMessage(
                fromUser: false,
                text:
                    'قرأت المحاضرة: ثلاث صفحات عن الحث الكهرومغناطيسي وقانون فارادي. ألخصهم لك؟'),
          ],
          sending: false,
          inputController: TextEditingController(),
          onSend: () async {},
          onAttach: () async {},
          onMic: () async {},
        ),
      ),
      brightness: Brightness.dark,
    );
  });

  testWidgets('capture discover in shell light', (tester) async {
    await capture(
      tester,
      'native-47-discover-in-shell-light',
      shell(title: 'استكشاف', body: DiscoverScreen(repository: _ParityFakeRepository()), selected: 1),
    );
  });

  testWidgets('capture analytics light', (tester) async {
    await capture(tester, 'native-48-analytics-light', Scaffold(body: AnalyticsScreen(repository: _ParityFakeRepository())));
  });

  testWidgets('capture analytics dark', (tester) async {
    await capture(tester, 'native-49-analytics-dark', Scaffold(body: AnalyticsScreen(repository: _ParityFakeRepository())), brightness: Brightness.dark);
  });

  testWidgets('capture settings light', (tester) async {
    await capture(tester, 'native-50-settings-light', Scaffold(body: SettingsScreen(repository: _ParityFakeRepository())));
  });

  testWidgets('capture settings dark', (tester) async {
    await capture(tester, 'native-51-settings-dark', Scaffold(body: SettingsScreen(repository: _ParityFakeRepository())), brightness: Brightness.dark);
  });

  testWidgets('capture forced update light', (tester) async {
    await capture(
      tester,
      'native-52-forced-update-light',
      UpdateGate(service: _ForcedUpdateService(), child: const Scaffold(body: Center(child: Text('APP-CONTENT')))),
    );
  });

  testWidgets('capture forced update dark', (tester) async {
    await capture(
      tester,
      'native-53-forced-update-dark',
      UpdateGate(service: _ForcedUpdateService(), child: const Scaffold(body: Center(child: Text('APP-CONTENT')))),
      brightness: Brightness.dark,
    );
  });

  testWidgets('capture discover light', (tester) async {
    await capture(
      tester,
      'native-41-discover-light',
      DiscoverScreen(repository: _DiscoverFakeRepository(_discoverQuizzes)),
    );
  });

  testWidgets('capture discover dark', (tester) async {
    await capture(
      tester,
      'native-42-discover-dark',
      DiscoverScreen(repository: _DiscoverFakeRepository(_discoverQuizzes)),
      brightness: Brightness.dark,
    );
  });

  testWidgets('capture discover empty light', (tester) async {
    await capture(
      tester,
      'native-43-discover-empty-light',
      DiscoverScreen(repository: _DiscoverFakeRepository(const [])),
    );
  });

  testWidgets('capture discover error light', (tester) async {
    await capture(
      tester,
      'native-44-discover-error-light',
      DiscoverScreen(repository: _DiscoverFakeRepository(const [], failing: true)),
    );
  });

  testWidgets('capture login keyboard', (tester) async {
    // The OS keyboard covers the bottom 320 of the 844 points. The app is given
    // that inset so its own layout shrinks, and the keys are painted over it.
    await capture(
      tester,
      'native-30-login-keyboard',
      Stack(
        fit: StackFit.expand,
        children: [
          MediaQuery(
            data: MediaQueryData.fromView(tester.view).copyWith(viewInsets: const EdgeInsets.only(bottom: 320)),
            child: AuthScreen(repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key')),
          ),
          const Positioned(left: 0, right: 0, bottom: 0, height: 320, child: _KeyboardStandIn()),
        ],
      ),
      brightness: Brightness.dark,
    );
  });

  testWidgets('capture login light', (tester) async {
    await capture(
      tester,
      'native-31-login-light',
      AuthScreen(repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key')),
      brightness: Brightness.light,
    );
  });

  testWidgets('capture login dark', (tester) async {
    await capture(
      tester,
      'native-32-login-dark',
      AuthScreen(repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key')),
      brightness: Brightness.dark,
    );
  });

}

/// A neutral stand-in for the OS keyboard, drawn by the harness only so the
/// frame shows where the keys sit. The app paints none of this.
class _KeyboardStandIn extends StatelessWidget {
  const _KeyboardStandIn();

  @override
  Widget build(BuildContext context) {
    const rows = [10, 9, 7];
    return Container(
      color: const Color(0xFF0D1315),
      padding: const EdgeInsets.fromLTRB(5, 12, 5, 14),
      child: Column(
        children: [
          for (final keys in rows)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(
                  children: [
                    for (var i = 0; i < keys; i++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: const Color(0xFF2E3A3D), borderRadius: BorderRadius.circular(6)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

const _discoverQuizzes = [
  QuizModel(id: 'q1', title: 'أساسيات الذكاء الاصطناعي', description: 'مقدمة سريعة عن النماذج اللغوية وطريقة عملها.', creatorName: 'يوسف بدوي', category: 'علوم', totalPlays: 128, averageRating: 4.6, questionsCount: 12, timeLimit: 10),
  QuizModel(id: 'q2', title: 'مراجعة الفيزياء — الحركة والقوى', description: 'أسئلة على قوانين نيوتن والحركة في خط مستقيم.', creatorName: 'سارة', category: 'فيزياء', totalPlays: 64, averageRating: 4.1, questionsCount: 8, timeLimit: 0),
  QuizModel(id: 'q3', title: 'تاريخ مصر الحديث', description: 'من محمد علي حتى ثورة ١٩١٩.', creatorName: 'أحمد', category: 'تاريخ', totalPlays: 210, averageRating: 4.8, questionsCount: 20, timeLimit: 15),
  QuizModel(id: 'q4', title: 'قواعد اللغة الإنجليزية', description: 'الأزمنة وحروف الجر.', creatorName: 'منى', category: 'لغات', totalPlays: 39, averageRating: 3.9, questionsCount: 10, timeLimit: 8),
];

/// Serves fixed quizzes so the discover states can be rendered without a
/// network call: a populated page, an empty page and a failure.
class _DiscoverFakeRepository extends QuizSpaceRepository {
  _DiscoverFakeRepository(this._quizzes, {this.failing = false})
      : super(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key');

  final List<QuizModel> _quizzes;
  final bool failing;

  @override
  Future<List<QuizModel>> loadPublicQuizzes({String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async {
    if (failing) throw StateError('offline');
    return _quizzes;
  }
}

/// Serves a profile and notification preferences so the analytics and settings
/// screens render without a network call.
class _ParityFakeRepository extends QuizSpaceRepository {
  _ParityFakeRepository() : super(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'test-key');

  @override
  Future<List<QuizModel>> loadPublicQuizzes({String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async => _discoverQuizzes;

  @override
  Future<ProfileModel> loadOwnProfile() async => ProfileModel(
        id: 'u1',
        name: 'Youssef Badawy',
        customId: 'youssef',
        bio: '',
        location: 'القاهرة',
        photoUrl: '',
        isPremium: true,
        isFounder: true,
        xp: 1067477,
        createdQuizzes: const [],
        completions: [
          CompletionModel(score: 8, totalQuestions: 10, createdAt: DateTime(2026, 12, 9)),
          CompletionModel(score: 6, totalQuestions: 10, createdAt: DateTime(2026, 12, 8)),
          CompletionModel(score: 9, totalQuestions: 10, createdAt: DateTime(2026, 12, 7)),
          CompletionModel(score: 4, totalQuestions: 10, createdAt: DateTime(2026, 12, 5)),
        ],
      );

  @override
  Future<NotificationPreferences> loadNotificationPreferences() async => const NotificationPreferences();

  @override
  Future<NotificationPreferences> saveNotificationPreferences(NotificationPreferences preferences) async => preferences;
}

/// The forced-update state the live release table produces for this build: seven
/// native releases ahead of it, the newest marked as the one to install.
class _ForcedUpdateService extends AppUpdateService {
  @override
  Future<AppUpdateInfo?> checkForUpdate() async => const AppUpdateInfo(
        version: '156',
        tagName: 'native-uat-156',
        apkUrl: 'https://github.com/koomn1/quiz-space/releases/download/native-uat-156/quizspace-native-uat-156.apk',
        checksumUrl: 'https://github.com/koomn1/quiz-space/releases/download/native-uat-156/quizspace-native-uat-156.apk.sha256',
        releaseUrl: 'https://github.com/koomn1/quiz-space/releases/tag/native-uat-156',
        notes: '',
        buildNumber: 156,
        mandatory: true,
      );

  @override
  Future<CachedUpdateDownload?> cachedDownload(AppUpdateInfo update) async => null;
}
