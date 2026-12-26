// The screens that were still on the old language (main, 2026-12-27):
// استكشاف, حسابي, المكافآت والألعاب, the quiz-taking screen and its result.
//
// A capture tool, not a pixel test. PNGs land in `$QS_SHOT_DIR`.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Key _shotKey = Key('screens-frame');

class _ScreensStub extends QuizSpaceRepository {
  _ScreensStub({this.admin = false})
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final bool admin;
  bool signedOut = false;

  @override
  Future<ProfileModel> loadOwnProfile() async => ProfileModel(
        id: 'me',
        name: 'يوسف بدوي',
        customId: 'youssef',
        bio: '',
        location: 'القاهرة',
        photoUrl: '',
        activeFrameId: 'frame_royal_emerald',
        isPremium: false,
        isFounder: true,
        isAdmin: admin,
        xp: 2450,
        createdQuizzes: const [
          QuizModel(
            id: 'mine',
            title: 'اختباري في التاريخ',
            description: '',
            category: 'تاريخ',
            totalPlays: 8,
            averageRating: 4.0,
            questionsCount: 6,
            timeLimit: 0,
          ),
        ],
        completions: const [],
      );

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 3, coins: 340);

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async =>
      const [
        QuizModel(
          id: 's1',
          title: 'مقدمة في الفيزياء',
          description: 'عشر أسئلة قصيرة عن الفيزياء.',
          category: 'علوم',
          totalPlays: 12,
          averageRating: 4.4,
          questionsCount: 10,
          timeLimit: 5,
        ),
        QuizModel(
          id: 's2',
          title: 'قوانين نيوتن',
          description: 'عشر أسئلة قصيرة عن الحركة.',
          category: 'علوم',
          totalPlays: 9,
          averageRating: 4.2,
          questionsCount: 10,
          timeLimit: 5,
        ),
      ];

  @override
  Future<GameProgress?> loadGameProgress(String game) async =>
      GameProgress(game: game, clearedLevels: 2, stars: 5, totalStars: 15);

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async =>
      const SecretWordProgress(cleared: {1: 3});

  @override
  Future<void> signOut() async => signedOut = true;
}


/// The asset behind a provider, unwrapped through the resized decode that
/// Image.asset(cacheWidth:) and QsAvatar ask for. Null for anything that is
/// not an asset (a network photo), which no test frame can resolve.
AssetImage? assetBehind(ImageProvider provider) {
  var p = provider;
  if (p is ResizeImage) p = p.imageProvider;
  return p is AssetImage ? p : null;
}

/// Decode every asset image the frame can show before the shutter opens.
///
/// Walked from the tree, so the provider is the exact one the widget asks
/// for - including the resized decodes. Hand-guessing those widths left an
/// instance unresolved twice tonight (the logo, then the equipped frame),
/// and an unresolved image paints as an empty box that then gets reported as
/// a defect in the app (main, 2026-12-27).
Future<void> warmImages(WidgetTester tester) async {
  await tester.runAsync(() async {
    final context = tester.element(find.byType(MaterialApp));
    final providers = <ImageProvider>{};
    for (final element in find.byType(Image).evaluate()) {
      final provider = (element.widget as Image).image;
      if (assetBehind(provider) != null) providers.add(provider);
    }
    for (final element in find.byType(CircleAvatar).evaluate()) {
      final provider = (element.widget as CircleAvatar).backgroundImage;
      if (provider != null && assetBehind(provider) != null) {
        providers.add(provider);
      }
    }
    for (final provider in providers) {
      await precacheImage(provider, context);
    }
  });
  for (var i = 0; i < 40; i++) {
    if (imageCache.pendingImageCount == 0) break;
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// A frame that drops an image is not evidence: it is a false report about
/// the app. Refuse to write one.
void assertImagesResolved(WidgetTester tester, String name) {
  final missing = <String>[];
  for (final element in find.byType(Image).evaluate()) {
    final provider = (element.widget as Image).image;
    if (assetBehind(provider) == null) continue;
    final render = element.renderObject;
    if (render is RenderImage && render.image == null) {
      missing.add(provider.toString());
    }
  }
  if (missing.isNotEmpty) {
    throw StateError(
        '$name would misreport the app: ${missing.length} image(s) never '
        'decoded: ${missing.join(', ')}');
  }
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_screens');

  setUpAll(() async {
    final families = <String, List<String>>{
      QsFont.family: [QsFont.semiBoldAsset, QsFont.heavyAsset],
      QsFont.displayFamily: [QsFont.displayAsset],
      QsFont.bodyFamily: [
        'assets/fonts/IBMPlexSansArabic-Regular.ttf',
        'assets/fonts/IBMPlexSansArabic-Medium.ttf',
        'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
        'assets/fonts/IBMPlexSansArabic-Bold.ttf',
      ],
    };
    for (final entry in families.entries) {
      final loader = FontLoader(entry.key);
      for (final path in entry.value) {
        loader.addFont(rootBundle.load(path));
      }
      await loader.load();
    }
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    if (flutterRoot != null) {
      final iconFile = File(
        '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (iconFile.existsSync()) {
        final bytes = iconFile.readAsBytesSync();
        final icons = FontLoader('MaterialIcons')
          ..addFont(
            Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
          );
        await icons.load();
      }
    }
    if (!outputDir.existsSync()) outputDir.createSync(recursive: true);
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> capture(WidgetTester tester, String name) async {
    await warmImages(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    assertImagesResolved(tester, name);
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject(find.byKey(_shotKey)) as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    debugPrint('capture: ${outputDir.path}/$name.png');
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() async {
      final context = tester.element(find.byType(MaterialApp));
      final logo = AssetImage('assets/quizspace-logo.webp');
      await precacheImage(logo, context);
      await precacheImage(
          ResizeImage(logo, width: (40 * tester.view.devicePixelRatio).ceil()),
          context);
      final logoDark = AssetImage('assets/quizspace-logo-dark.webp');
      await precacheImage(logoDark, context);
      await precacheImage(
          ResizeImage(logoDark,
              width: (40 * tester.view.devicePixelRatio).ceil()),
          context);
      // QsAvatar draws the frame through Image.asset(cacheWidth:), i.e. a
      // ResizeImage key. Precaching only the plain asset leaves that decode
      // pending, and the frame then paints as a bare disc in whichever mode
      // loses the race (the dark profile frame, main 2026-12-27).
      const frameAsset =
          'assets/frames/frame-royal-emerald-transparent.webp';
      await precacheImage(const AssetImage(frameAsset), context);
      for (final dpr in {1.0, 2.0, 3.0, tester.view.devicePixelRatio}) {
        for (final side in {97.6, 76.0, 60.0, 48.0}) {
          await precacheImage(
              ResizeImage(const AssetImage(frameAsset),
                  width: (side * dpr).ceil()),
              context);
        }
      }
      // The mascot precaches itself in initState, which never resolves under
      // the test's fake clock: without this the result's score ring and the
      // solve screen's companion photograph as empty discs.
      for (final file in Directory('assets/mascot').listSync()) {
        final name = file.path.split('/').last;
        if (!name.endsWith('.webp')) continue;
        await precacheImage(AssetImage('assets/mascot/$name'), context);
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pumpShell(WidgetTester tester,
      {required bool dark, required String tab}) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(
      key: _shotKey,
      child: ThemeScope(
        notifier: ThemePref.memory(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? QsTheme.dark() : QsTheme.light(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.noScaling),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: NativeAppShell(repository: _ScreensStub(), initialTab: tab),
              ),
            ),
          ),
        ),
      ),
    ));
    await settle(tester);
  }

  Future<void> pumpPage(WidgetTester tester, Widget page,
      {required bool dark}) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(
      key: _shotKey,
      child: ThemeScope(
        notifier: ThemePref.memory(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? QsTheme.dark() : QsTheme.light(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.noScaling),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: page,
              ),
            ),
          ),
        ),
      ),
    ));
    await settle(tester);
  }

  const quiz = QuizDetailModel(
    id: 'q1',
    title: 'مقدمة في الفيزياء',
    description: 'عشر أسئلة قصيرة عن الفيزياء.',
    category: 'علوم',
    timeLimit: 5,
    creatorName: 'يوسف بدوي',
    totalPlays: 12,
    averageRating: 4.4,
    questions: [
      QuizQuestionModel(
        id: 'k1',
        text: 'إيه أسرع حاجة في الكون؟',
        options: ['الضوء', 'الصوت', 'الرياح', 'الماء'],
        correctAnswer: 'الضوء',
        correctIndex: 0,
        explanation: 'الضوء أسرع من الصوت، وعشان كده بنشوف البرق قبل ما نسمع الرعد.',
      ),
      QuizQuestionModel(
        id: 'k2',
        text: 'ما هي وحدة قياس القوة؟',
        options: ['نيوتن', 'جول', 'واط', 'أمبير'],
        correctAnswer: 'نيوتن',
        correctIndex: 0,
      ),
      QuizQuestionModel(
        id: 'k3',
        text: 'اشرح قانون نيوتن الثاني بكلماتك.',
        options: [],
        correctAnswer: '',
        type: 'essay',
      ),
      QuizQuestionModel(
        id: 'k4',
        text: 'الجاذبية بتجذب كل حاجة ليها كتلة.',
        options: ['صح', 'غلط'],
        correctAnswer: 'صح',
        correctIndex: 0,
      ),
    ],
  );

  for (final dark in [true, false]) {
    final m = dark ? 'dark' : 'light';
    testWidgets('explore, $m', (tester) async {
      await pumpShell(tester, dark: dark, tab: 'explore');
      await capture(tester, '3-explore-$m');
    });
    testWidgets('profile, $m', (tester) async {
      await pumpShell(tester, dark: dark, tab: 'profile');
      await capture(tester, '4-profile-$m');
    });
    testWidgets('arcade, $m', (tester) async {
      await pumpShell(tester, dark: dark, tab: 'rewards');
      await capture(tester, '5-arcade-$m');
    });
    testWidgets('solve, $m', (tester) async {
      await pumpPage(
        tester,
        QuizSolveView(
          quiz: quiz,
          page: 0,
          answers: const ['الضوء', null, null, null],
          verdicts: const {0: true},
          reveals: const {
            0: QuizAnswerCheck(
                correct: true,
                correctIndex: 0,
                correctAnswer: 'الضوء',
                explanation:
                    'الضوء أسرع من الصوت، وعشان كده بنشوف البرق قبل ما نسمع الرعد.'),
          },
          checking: const <int>{},
          remainingSeconds: 268,
          onSelect: (_) {},
          onNext: () async {},
          onPrevious: () {},
          onExit: () {},
        ),
        dark: dark,
      );
      await capture(tester, '6-solve-$m');
    });
    testWidgets('result, $m', (tester) async {
      await pumpPage(
        tester,
        QuizResultView(
          quiz: quiz,
          answers: const ['الضوء', 'جول', null, 'صح'],
          verdicts: const {0: true, 1: false, 3: true},
          reveals: const {
            1: QuizAnswerCheck(
                correct: false,
                correctIndex: 0,
                correctAnswer: 'نيوتن',
                explanation: 'القوة بتتقاس بالنيوتن.'),
          },
          result: const {'score': 2, 'total_questions': 4, 'essays_stored': 1},
          essayQuestions: const {2},
          onExit: () {},
        ),
        dark: dark,
      );
      await capture(tester, '7-result-$m');
    });
  }
}
