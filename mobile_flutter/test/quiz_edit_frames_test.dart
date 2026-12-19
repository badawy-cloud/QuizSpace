// The maker's edit screen at 390, light and dark. A capture tool.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';

const _shot = Key('shot');

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<QuizDetailModel> loadQuizEditDraft(String quizId) async =>
      QuizDetailModel.fromMap({
        'id': quizId,
        'title': 'عواصم العالم',
        'description': 'عشر أسئلة على عواصم الدول اللي بنسمع عنها كل يوم.',
        'category': 'جغرافيا',
        'questions': [
          {
            'id': 'q1',
            'question': 'عاصمة مصر؟',
            'options': ['القاهرة', 'الجيزة', 'الإسكندرية', 'أسوان'],
            'correctIndex': 0,
          },
          {
            'id': 'q2',
            'question': 'عاصمة فرنسا؟',
            'options': ['ليون', 'باريس', 'نيس', 'مارسيليا'],
            'correctIndex': 1,
          },
        ],
      });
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
  tester.view.physicalSize = const Size(390 * 2, 1000 * 2);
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
      home: const Scaffold(body: SizedBox.shrink()),
    ),
  ));
  // Pushed the way the app pushes it from a card, so the back row is there.
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  navigator.push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      body: SafeArea(
        child: QuizCreatorScreen(repository: _Stub(), initialQuizId: 'quiz-mine'),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  // Let the label floats and entrance animations finish before the shot.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(find.text('تعديل الاختبار'), findsOneWidget);
  expect(find.text('عواصم العالم'), findsOneWidget);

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

  testWidgets('quiz edit light', (tester) async {
    await _render(tester, QsTheme.light(), 'quiz-edit-light.png');
  });
  testWidgets('quiz edit dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'quiz-edit-dark.png');
  });
}
