// Captures of the dedicated file-process page (extraction and generation,
// idle / processing / done) for review. PNGs land in ../../shots/
// (outside the repo), not committed goldens.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_file_process_screen.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';

const _shot = Key('shot');
const _outDir = '../../shots';

ExtractionJob _job(String mode) => ExtractionJob(
      id: 'job-frame',
      status: 'complete',
      progress: 100,
      message: null,
      error: null,
      title: 'الجهاز الهضمي',
      extractionMode: mode,
      questions: const [
        {
          'type': 'mcq',
          'text': 'أي عضو يفرز الإنسولين؟',
          'options': ['الكبد', 'البنكرياس', 'الطحال', 'الكلى'],
          'correctIndex': 1,
        },
        {
          'type': 'mcq',
          'text': 'أين يبدأ هضم النشا في الكلب؟',
          'options': ['الفم', 'المعدة', 'الأمعاء الدقيقة'],
          'correctIndex': 2,
        },
        {
          'type': 'essay',
          'text': 'اشرح دور الكبد في هضم الدهون وامتصاص الفيتامينات',
          'options': <String>[],
          'correctAnswer': 'يفرز العصارة الصفراوية',
        },
      ],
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
  for (final root in [
    '${Platform.environment['HOME']}/workspace/.tools/flutter',
    '${Platform.environment['HOME']}/workspace/quiz-space-work/tools/flutter-3.35.3',
  ]) {
    final icons =
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
    if (File(icons).existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(
            Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
      await loader.load();
      break;
    }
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

Future<void> _pump(
  WidgetTester tester, {
  required String mode,
  required QuizFileJobRunner runJob,
  bool dark = false,
  bool aiTitleLocked = false,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? QsTheme.dark() : QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: QuizFileProcessScreen(
        mode: mode,
        initialFileName: mode == 'generate'
            ? 'شرح الفسيولوجي - الجهاز الهضمي.pdf'
            : 'امتحان الأحياء - الفصل الأول.pdf',
        aiTitleLocked: aiTitleLocked,
        onToggleAiTitle: () {},
        pickFile: () async => (
          name: mode == 'generate'
              ? 'شرح الفسيولوجي - الجهاز الهضمي.pdf'
              : 'امتحان الأحياء - الفصل الأول.pdf',
          bytes: Uint8List(420 * 1024),
        ),
        runJob: runJob,
      ),
    ),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

QuizFileJobRunner _doneRunner() => ({
      required fileName,
      required bytes,
      required mode,
      required questionCount,
      required onUploadProgress,
      required onJob,
    }) async {
      onUploadProgress(1);
      return _job(mode);
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets('capture generation page idle with file attached',
      (tester) async {
    await _pump(tester,
        mode: 'generate', runJob: _doneRunner(), aiTitleLocked: true);
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    expect(find.text('ابدأ توليد الأسئلة'), findsOneWidget);
    await _shoot(tester, 'file-page-generate-idle.png');
  });

  testWidgets('capture extraction page idle', (tester) async {
    await _pump(tester, mode: 'literal', runJob: _doneRunner());
    expect(find.text('استخراج الأسئلة الموجودة'), findsOneWidget);
    await _shoot(tester, 'file-page-extract-idle.png');
  });

  testWidgets('capture generation page processing', (tester) async {
    final gate = Completer<ExtractionJob>();
    await _pump(
      tester,
      mode: 'generate',
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) {
        onUploadProgress(1);
        onJob(ExtractionJob(
          id: 'job-frame-2',
          status: 'processing',
          progress: 45,
          message: 'بيتولّد من شرح الملف دلوقتي...',
          error: null,
          title: null,
          questions: const [],
          extractionMode: mode,
        ));
        return gate.future;
      },
    );
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ توليد الأسئلة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Bring the stages into frame like a person watching the job would.
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -520));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('قراءة الشرح وتوليد الأسئلة'), findsOneWidget);
    await _shoot(tester, 'file-page-generate-processing.png');
    gate.complete(_job('generate'));
    await tester.pumpAndSettle();
  });

  testWidgets('capture generation page done summary', (tester) async {
    await _pump(tester, mode: 'generate', runJob: _doneRunner());
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ توليد الأسئلة'));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('اتولّد 3 سؤال جديد'), findsOneWidget);
    await _shoot(tester, 'file-page-generate-done.png');
  });

  testWidgets('capture generation page dark', (tester) async {
    await _pump(tester, mode: 'generate', runJob: _doneRunner(), dark: true);
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await _shoot(tester, 'file-page-generate-dark.png');
  });
}
