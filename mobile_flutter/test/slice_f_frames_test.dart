// Slice F captures: home / discover / categories / library at 390 and 360,
// light and dark, plus home at textScale 1.3. Review artifacts written to
// ../../shots/phase3/slice-f/ (outside the repo), not committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/categories_screen.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/quiz_library_screen.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/slice-f';

QuizModel _quiz(String id, String title, String category,
        {int plays = 12, double rating = 4.4}) =>
    QuizModel(
      id: id,
      title: title,
      description: 'عشر أسئلة قصيرة عن $category، من الأساسيات لحد التطبيق.',
      category: category,
      creatorName: 'يوسف بدوي',
      totalPlays: plays,
      averageRating: rating,
      questionsCount: 10,
      timeLimit: 5,
    );

final _quizzes = [
  _quiz('q1', 'مقدمة في الفيزياء والحركة', 'علوم', plays: 148),
  _quiz('q2', 'تاريخ مصر الحديث في أسئلة', 'تاريخ', plays: 96, rating: 4.8),
  _quiz('q3', 'أساسيات تطوير الويب وبرمجة المواقع', 'برمجة', plays: 61),
  _quiz('q4', 'الذكاء الاصطناعي من الصفر', 'تقنية', plays: 203, rating: 4.9),
];

ProfileModel get _profile => ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: '',
      location: 'القاهرة',
      photoUrl: '',
      isPremium: false,
      isFounder: true,
      xp: 2450,
      createdQuizzes: _quizzes,
      completions: const [],
    );

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  @override
  Future<ProfileModel?> cachedOwnProfile() async => _profile;

  @override
  Future<ProfileModel> loadOwnProfile() async => _profile;

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async =>
      _quizzes;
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
  // Let entrances, the mask-rise and odometers land.
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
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

Widget _home() => HomeDashboardView(
      profile: _profile,
      onRefresh: () async {},
      onShowTakers: (_) {},
      onOpenQuiz: (_) {},
      onCreateQuiz: () {},
    );

Widget _library() => QuizLibraryView(
      profile: _profile,
      loading: false,
      errorMessage: null,
      onRefresh: () async {},
      onOpenQuiz: (_) {},
      onShowTakers: (_) {},
      onEdit: (_) {},
      onDelete: (_) {},
    );

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    for (final width in [390.0, 360.0]) {
      final w = width.toInt();
      testWidgets('home $label $w', (tester) async {
        await _render(tester, _home(), 'home-$label-$w.png',
            theme: theme, width: width);
      });
      testWidgets('discover $label $w', (tester) async {
        await _render(tester, DiscoverScreen(repository: _Stub()),
            'discover-$label-$w.png',
            theme: theme, width: width);
      });
      testWidgets('categories $label $w', (tester) async {
        await _render(
            tester,
            CategoriesView(
              quizzes: _quizzes,
              loading: false,
              errorMessage: null,
              onRetry: () {},
              onOpenQuiz: (_) {},
              selectedCategory: 'ai',
              onSelectCategory: (_) {},
            ),
            'categories-$label-$w.png',
            theme: theme,
            width: width);
      });
      testWidgets('library $label $w', (tester) async {
        await _render(tester, _library(), 'library-$label-$w.png',
            theme: theme, width: width);
      });
    }
  }

  testWidgets('home textScale 1.3', (tester) async {
    await _render(tester, _home(), 'home-light-390-text13.png',
        theme: QsTheme.light(), textScale: 1.3);
  });

  testWidgets('library share sheet', (tester) async {
    await _render(
        tester,
        Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => QuizShareSheet(quiz: _quizzes.first),
              ),
              child: const Text('شارك'),
            ),
          ),
        ),
        'library-share-sheet-light-390.png',
        theme: QsTheme.light());
    await tester.tap(find.text('شارك'));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.runAsync(() async {
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
      final image = await boundary.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_outDir/library-share-sheet-light-390.png')
          .writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  });
}
