// Admin panel captures (Phase 3, Slice E): overview + editor at
// 390×844 and 360-wide, light and dark, plus textScale 1.3 — the light
// theme was unreadable before this slice (hardcoded dark purple with
// white-alpha text), so these frames are the proof it reads now.
//
// PNGs land in `$QS_SHOT_DIR` (default `/tmp/qs_slice_e`). Captures are a
// review harness, not pixel assertions — layout exceptions still fail.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/admin_quiz_editor_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<AdminOverview> loadAdminOverview() async =>
      const AdminOverview(users: 1234, quizzes: 87, completions: 5432);

  @override
  Future<AdminQueueCounts> loadAdminQueues() async => const AdminQueueCounts(
      essayPending: 4,
      paymentsPending: 2,
      storeOrdersPending: 1,
      reportsOpen: 3);

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
          {int limit = 50}) async =>
      [
        for (var i = 0; i < 12; i++)
          {
            'quiz_id': 'quiz-${i ~/ 4}',
            'quiz_title': [
              'اختبار العواصم العربية والعالمية',
              'أساسيات الفيزياء للصف الثالث الثانوي',
              'مراجعة النحو والصرف الشاملة',
            ][i ~/ 4],
            'text': 'سؤال موضوعي من غير مفتاح إجابة رقم ${i + 1} محتاج تحديد',
          },
      ];

  @override
  Future<Map<String, dynamic>> loadAdminQuizAudit(String quizId) async => {
        'id': quizId,
        'title': 'اختبار العواصم العربية والعالمية',
        'description': 'عواصم الدول العربية وأشهر عواصم العالم في أسئلة قصيرة.',
        'category': 'جغرافيا',
        'time_limit': 10,
        'questions': [
          {
            'question_id': 'q1',
            'type': 'mcq',
            'text': 'إيه عاصمة مصر؟',
            'options': ['القاهرة', 'الإسكندرية', 'أسوان', 'بورسعيد'],
            'correct_index': 0,
            'has_key': true,
          },
          {
            'question_id': 'q2',
            'type': 'mcq',
            'text': 'إيه عاصمة فرنسا؟',
            'options': ['لندن', 'باريس', 'روما', 'برلين'],
            'correct_index': -1,
            'has_key': false,
          },
          {
            'question_id': 'q3',
            'type': 'essay',
            'text': 'اكتب فقرة قصيرة عن أهمية نهر النيل لمصر.',
            'options': <String>[],
            'correct_index': -1,
            'has_key': false,
          },
        ],
      };
}

void main() {
  final outputDir =
      Directory(Platform.environment['QS_SHOT_DIR'] ?? '/tmp/qs_slice_e');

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

  Widget app(Widget home, {bool dark = false, double textScale = 1}) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: RepaintBoundary(child: home),
          ),
        ),
      ),
    );
  }

  Future<void> pumpScreen(WidgetTester tester, Widget child,
      {double width = 390, double height = 844}) async {
    tester.view.physicalSize = Size(width * 2, height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(child);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary = tester.renderObject(find.byType(RepaintBoundary).first)
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${outputDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final (width, label) in [(390.0, '390'), (360.0, '360')]) {
    for (final dark in [false, true]) {
      final theme = dark ? 'dark' : 'light';
      testWidgets('overview $label $theme', (tester) async {
        await pumpScreen(
          tester,
          app(AdminOverviewScreen(repository: _Stub()), dark: dark),
          width: width,
        );
        await capture(tester, 'overview-$label-$theme');
        // The web-only card and its site link, scrolled into view.
        await tester.scrollUntilVisible(find.text('افتح على الموقع'), 200,
            scrollable: find.byType(Scrollable).first);
        await tester.pump(const Duration(milliseconds: 400));
        await capture(tester, 'overview-$label-$theme-scroll');
      });

      testWidgets('editor $label $theme', (tester) async {
        await pumpScreen(
          tester,
          app(
            AdminQuizEditorScreen(repository: _Stub(), initialQuizId: 'quiz-0'),
            dark: dark,
          ),
          width: width,
        );
        await capture(tester, 'editor-$label-$theme');
        // Down to the fields, the keys progress and the questions.
        await tester.scrollUntilVisible(find.text('الوقت (دقيقة)'), 200,
            scrollable: find.byType(Scrollable).first);
        await tester.pump(const Duration(milliseconds: 400));
        await capture(tester, 'editor-$label-$theme-scroll');
      });
    }
  }

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';
    testWidgets('overview 390 $theme textScale 1.3', (tester) async {
      await pumpScreen(
        tester,
        app(AdminOverviewScreen(repository: _Stub()),
            dark: dark, textScale: 1.3),
      );
      await capture(tester, 'overview-390-$theme-text13');
    });

    testWidgets('editor 390 $theme textScale 1.3', (tester) async {
      await pumpScreen(
        tester,
        app(
          AdminQuizEditorScreen(repository: _Stub(), initialQuizId: 'quiz-0'),
          dark: dark,
          textScale: 1.3,
        ),
      );
      await tester.scrollUntilVisible(find.text('الوقت (دقيقة)'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 400));
      await capture(tester, 'editor-390-$theme-text13');
    });
  }
}
