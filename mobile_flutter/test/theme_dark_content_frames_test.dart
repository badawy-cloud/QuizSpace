// Frames of the app's first screen in dark with an account behind it, not the
// signed-out error card. A capture tool, not a test: it asserts nothing.
//
// The data is a stub, so the frames show the real widgets with a plausible
// account rather than a live one: the header, the dashboard, the stats and the
// quiz cards all render from the same code path a signed-in person gets.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/arcade_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';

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

final _profile = ProfileModel(
  id: 'frame-user',
  name: 'يوسف بدوي',
  customId: 'youssef',
  bio: 'بابني اختبارات وألعب مع أصحابي.',
  location: 'القاهرة',
  photoUrl: '',
  activeFrameId: '',
  isPremium: false,
  isFounder: true,
  xp: 2450,
  createdQuizzes: const [
    QuizModel(id: 'q1', title: 'عواصم العالم', description: 'عشر أسئلة عن عواصم مشهورة.', category: 'جغرافيا', totalPlays: 128, averageRating: 4.6, questionsCount: 10, timeLimit: 5),
    QuizModel(id: 'q2', title: 'مقدمة في الفيزياء', description: 'قوانين الحركة والطاقة.', category: 'علوم', totalPlays: 64, averageRating: 4.2, questionsCount: 8, timeLimit: 0),
    QuizModel(id: 'q3', title: 'مفردات إنجليزية', description: 'كلمات شائعة في الحياة اليومية.', category: 'لغات', totalPlays: 31, averageRating: 4.8, questionsCount: 12, timeLimit: 10),
  ],
  completions: const [
    CompletionModel(score: 9, totalQuestions: 10),
    CompletionModel(score: 7, totalQuestions: 10),
    CompletionModel(score: 10, totalQuestions: 10),
    CompletionModel(score: 6, totalQuestions: 8),
  ],
);

class _ContentRepository extends QuizSpaceRepository {
  _ContentRepository() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<ProfileModel> loadOwnProfile() async => _profile;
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

void main() {
  testWidgets('capture the home and games hub in dark with an account behind them', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _ContentRepository();
    final dark = QsTheme.dark();

    // The shell, so the header, the mark and the drawer button are in frame the
    // way they are when he opens the app.
    await tester.pumpWidget(_app(dark, NativeAppShell(repository: repository)));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 400));
    final shellError = tester.takeException();
    if (shellError != null) debugPrint('shell threw: $shellError');
    await _capture(tester, '/tmp/t-home-dark-content.png');

    // The games hub with its cards.
    await tester.pumpWidget(_app(dark, ArcadeScreen(repository: repository)));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 400));
    final arcadeError = tester.takeException();
    if (arcadeError != null) debugPrint('arcade threw: $arcadeError');
    await _capture(tester, '/tmp/t-arcade-dark-content.png');
  });
}
