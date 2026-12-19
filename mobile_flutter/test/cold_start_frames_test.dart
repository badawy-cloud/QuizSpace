// A cold start on a slow connection, in both themes, at 390: the cached Diamond
// plan and the cached quizzes on screen while the server is still being asked.
// A capture tool, not a test.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shot = Key('shot');

const _diamondEnvelope = {
  'app_user_uid': 'uid-diamond',
  'profile': {
    'user': {
      'name': 'يوسف بدوي',
      'custom_id': 'youssef',
      'is_premium': true,
      'plan_name': 'diamond',
      'is_founder': false,
      'xp': 2450,
    },
    'quizzes': [
      {'id': 'q1', 'title': 'عواصم العالم', 'category': 'جغرافيا', 'total_plays': 128, 'avg_rating': 4.6, 'questions_count': 10},
      {'id': 'q2', 'title': 'مقدمة في الفيزياء', 'category': 'علوم', 'total_plays': 64, 'avg_rating': 4.2, 'questions_count': 8},
    ],
    'completions': <Map<String, dynamic>>[],
  },
};

class _SlowRepository extends QuizSpaceRepository {
  _SlowRepository()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final profileAnswer = Completer<ProfileModel>();

  @override
  Future<ProfileModel> loadOwnProfile() => profileAnswer.future;

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 0, coins: 0);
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
  final icons =
      '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _render(WidgetTester tester, ThemeData theme, String name) async {
  tester.view.physicalSize = const Size(390 * 2, 900 * 2);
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
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: SafeArea(child: HomeScreen(repository: _SlowRepository()))),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(seconds: 5));
  expect(find.text('خطة الماسية'), findsOneWidget);

  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final path = '${Directory.systemTemp.path}/$name';
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $path');
  });
}

void main() {
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await QuizSpaceRepository(
      supabaseUrl: 'https://offline.invalid',
      supabaseAnonKey: 'offline',
    ).debugSeedProfileCache(_diamondEnvelope);
  });

  testWidgets('cold start light', (tester) async {
    await _render(tester, QsTheme.light(), 'cold-start-light.png');
  });
  testWidgets('cold start dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'cold-start-dark.png');
  });
}
