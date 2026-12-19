// The home page with a search running, in both themes, at 390. A capture tool.
//
// The search asks the server now, so what the frame has to show is the line
// that says where the results come from and the results themselves, in the two
// themes, on a phone.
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
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _shot = Key('shot');

QuizModel _quiz(String id, String title, String category) => QuizModel(
      id: id,
      title: title,
      description: 'عشر أسئلة قصيرة عن $category.',
      category: category,
      totalPlays: 12,
      averageRating: 4.4,
      questionsCount: 10,
      timeLimit: 5,
    );

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<ProfileModel> loadOwnProfile() async => const ProfileModel(
        id: 'me',
        name: 'يوسف بدوي',
        customId: 'youssef',
        bio: '',
        location: 'القاهرة',
        photoUrl: '',
        activeFrameId: '',
        isPremium: false,
        isFounder: true,
        xp: 2450,
        createdQuizzes: [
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
        completions: [],
      );

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 3, coins: 340);

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async =>
      [
        _quiz('s1', 'مقدمة في الفيزياء', 'علوم'),
        _quiz('s2', 'قوانين نيوتن', 'علوم'),
      ];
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
      ..addFont(Future.value(
          ByteData.sublistView(File(icons).readAsBytesSync())));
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
      home: NativeAppShell(repository: _Stub(), initialTab: 'landing'),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));

  await tester.tap(find.text('بحث سريع'));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.enterText(find.byType(TextField), 'فيزياء');
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 400));

  expect(find.text('مقدمة في الفيزياء'), findsOneWidget,
      reason: 'the server result is not on the page');

  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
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

  // The home page reads the device's copy of the profile before it asks the
  // server, so the plugin has to answer here.
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('home search light', (tester) async {
    await _render(tester, QsTheme.light(), 'home-search-light.png');
  });
  testWidgets('home search dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'home-search-dark.png');
  });
}
