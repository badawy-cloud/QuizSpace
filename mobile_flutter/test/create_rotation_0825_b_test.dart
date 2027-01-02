// Create-surface rotation (agent B): the file doors refuse an
// unusable file at pick time without burning a job or marking a job
// failed, the generation count locks once a job is submitted, the
// result summary resolves answer keys exactly as the creator does,
// and a superseded attempt's callbacks cannot repaint a retry.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart'
    show MobileSessionException;
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/qs_widgets.dart';
import 'package:quizspace_mobile/screens/quiz_creation_screens.dart';
import 'package:quizspace_mobile/screens/quiz_file_process_screen.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';

ExtractionJob _job(
  List<Map<String, dynamic>> questions, {
  String message = '',
  int progress = 100,
}) =>
    ExtractionJob(
      id: 'job-1',
      status: 'complete',
      progress: progress,
      message: message.isEmpty ? null : message,
      error: null,
      title: 'عنوان',
      questions: questions,
    );

const _oneUsable = <Map<String, dynamic>>[
  {
    'type': 'mcq',
    'text': 'سؤال صالح؟',
    'options': ['أ', 'ب'],
    'correctIndex': 0,
  },
];

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      home: home,
    );

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 3000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Opens the file page over a launcher so the popped result is captured
/// exactly as the creator receives it.
Future<QuizFileProcessResult? Function()> _openFilePage(
  WidgetTester tester, {
  String mode = 'literal',
  required QuizFilePicker pickFile,
  required QuizFileJobRunner runJob,
}) async {
  _tall(tester);
  QuizFileProcessResult? result;
  await tester.pumpWidget(_app(Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          result = await Navigator.of(context).push<QuizFileProcessResult>(
            MaterialPageRoute(
              builder: (_) => QuizFileProcessScreen(
                mode: mode,
                pickFile: pickFile,
                runJob: runJob,
              ),
            ),
          );
        },
        child: const Text('افتح'),
      ),
    ),
  )));
  await tester.tap(find.text('افتح'));
  await tester.pumpAndSettle();
  return () => result;
}

Future<void> _leave(WidgetTester tester) async {
  await tester.tap(find.byType(QsBackButton));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (label, name, bytes, refusal) in <(
    String,
    String,
    Uint8List,
    String,
  )>[
    (
      'oversize',
      'كبير.pdf',
      Uint8List(ExtractionService.maxBytes + 1),
      'حجم الملف لازم يكون 12 ميجابايت أو أقل',
    ),
    (
      'unsupported type',
      'صورة.png',
      Uint8List.fromList([1, 2, 3]),
      'الملفات المدعومة: PDF أو Word أو نص',
    ),
    (
      'empty',
      'فاضي.pdf',
      Uint8List(0),
      'الملف فاضي',
    ),
  ]) {
    testWidgets('$label file is refused at pick, no job, not a job failure',
        (tester) async {
      var runs = 0;
      final result = await _openFilePage(
        tester,
        pickFile: () async => (name: name, bytes: bytes),
        runJob: ({
          required fileName,
          required bytes,
          required mode,
          required questionCount,
          required onUploadProgress,
          required onJob,
        }) async {
          runs++;
          return _job(_oneUsable);
        },
      );
      await tester.tap(find.text('إرفاق ملف'));
      await tester.pumpAndSettle();

      expect(find.textContaining(refusal), findsOneWidget);
      // No retry that can never succeed: the way forward is another file.
      expect(find.text('إرفاق ملف تاني'), findsOneWidget);
      expect(find.text('حاول تاني'), findsNothing);
      expect(runs, 0);

      await _leave(tester);
      expect(result()?.failed, isFalse);
      expect(result()?.job, isNull);
      expect(result()?.background, isFalse);
    });
  }

  testWidgets('a job that ran and failed reports failed on the way out',
      (tester) async {
    final result = await _openFilePage(
      tester,
      pickFile: () async =>
          (name: 'امتحان.pdf', bytes: Uint8List.fromList([1, 2, 3])),
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async =>
          throw const MobileSessionException('خدمة الاستخراج غير متاحة الآن'),
    );
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pumpAndSettle();
    expect(find.text('حاول تاني'), findsOneWidget);

    await _leave(tester);
    expect(result()?.failed, isTrue);
    expect(result()?.job, isNull);
  });

  testWidgets('double-tapping start starts exactly one job', (tester) async {
    var runs = 0;
    final gate = Completer<ExtractionJob>();
    await _openFilePage(
      tester,
      pickFile: () async =>
          (name: 'امتحان.pdf', bytes: Uint8List.fromList([1, 2, 3])),
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) {
        runs++;
        return gate.future;
      },
    );
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pump();
    // The busy primary where the start button stood.
    await tester.tap(find.text('بيترفع الملف...'));
    await tester.pump();
    expect(runs, 1);

    gate.complete(_job(_oneUsable));
    await tester.pumpAndSettle();
    expect(find.textContaining('اتستخرج 1 سؤال'), findsOneWidget);
  });

  testWidgets('generation count locks once the job is done', (tester) async {
    final result = await _openFilePage(
      tester,
      mode: 'generate',
      pickFile: () async =>
          (name: 'شرح.pdf', bytes: Uint8List.fromList([1, 2, 3])),
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async =>
          _job(_oneUsable),
    );
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ توليد الأسئلة'));
    await tester.pumpAndSettle();
    expect(find.textContaining('اتولّد 1 سؤال'), findsOneWidget);

    // Tapping another count now must not rewrite the count this job
    // was submitted with.
    await tester.tap(find.byKey(const ValueKey('file-count-50')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('راجع الأسئلة في الاختبار'));
    await tester.pumpAndSettle();

    expect(result()?.questionCount, 10);
    expect(result()?.job, isNotNull);
    expect(result()?.mode, 'generate');
  });

  testWidgets('summary resolves keys as the creator does, preview is usable',
      (tester) async {
    final questions = <Map<String, dynamic>>[
      {
        'type': 'mcq',
        'text': 'سؤال ناقص من غير اختيارات',
        'options': ['واحد'],
        'correctIndex': 0,
      },
      {
        'type': 'mcq',
        'text': 'مفتاح بصيغة snake؟',
        'options': ['أ', 'ب'],
        'correct_index': 1,
      },
      {
        'type': 'mcq',
        'text': 'مفتاح بنص الإجابة؟',
        'options': ['أ', 'ب'],
        'correctAnswer': 'ب',
      },
      {
        'type': 'mcq',
        'text': 'فراغ قبل الإجابة؟',
        'options': ['', 'أ', 'ب'],
        'correctIndex': 2,
      },
      {
        'type': 'mcq',
        'text': 'مفتاح على فراغ؟',
        'options': ['أ', '', 'ب'],
        'correctIndex': 1,
      },
      {
        'type': 'mcq',
        'text': 'مفتاح بعد اللي الشاشة بتعرضه؟',
        'options': ['1', '2', '3', '4', '5', '6', '7', '8', '9'],
        'correctIndex': 8,
      },
      {
        'type': 'tf',
        'text': 'صح وغلط بنعم ولا؟',
        'options': ['نعم', 'لا'],
        'correctIndex': 0,
      },
      {
        'type': 'essay',
        'text': 'سؤال مقالي',
        'options': <String>[],
        'correctAnswer': 'نموذج',
      },
    ];
    await _openFilePage(
      tester,
      pickFile: () async =>
          (name: 'امتحان.pdf', bytes: Uint8List.fromList([1, 2, 3])),
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async =>
          _job(questions),
    );
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pumpAndSettle();

    expect(find.text('7 سؤال جاهز للمراجعة'), findsOneWidget);
    expect(find.text('3 محتاج مراجعة الإجابة'), findsOneWidget);
    expect(find.text('1 ما نفعش يتحفظ'), findsOneWidget);
    expect(find.text('1 مقالي'), findsOneWidget);
    // The unusable question is counted, never previewed as arriving.
    expect(find.text('سؤال ناقص من غير اختيارات'), findsNothing);
    expect(find.text('مفتاح بصيغة snake؟'), findsOneWidget);
  });

  testWidgets('stale callbacks cannot repaint a retry; progress is monotonic',
      (tester) async {
    void Function(ExtractionJob)? firstOnJob;
    void Function(ExtractionJob)? secondOnJob;
    var attempt = 0;
    final gate = Completer<ExtractionJob>();
    await _openFilePage(
      tester,
      pickFile: () async =>
          (name: 'امتحان.pdf', bytes: Uint8List.fromList([1, 2, 3])),
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async {
        attempt++;
        if (attempt == 1) {
          firstOnJob = onJob;
          throw const MobileSessionException('خدمة الاستخراج غير متاحة الآن');
        }
        secondOnJob = onJob;
        return gate.future;
      },
    );
    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حاول تاني'));
    await tester.pump();

    // A late callback from the failed attempt says nothing here.
    firstOnJob!(_job(_oneUsable, message: 'رسالة قديمة', progress: 99));
    await tester.pump();
    expect(find.text('رسالة قديمة'), findsNothing);

    secondOnJob!(_job(_oneUsable, message: 'شغال دلوقتي', progress: 80));
    await tester.pump();
    expect(find.text('شغال دلوقتي'), findsOneWidget);
    expect(
      tester.widget<QsProgressBar>(find.byType(QsProgressBar)).value,
      80,
    );
    secondOnJob!(_job(_oneUsable, progress: 20));
    await tester.pump();
    expect(
      tester.widget<QsProgressBar>(find.byType(QsProgressBar)).value,
      80,
    );

    gate.complete(_job(_oneUsable));
    await tester.pumpAndSettle();
    expect(find.textContaining('اتستخرج 1 سؤال'), findsOneWidget);
  });

  testWidgets('chooser survives a non-finite upload progress', (tester) async {
    _tall(tester);
    await tester.pumpWidget(_app(Scaffold(
      body: QuizCreationChooserScreen(
        onSelect: (_) {},
        sourceFileName: 'امتحان.pdf',
        extracting: true,
        uploadProgress: double.nan,
      ),
    )));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('امتحان.pdf'), findsWidgets);
  });
}
