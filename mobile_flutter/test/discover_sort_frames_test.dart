// The discover page's sort control at 390, light and dark. A capture tool.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';

const _shot = Key('shot');

QuizModel _quiz(String title, String createdAt, double rating, int plays, String category) =>
    QuizModel.fromMap({
      'id': title,
      'title': title,
      'category': category,
      'avg_rating': rating,
      'total_plays': plays,
      'created_at': createdAt,
      'questions_count': 10,
      'creator_name': 'يوسف بدوي',
    });

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<ProfileModel?> cachedOwnProfile() async => ProfileModel.fromMaps(
        id: 'uid-admin',
        user: const {'name': 'يوسف بدوي', 'is_admin': true},
        quizzes: const [],
        completions: const [],
      );

  @override
  Future<ProfileModel> loadOwnProfile() async => ProfileModel.fromMaps(
        id: 'uid-admin',
        user: const {'name': 'يوسف بدوي', 'is_admin': true},
        quizzes: const [],
        completions: const [],
      );

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async =>
      [
        _quiz('عواصم العالم', '2026-12-03T10:00:00Z', 4.6, 128, 'جغرافيا'),
        _quiz('مقدمة في الفيزياء', '2026-12-02T10:00:00Z', 4.2, 64, 'علوم'),
        _quiz('مفردات إنجليزية', '2026-12-01T10:00:00Z', 4.8, 31, 'لغات'),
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
      home: Scaffold(body: SafeArea(child: DiscoverScreen(repository: _Stub()))),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.text('الترتيب'), findsOneWidget);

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

  testWidgets('discover sort light', (tester) async {
    await _render(tester, QsTheme.light(), 'discover-sort-light.png');
  });
  testWidgets('discover sort dark', (tester) async {
    await _render(tester, QsTheme.dark(), 'discover-sort-dark.png');
  });
}
