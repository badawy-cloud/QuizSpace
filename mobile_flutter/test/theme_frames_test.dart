// Frames of the app's main screens in the dark theme, plus the auth page in
// both, rendered from the real widget trees at a phone's size and pixel ratio
// with the app's own fonts. A capture tool, not a test: it asserts nothing.
//
// The repository is offline on purpose. These frames are for looking at how the
// surfaces, text and headers hold up in dark, not for what the screens say.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/categories_screen.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';
import 'package:quizspace_mobile/screens/leaderboard_screen.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/screens/store_screen.dart';

Future<void> _loadFonts() async {
  const families = <String, List<String>>{
    'QsAppFont': ['assets/fonts/QsApp-SemiBold.ttf', 'assets/fonts/QsApp-Heavy.ttf'],
    'Cairo': [
      'assets/fonts/Cairo-400.ttf',
      'assets/fonts/Cairo-600.ttf',
      'assets/fonts/Cairo-700.ttf',
      'assets/fonts/Cairo-800.ttf',
      'assets/fonts/Cairo-900.ttf',
    ],
  };
  const iconFont = '/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(iconFont).existsSync()) {
    final icons = FontLoader('MaterialIcons');
    icons.addFont(Future.value(ByteData.view(Uint8List.fromList(File(iconFont).readAsBytesSync()).buffer)));
    await icons.load();
  }
  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer)));
    }
    await loader.load();
  }
}

Future<void> _capture(WidgetTester tester, String path) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2.625);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
  });
  debugPrint('capture: $path');
}

Widget _app(ThemeData theme, Widget home) {
  return RepaintBoundary(
    child: ThemeScope(
      notifier: ThemePref.memory(theme.brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        locale: const Locale('ar'),
        builder: (context, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(padding: const EdgeInsets.only(top: 24, bottom: 24)),
            // The page background and Material ancestor every real route has:
            // the shell paints t.paper behind its tabs, and without Material
            // Flutter underlines every line of text with its missing-Material
            // marker.
            child: ColoredBox(
              color: theme.scaffoldBackgroundColor,
              child: Material(color: Colors.transparent, child: home),
            ),
          ),
        ),
      ),
    ),
  );
}

const _gameQuiz = QuizDetailModel(
  id: 'frame',
  title: 'اختبار تجريبي',
  description: '',
  questions: [
    QuizQuestionModel(
      text: 'ما هي عاصمة مصر؟',
      options: ['القاهرة', 'الإسكندرية', 'أسوان', 'طنطا'],
      correctAnswer: 'القاهرة',
      correctIndex: 0,
    ),
  ],
  category: 'عام',
  timeLimit: 60,
  creatorName: 'Quiz Space',
  totalPlays: 0,
  averageRating: 0,
);

void main() {
  testWidgets('capture the auth page in both themes and the main screens in dark', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = QuizSpaceRepository(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

    // Auth, both themes, each in a fresh pump so neither inherits the other.
    for (final (theme, name) in [(QsTheme.light(), 'light'), (QsTheme.dark(), 'dark')]) {
      await tester.pumpWidget(_app(theme, AuthScreen(key: ValueKey('auth-$name'), repository: repository)));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, '/tmp/t-auth-$name.png');
      tester.takeException();
    }

    final dark = QsTheme.dark();
    final screens = <String, Widget>{
      'home': HomeScreen(repository: repository),
      'arcade': ArcadeScreen(repository: repository),
      'discover': DiscoverScreen(repository: repository),
      'categories': CategoriesScreen(repository: repository),
      'creator': QuizCreatorScreen(repository: repository),
      'profile': ProfileScreen(repository: repository),
      'store': StoreScreen(repository: repository),
      'leaderboard': LeaderboardScreen(repository: repository),
      'settings': SettingsScreen(repository: repository),
      'quiz': Directionality(
        textDirection: TextDirection.rtl,
        child: QuizSolveView(
          quiz: _gameQuiz,
          page: 0,
          answers: const <String?>[null],
          verdicts: const <int, bool>{},
          checking: const <int>{},
          remainingSeconds: 42,
          onSelect: (_) {},
          onNext: () async {},
          onPrevious: () {},
          onExit: () {},
        ),
      ),
    };

    for (final entry in screens.entries) {
      await tester.pumpWidget(_app(dark, entry.value));
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump(const Duration(milliseconds: 400));
      final error = tester.takeException();
      if (error != null) debugPrint('screen ${entry.key} threw: $error');
      await _capture(tester, '/tmp/t-${entry.key}-dark.png');
    }
  });
}
