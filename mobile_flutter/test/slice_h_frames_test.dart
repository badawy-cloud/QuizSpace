// Slice H captures: achievements / leaderboard / analytics at 390 and 360,
// light and dark, plus achievements at textScale 1.3 and the badge sheet.
// Review artifacts written to ../../shots/phase3/slice-h/ (outside the
// repo), not committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/achievements_screen.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/leaderboard_screen.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/slice-h';

ProfileModel _achievementsProfile() => ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: 'كفر الشيخ',
      photoUrl: '',
      isPremium: false,
      isFounder: true,
      xp: 2450,
      createdQuizzes: [QuizModel(id: 'q1', title: 'اختبار الفيزياء')],
      completions: const [
        CompletionModel(score: 10, totalQuestions: 10),
        CompletionModel(score: 7, totalQuestions: 10),
      ],
    );

ProfileModel _analyticsProfile() => ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: false,
      isFounder: false,
      xp: 2450,
      createdQuizzes: const [],
      // Newest first, as the account stores them.
      completions: [
        for (final (score, day) in [
          (9, 13),
          (8, 12),
          (10, 11),
          (7, 10),
          (8, 9),
          (6, 8),
          (9, 7),
          (5, 6),
          (7, 5),
          (4, 4),
        ])
          CompletionModel(
            score: score,
            totalQuestions: 10,
            createdAt: DateTime(2026, 12, day),
          ),
      ],
    );

LeaderboardUser _user(String id, String name, int xp,
        {String handle = '', int accuracy = 80, int solved = 20}) =>
    LeaderboardUser(
      userId: id,
      name: name,
      customId: handle,
      xp: xp,
      accuracy: accuracy,
      quizzesSolved: solved,
    );

final _board = [
  _user('u1', 'سارة محمد عبد الرحمن علي', 12850,
      handle: 'sara.mohamed', accuracy: 94, solved: 132),
  _user('u2', 'Ahmed Khaled ElSayed 99', 11920,
      handle: 'ahmed.khaled', accuracy: 91, solved: 118),
  _user('u3', 'منى الشاذلي', 10475,
      handle: 'mona_sh', accuracy: 89, solved: 104),
  _user('u4', 'خالد عمر فاروق', 8930, accuracy: 85, solved: 87),
  _user('me', 'يوسف بدوي', 2450, handle: 'youssef', accuracy: 78, solved: 41),
  _user('u6', 'ليلى حسن إبراهيم', 2210, accuracy: 76, solved: 38),
  _user('u7', 'Omar Adel', 1980, handle: 'omar.adel', accuracy: 74, solved: 35),
];

Widget _achievements() => AchievementsView(
      profile: _achievementsProfile(),
      loading: false,
      errorMessage: null,
      onRetry: () {},
    );

Widget _leaderboard() => LeaderboardView(
      users: _board,
      ownUserId: 'me',
      loading: false,
      errorMessage: null,
      onRetry: () {},
      criteria: LeaderboardCriteria.xp,
      onCriteria: (_) {},
    );

Widget _analytics() => AnalyticsView(
      profile: _analyticsProfile(),
      loading: false,
      failed: false,
      onRetry: () {},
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
  double width = 390,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
      home: Scaffold(body: screen),
    ),
  ));
  // Let entrances, odometers and chart draws land.
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await _shoot(tester, name);
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    for (final width in [390.0, 360.0]) {
      final w = width.toInt();
      testWidgets('achievements $label $w', (tester) async {
        await _render(tester, _achievements(), 'achievements-$label-$w.png',
            theme: theme, width: width);
      });
      testWidgets('leaderboard $label $w', (tester) async {
        await _render(tester, _leaderboard(), 'leaderboard-$label-$w.png',
            theme: theme, width: width);
      });
      testWidgets('analytics $label $w', (tester) async {
        await _render(tester, _analytics(), 'analytics-$label-$w.png',
            theme: theme, width: width);
      });
    }
  }

  testWidgets('achievements textScale 1.3 light 390', (tester) async {
    await _render(tester, _achievements(), 'achievements-light-390-text13.png',
        theme: QsTheme.light(), textScale: 1.3);
  });

  testWidgets('achievements textScale 1.3 dark 360', (tester) async {
    await _render(tester, _achievements(), 'achievements-dark-360-text13.png',
        theme: QsTheme.dark(), width: 360, textScale: 1.3);
  });

  testWidgets('badge sheet from achievements', (tester) async {
    await _render(tester, _achievements(), 'badge-sheet-light-390.png',
        theme: QsTheme.light());
    final badge = find.text('كاسر حواجز الوقت');
    await tester.scrollUntilVisible(badge, 240,
        scrollable: find.byType(Scrollable).first);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.tap(badge);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    await _shoot(tester, 'badge-sheet-light-390.png');
  });
}
