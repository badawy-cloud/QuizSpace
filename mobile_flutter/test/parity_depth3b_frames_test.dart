// Parity Depth-3B captures: global search sheet, onboarding tour,
// maintenance + suspension gates, guest landing, referral, rewards
// depth (streak/brain/happy hour/roadmap/season), lanyard card,
// preset galleries and the challenge solve banner — phone width,
// light and dark. Review artifacts written to
// ../../shots/phase3/parity-depth3b/ (outside the repo), not goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/models/parity_depth3b_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/guest_landing_screen.dart';
import 'package:quizspace_mobile/screens/platform_gate_screen.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:quizspace_mobile/screens/referral_screen.dart';
import 'package:quizspace_mobile/screens/rewards_depth_screen.dart';
import 'package:quizspace_mobile/widgets/global_search_sheet.dart';
import 'package:quizspace_mobile/widgets/onboarding_tour.dart';
import 'package:quizspace_mobile/widgets/profile_share_card.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity-depth3b';

const _profile = ProfileModel(
  id: 'u1',
  name: 'يوسف بدوي',
  customId: 'youssef_badawy',
  bio: 'طالب طب بيطري',
  location: 'كفر الشيخ',
  photoUrl: '',
  isPremium: true,
  isFounder: false,
  xp: 4250,
  createdQuizzes: [],
  completions: [],
);

Widget _search() => GlobalSearchView(
      controller: TextEditingController(text: 'أحياء'),
      query: 'أحياء',
      recents: const ['فسيولوجي', 'تشريح'],
      destinations: const [
        GlobalSearchDestination(
            tabId: 'explore', label: 'استكشاف', icon: Icons.public_rounded),
        GlobalSearchDestination(
            tabId: 'rewards',
            label: 'المكافآت والألعاب',
            icon: Icons.sports_esports_rounded),
      ],
      quizzes: [
        QuizModel.fromMap(const {
          'id': 'q1',
          'title': 'أحياء الخلية ووظائف العضيات',
          'category': 'أحياء',
          'creator_name': 'سارة محمد',
          'total_plays': 320,
        }),
        QuizModel.fromMap(const {
          'id': 'q2',
          'title': 'أحياء دقيقة: البكتيريا والفيروسات',
          'category': 'أحياء',
          'creator_name': 'محمود علي',
          'total_plays': 145,
        }),
      ],
      members: const [
        MemberSearchHit(
            uid: 'u2', name: 'سارة محمد', customId: 'sara_m', isPremium: true),
        MemberSearchHit(uid: 'u1', name: 'يوسف بدوي', isSelf: true),
      ],
      searching: false,
      onChanged: (_) {},
      onSubmitted: (_) {},
      onRecentTap: (_) {},
      onClearRecents: () {},
      onJumpToTab: (_) {},
      onOpenQuiz: (_) {},
      onOpenMember: (_) {},
    );

Widget _tour() => Container(
      color: const Color(0xFF123B2F),
      child: OnboardingTourView(
        stepIndex: 1,
        steps: qsTourSteps,
        onNext: () {},
        onBack: () {},
        onSkip: () {},
      ),
    );

Widget _referral() => ReferralView(
      status: const ReferralStatus(
        code: 'youssef_badawy',
        handle: 'youssef_badawy',
        referralsTotal: 7,
        referralsThisMonth: 3,
      ),
      codeController: TextEditingController(),
      onCopyCode: () {},
      onCopyLink: () {},
      onCopyInvite: () {},
      onAttach: () {},
    );

Widget _rewardsDepth() => RewardsDepthView(
      motivation: const MotivationStatus(
        streak: StreakStatus(
            currentStreak: 6,
            longestStreak: 12,
            protectionDays: 1,
            checkedInToday: false),
        brain: BrainChallenge(question: 'ما هو الجذر التربيعي لـ 144؟'),
        happyHour: HappyHour(
            isHappyHour: true, multiplier: 2, startHour: 18, endHour: 20),
        referralsUsed: 3,
        referralsTotal: 7,
      ),
      season: const SeasonBoard(
        seasonId: 's1',
        name: 'موسم الشتاء',
        membersCount: 128,
        maxParticipants: 500,
        enrolled: true,
        myRank: 2,
        myScore: 840,
        entries: [
          SeasonEntry(
              rank: 1,
              userId: 'u2',
              name: 'سارة محمد',
              customId: 'sara_m',
              totalScore: 920,
              quizzesCompleted: 34),
          SeasonEntry(
              rank: 2,
              userId: 'u1',
              name: 'يوسف بدوي',
              customId: 'youssef_badawy',
              totalScore: 840,
              quizzesCompleted: 31,
              isSelf: true),
          SeasonEntry(
              rank: 3,
              userId: 'u3',
              name: 'محمود علي',
              totalScore: 790,
              quizzesCompleted: 29),
        ],
      ),
      xp: 4250,
      brainController: TextEditingController(),
      onCheckIn: () {},
      onSubmitBrain: () {},
      onEnroll: () {},
      onRetry: () {},
      onOpenMember: (_) {},
    );

const _presetArt = AssetImage('assets/quizspace-icon.png');

Widget _presets() => ListView(
      padding: const EdgeInsets.all(QsSpace.page),
      children: [
        const QsSectionHeader(title: 'شخصيات جاهزة للصورة'),
        const SizedBox(height: QsSpace.md),
        AvatarPresetGallery(
          selectedUrl: qsAvatarPresets.first.url,
          onPick: (_) {},
          presets: qsAvatarPresets.take(8).toList(),
          artProvider: (_) => _presetArt,
        ),
        const QsSectionHeader(title: 'أغلفة جاهزة'),
        const SizedBox(height: QsSpace.md),
        CoverPresetGallery(
          selectedUrl: qsCoverPresets[6].url,
          onPick: (_) {},
          presets: qsCoverPresets.take(4).toList(),
          artProvider: (_) => _presetArt,
        ),
      ],
    );

Widget _challenge() => QuizSolveView(
      challenge: true,
      quiz: const QuizDetailModel(
        id: 'q1',
        title: 'أحياء الخلية',
        description: '',
        category: 'أحياء',
        timeLimit: 10,
        creatorName: 'سارة محمد',
        totalPlays: 320,
        averageRating: 4.8,
        questions: [
          QuizQuestionModel(
            id: 'qq1',
            text: 'أي عضية مسؤولة عن إنتاج الطاقة في الخلية؟',
            options: ['الميتوكوندريا', 'النواة', 'الريبوسوم', 'جهاز جولجي'],
            correctAnswer: 'الميتوكوندريا',
          ),
          QuizQuestionModel(
            id: 'qq2',
            text: 'أين يحدث البناء الضوئي؟',
            options: ['البلاستيدات الخضراء', 'النواة'],
            correctAnswer: 'البلاستيدات الخضراء',
          ),
        ],
      ),
      page: 0,
      answers: const [null, null],
      verdicts: const {},
      checking: const {},
      remainingSeconds: 540,
      onSelect: (_) {},
      onNext: () async {},
      onPrevious: () {},
      onExit: () {},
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
  final icons =
      '${Platform.environment['HOME']}/workspace/quiz-space-work/tools/'
      'flutter-3.35.3/bin/cache/artifacts/material_fonts/'
      'MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(
          Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $_outDir/$name');
  });
}

Future<void> _render(
  WidgetTester tester,
  Widget screen,
  String name, {
  required ThemeData theme,
  bool scroll = false,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: screen)),
    ),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  if (scroll) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -1400));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }
  await _shoot(tester, name);
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    testWidgets('global search $label 390', (tester) async {
      await _render(tester, _search(), 'global-search-$label-390.png',
          theme: theme);
    });
    testWidgets('onboarding tour $label 390', (tester) async {
      await _render(tester, _tour(), 'onboarding-tour-$label-390.png',
          theme: theme);
    });
    testWidgets('maintenance gate $label 390', (tester) async {
      await _render(
        tester,
        PlatformGateView(
          kind: PlatformGateKind.maintenance,
          retryNote: 'لسه الصيانة شغالة. جرّب تاني بعد شوية.',
          onRetry: () {},
          onSupport: () {},
          onSignOut: () {},
        ),
        'maintenance-gate-$label-390.png',
        theme: theme,
      );
    });
    testWidgets('suspension gate $label 390', (tester) async {
      await _render(
        tester,
        PlatformGateView(
          kind: PlatformGateKind.suspension,
          onRetry: () {},
          onSupport: () {},
          onSignOut: () {},
        ),
        'suspension-gate-$label-390.png',
        theme: theme,
      );
    });
    testWidgets('guest landing $label 390', (tester) async {
      await _render(
        tester,
        GuestLandingScreen(onSignIn: () {}, onSupport: () {}),
        'guest-landing-$label-390.png',
        theme: theme,
      );
    });
    testWidgets('guest landing plans $label 390', (tester) async {
      await _render(
        tester,
        GuestLandingScreen(onSignIn: () {}, onSupport: () {}),
        'guest-landing-plans-$label-390.png',
        theme: theme,
        scroll: true,
      );
    });
    testWidgets('referral $label 390', (tester) async {
      await _render(tester, _referral(), 'referral-$label-390.png',
          theme: theme);
    });
    testWidgets('rewards depth $label 390', (tester) async {
      await _render(tester, _rewardsDepth(), 'rewards-depth-$label-390.png',
          theme: theme);
    });
    testWidgets('rewards depth season $label 390', (tester) async {
      await _render(
          tester, _rewardsDepth(), 'rewards-depth-season-$label-390.png',
          theme: theme, scroll: true);
    });
    testWidgets('lanyard card $label 390', (tester) async {
      await _render(
        tester,
        const Center(child: LanyardCardView(profile: _profile)),
        'lanyard-card-$label-390.png',
        theme: theme,
      );
    });
    testWidgets('preset galleries $label 390', (tester) async {
      await _render(tester, _presets(), 'preset-galleries-$label-390.png',
          theme: theme);
    });
    testWidgets('challenge solve $label 390', (tester) async {
      await _render(tester, _challenge(), 'challenge-solve-$label-390.png',
          theme: theme);
    });
  }
}
