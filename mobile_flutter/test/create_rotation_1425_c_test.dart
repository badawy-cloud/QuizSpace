// Create rotation 14:25, agent C: the file process screen must not
// discard a valid attached file when a replacement pick is refused,
// must not start the old file as the "retry" of a failed pick, must
// not let a terminal job from a retry flip the page to processing,
// must sanitise worker progress/warning words per door, must state a
// generation count mismatch and questions dropped past the 200 cap,
// must not blame the file when the service returned nothing usable,
// and must keep the same byte instance when the same file is re-picked
// so the creator reuses the attempt's job/idempotency key.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_file_process_screen.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';

ExtractionJob _job({
  String status = 'complete',
  String? message,
  List<Map<String, dynamic>> questions = const [
    {
      'type': 'mcq',
      'text': 'أي عضو يفرز الإنسولين؟',
      'options': ['الكبد', 'البنكرياس'],
      'correctIndex': 1,
    },
  ],
  List<String> warnings = const [],
}) =>
    ExtractionJob(
      id: 'job-1',
      status: status,
      progress: 100,
      message: message,
      error: null,
      title: 'عنوان',
      questions: questions,
      warnings: warnings,
    );

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: home,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('quizFileMemberNote', () {
    test('keeps member Arabic for the same door', () {
      expect(
        quizFileMemberNote(generate: false, raw: 'بيتم قراءة الصفحات دلوقتي'),
        'بيتم قراءة الصفحات دلوقتي',
      );
      expect(
        quizFileMemberNote(generate: true, raw: 'بيتم توليد الأسئلة دلوقتي'),
        'بيتم توليد الأسئلة دلوقتي',
      );
    });

    test('drops codes, links, non-Arabic and the other door', () {
      expect(
        quizFileMemberNote(
            generate: false, raw: 'PDF_TEXT_LAYER_REJECTED|pdfjs'),
        isNull,
      );
      expect(
        quizFileMemberNote(generate: false, raw: 'شوف https://example.com/x'),
        isNull,
      );
      expect(
          quizFileMemberNote(generate: false, raw: 'processing pages'), isNull);
      expect(
        quizFileMemberNote(generate: true, raw: 'اكتمل استخراج الأسئلة'),
        isNull,
      );
      expect(
        quizFileMemberNote(generate: false, raw: 'بيتم توليد أسئلة جديدة'),
        isNull,
      );
      expect(quizFileMemberNote(generate: true, raw: '  '), isNull);
      expect(quizFileMemberNote(generate: true, raw: null), isNull);
    });
  });

  group('quizFileWaitingNote', () {
    test('reassures that a bigger file takes longer', () {
      expect(
        quizFileWaitingNote(
            generate: false, fileBytes: 1024, questionCount: 10),
        contains('كل ما الملف أكبر الوقت بيطول'),
      );
      expect(
        quizFileWaitingNote(
            generate: false, fileBytes: 6 * 1024 * 1024, questionCount: 10),
        contains('الملف كبير'),
      );
      expect(
        quizFileWaitingNote(generate: true, fileBytes: 1024, questionCount: 50),
        contains('العدد المطلوب كبير'),
      );
    });
  });

  test('quizFileBytesEqual compares content', () {
    expect(
      quizFileBytesEqual(
          Uint8List.fromList([1, 2]), Uint8List.fromList([1, 2])),
      isTrue,
    );
    expect(
      quizFileBytesEqual(
          Uint8List.fromList([1, 2]), Uint8List.fromList([1, 3])),
      isFalse,
    );
    expect(
      quizFileBytesEqual(Uint8List.fromList([1]), Uint8List.fromList([1, 2])),
      isFalse,
    );
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    String mode = 'literal',
    required QuizFilePicker pickFile,
    required QuizFileJobRunner runJob,
  }) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app(QuizFileProcessScreen(
      mode: mode,
      pickFile: pickFile,
      runJob: runJob,
    )));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'a refused replacement keeps the attached file and the '
      'retry picks again instead of starting the old file', (tester) async {
    final original = Uint8List.fromList([1, 2, 3]);
    var picks = 0;
    Uint8List? ranBytes;
    await pumpPage(
      tester,
      pickFile: () async {
        picks++;
        return picks == 1
            ? (name: 'امتحان.pdf', bytes: original)
            : (name: 'صورة.exe', bytes: Uint8List.fromList([9]));
      },
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async {
        ranBytes = bytes;
        return _job();
      },
    );

    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    expect(find.text('امتحان.pdf'), findsOneWidget);

    await tester.tap(find.text('تغيير الملف'));
    await tester.pumpAndSettle();

    // The valid file survived, the hero action is picking again, and
    // starting with the surviving file is an explicit second door.
    expect(find.text('امتحان.pdf'), findsOneWidget);
    expect(find.textContaining('لسه مرفق زي ما هو'), findsOneWidget);
    expect(find.text('إرفاق ملف تاني'), findsOneWidget);
    expect(find.text('ابدأ استخراج الأسئلة بالملف الحالي'), findsOneWidget);
    expect(ranBytes, isNull);

    await tester.tap(find.text('ابدأ استخراج الأسئلة بالملف الحالي'));
    await tester.pumpAndSettle();
    expect(identical(ranBytes, original), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a terminal job reported before a re-upload does not flip '
      'the page to processing', (tester) async {
    final gate = Completer<ExtractionJob>();
    await pumpPage(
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
        onJob(_job(status: 'error', message: 'رسالة المهمة القديمة'));
        onUploadProgress(0.5);
        return gate.future;
      },
    );

    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('بيترفع الملف...'), findsOneWidget);
    expect(find.textContaining('رسالة المهمة القديمة'), findsNothing);
    expect(find.textContaining('كل ما الملف أكبر الوقت بيطول'), findsOneWidget);

    gate.complete(_job());
    await tester.pumpAndSettle();
    expect(find.text('اتستخرج 1 سؤال'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      're-picking the same file after a failure keeps the byte '
      'instance the creator keys its retry reuse on', (tester) async {
    final seen = <Uint8List>[];
    var runs = 0;
    await pumpPage(
      tester,
      pickFile: () async =>
          (name: 'امتحان.pdf', bytes: Uint8List.fromList([4, 5, 6])),
      runJob: ({
        required fileName,
        required bytes,
        required mode,
        required questionCount,
        required onUploadProgress,
        required onJob,
      }) async {
        seen.add(bytes);
        runs++;
        if (runs == 1) throw StateError('watch dropped');
        return _job();
      },
    );

    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pumpAndSettle();
    expect(find.text('حاول تاني'), findsOneWidget);

    await tester.tap(find.text('تغيير الملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ استخراج الأسئلة'));
    await tester.pumpAndSettle();

    expect(seen, hasLength(2));
    expect(identical(seen[0], seen[1]), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'done states the count mismatch, questions dropped past '
      '200, and only member warnings', (tester) async {
    await pumpPage(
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
          _job(
        questions: [
          for (var i = 0; i < 201; i++)
            {
              'type': 'mcq',
              'text': 'سؤال رقم $i؟',
              'options': ['أ', 'ب'],
              'correctIndex': 0,
            },
        ],
        warnings: const [
          'PDF_TEXT_LAYER_REJECTED|pdfjs|10',
          'فيه صفحات اتقرأت كصور، راجع الأسئلة دي كويس.',
        ],
      ),
    );

    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ توليد الأسئلة'));
    await tester.pumpAndSettle();

    expect(find.textContaining('طلبت 10 سؤال، واللي وصل صالح 200'),
        findsOneWidget);
    expect(find.text('1 زيادة عن حد 200 ما اتحطش'), findsOneWidget);
    expect(find.textContaining('فيه صفحات اتقرأت كصور'), findsOneWidget);
    expect(find.textContaining('PDF_TEXT_LAYER_REJECTED'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('zero usable questions does not blame the file', (tester) async {
    await pumpPage(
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
          _job(questions: const []),
    );

    await tester.tap(find.text('إرفاق ملف'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ابدأ توليد الأسئلة'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('الخدمة ما رجّعتش أسئلة جديدة صالحة المرة دي'),
      findsOneWidget,
    );
    expect(find.text('حاول تاني'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
