// The file process on its own full page: each door titled by its mode,
// the file's name at the top, generation's count chips only there,
// progress and result in the open, and back preserving the creator draft
// behind it (Youssef, 2026-12-28: «كل العملية ملهاش صفحه لواحدها»).
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart'
    show MobileSessionException;
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_file_process_screen.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';

ExtractionJob _job({String mode = 'literal'}) => ExtractionJob(
      id: 'job-1',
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
          'options': ['الكبد', 'البنكرياس', 'الطحال'],
          'correctIndex': 1,
        },
        {
          'type': 'essay',
          'text': 'اشرح دور الكبد في هضم الدهون',
          'options': <String>[],
          'correctAnswer': 'يفرز العصارة الصفراوية',
        },
        {
          'type': 'mcq',
          'text': 'سؤال إجابته مش واضحة؟',
          'options': ['أ', 'ب'],
          'correctIndex': 9,
        },
      ],
    );

Widget _app(Widget home, {bool reduceMotion = false}) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data:
              MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      home: home,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpPage(
    WidgetTester tester, {
    required String mode,
    QuizFilePicker? pickFile,
    QuizFileJobRunner? runJob,
    String initialFileName = 'امتحان الأحياء.pdf',
    bool aiTitleLocked = false,
    VoidCallback? onToggleAiTitle,
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app(
      QuizFileProcessScreen(
        mode: mode,
        initialFileName: initialFileName,
        aiTitleLocked: aiTitleLocked,
        onToggleAiTitle: onToggleAiTitle ?? () {},
        pickFile: pickFile ??
            () async => (
                  name: 'شرح الفسيولوجي.pdf',
                  bytes: Uint8List.fromList([1, 2, 3])
                ),
        runJob: runJob ??
            ({
              required fileName,
              required bytes,
              required mode,
              required questionCount,
              required onUploadProgress,
              required onJob,
            }) async =>
                _job(mode: mode),
      ),
      reduceMotion: reduceMotion,
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('extraction page: titled, file name at top, no count chips',
      (tester) async {
    await pumpPage(tester, mode: 'literal');

    expect(find.text('استخراج الأسئلة الموجودة'), findsOneWidget);
    expect(find.text('امتحان الأحياء.pdf'), findsOneWidget);
    expect(find.textContaining('3 ساعات بالكتير'), findsOneWidget);
    expect(find.text('إعدادات الاستخراج'), findsOneWidget);
    // Count chips are generation's alone.
    expect(find.text('عدد الأسئلة الجديدة'), findsNothing);
    for (final count in const [5, 10, 20, 50]) {
      expect(find.byKey(ValueKey('file-count-$count')), findsNothing);
    }
    // The file name stands over the settings and the stages.
    expect(
      tester.getTopLeft(find.text('امتحان الأحياء.pdf')).dy,
      lessThan(tester.getTopLeft(find.text('إعدادات الاستخراج')).dy),
    );
    expect(find.text('إرفاق ملف'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('generation page: titled, file name at top, count chips',
      (tester) async {
    await pumpPage(tester, mode: 'generate', aiTitleLocked: true);

    expect(find.text('توليد أسئلة جديدة من ملف'), findsOneWidget);
    expect(find.text('امتحان الأحياء.pdf'), findsOneWidget);
    expect(find.text('عدد الأسئلة الجديدة'), findsOneWidget);
    for (final count in const [5, 10, 20, 50]) {
      expect(find.byKey(ValueKey('file-count-$count')), findsOneWidget);
    }
    expect(
      tester.getTopLeft(find.text('امتحان الأحياء.pdf')).dy,
      lessThan(tester.getTopLeft(find.text('عدد الأسئلة الجديدة')).dy),
    );
    // The AI-name lock rides along, locked.
    expect(find.text('مقفول للذكاء الاصطناعي'), findsOneWidget);
    expect(find.textContaining('3 ساعات بالكتير'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('generation runs with the chosen count and summarises result',
      (tester) async {
    String? ranMode;
    int? ranCount;
    await pumpPage(
      tester,
      mode: 'generate',
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async {
        ranMode = mode;
        ranCount = questionCount;
        onUploadProgress(0.5);
        onUploadProgress(1);
        return _job(mode: mode);
      },
    );

    await tester.tap(find.byKey(const ValueKey('file-count-20')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    expect(find.text('شرح الفسيولوجي.pdf'), findsOneWidget);
    expect(find.text('ابدأ توليد الأسئلة'), findsOneWidget);

    await tester.tap(find.text('ابدأ توليد الأسئلة'));
    await tester.pumpAndSettle();

    expect(ranMode, 'generate');
    expect(ranCount, 20);
    expect(find.text('اتولّد 3 سؤال جديد'), findsOneWidget);
    expect(find.text('3 سؤال جاهز للمراجعة'), findsOneWidget);
    expect(find.text('1 مقالي'), findsOneWidget);
    expect(find.text('1 محتاج مراجعة الإجابة'), findsOneWidget);
    expect(find.text('أي عضو يفرز الإنسولين؟'), findsOneWidget);
    expect(find.text('راجع الأسئلة في الاختبار'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('extraction runs as literal and summarises result',
      (tester) async {
    String? ranMode;
    await pumpPage(
      tester,
      mode: 'literal',
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async {
        ranMode = mode;
        onUploadProgress(1);
        return _job(mode: mode);
      },
    );

    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pumpAndSettle();

    expect(ranMode, 'literal');
    expect(find.text('اتستخرج 3 سؤال'), findsOneWidget);
    expect(find.textContaining('من غير توليد'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('progress stages show while running, reduced motion honoured',
      (tester) async {
    final gate = Completer<ExtractionJob>();
    await pumpPage(
      tester,
      mode: 'generate',
      reduceMotion: true,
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
          id: 'job-2',
          status: 'processing',
          progress: 40,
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
    await tester.pump();
    await tester.tap(find.text('ابدأ توليد الأسئلة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('قراءة الشرح وتوليد الأسئلة'), findsOneWidget);
    expect(find.text('دلوقتي'), findsOneWidget);
    expect(find.text('بيتولّد من شرح الملف دلوقتي...'), findsOneWidget);
    expect(find.text('بيتم توليد الأسئلة...'), findsOneWidget);
    expect(find.text('رجوع وسيبها تكمّل في الخلفية'), findsOneWidget);
    expect(tester.takeException(), isNull);

    gate.complete(_job(mode: 'generate'));
    await tester.pumpAndSettle();
    expect(find.text('اتولّد 3 سؤال جديد'), findsOneWidget);
  });

  testWidgets('a generation error never shows extraction copy', (tester) async {
    await pumpPage(
      tester,
      mode: 'generate',
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async {
        onUploadProgress(1);
        throw const MobileSessionException(
            'تعذر استخراج الأسئلة من الملف. جرّب ملفًا آخر.');
      },
    );

    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ توليد الأسئلة'));
    await tester.pumpAndSettle();

    expect(find.text('التوليد ما كملش'), findsOneWidget);
    expect(find.textContaining('تعذر استخراج'), findsNothing);
    expect(find.textContaining('تعذر توليد أسئلة جديدة'), findsOneWidget);
    expect(find.textContaining('ما استخرجناش'), findsOneWidget);
    expect(find.text('حاول تاني'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('back preserves the draft and returns file and count',
      (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final draft = TextEditingController(text: 'مسودة الاختبار بتاعتي');
    addTearDown(draft.dispose);
    QuizFileProcessResult? result;

    await tester.pumpWidget(_app(
      Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              TextField(controller: draft),
              TextButton(
                onPressed: () async {
                  result =
                      await Navigator.of(context).push<QuizFileProcessResult>(
                    MaterialPageRoute(
                      builder: (_) => QuizFileProcessScreen(
                        mode: 'generate',
                        initialFileName: '',
                        onToggleAiTitle: () {},
                        pickFile: () async => (
                          name: 'شرح الفسيولوجي.pdf',
                          bytes: Uint8List.fromList([1, 2, 3]),
                        ),
                        runJob: ({
                          required fileName,
                          required bytes,
                          required mode,
                          required questionCount,
                          required onUploadProgress,
                          required onJob,
                        }) async =>
                            _job(mode: mode),
                      ),
                    ),
                  );
                },
                child: const Text('افتح الباب'),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.tap(find.text('افتح الباب'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('file-count-50')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    expect(find.text('شرح الفسيولوجي.pdf'), findsOneWidget);

    await tester.tap(find.text('رجوع'));
    await tester.pumpAndSettle();

    // The draft behind the page is exactly as it was, and the page handed
    // back the chosen file and count without a job.
    expect(draft.text, 'مسودة الاختبار بتاعتي');
    expect(find.text('افتح الباب'), findsOneWidget);
    expect(result, isNotNull);
    expect(result!.completed, isFalse);
    expect(result!.background, isFalse);
    expect(result!.fileName, 'شرح الفسيولوجي.pdf');
    expect(result!.questionCount, 50);
    expect(result!.mode, 'generate');
    expect(tester.takeException(), isNull);
  });

  testWidgets('back mid-job returns background, draft untouched',
      (tester) async {
    final gate = Completer<ExtractionJob>();
    QuizFileProcessResult? result;
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<QuizFileProcessResult>(
                MaterialPageRoute(
                  builder: (_) => QuizFileProcessScreen(
                    mode: 'literal',
                    onToggleAiTitle: () {},
                    pickFile: () async => (
                      name: 'امتحان الأحياء.pdf',
                      bytes: Uint8List.fromList([1]),
                    ),
                    runJob: ({
                      required fileName,
                      required bytes,
                      required mode,
                      required questionCount,
                      required onUploadProgress,
                      required onJob,
                    }) {
                      onUploadProgress(1);
                      return gate.future;
                    },
                  ),
                ),
              );
            },
            child: const Text('افتح الباب'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('افتح الباب'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pump();
    await tester.tap(find.text('رجوع وسيبها تكمّل في الخلفية'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.background, isTrue);
    expect(result!.completed, isFalse);
    expect(result!.fileName, 'امتحان الأحياء.pdf');
    gate.complete(_job());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
