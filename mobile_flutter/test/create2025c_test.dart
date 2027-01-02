// Create rotation, 3rd pass, slice C: a retry must watch the job its
// attempt already paid for instead of re-uploading; a definitive
// create refusal must not replay under the same idempotency key;
// worker payloads (huge stamps, codes/links in warnings, unbounded
// bodies, container upload fields) must not crash or leak; a
// cover-only draft is content; epoch-stamped drafts survive; and
// the file page honours a non-chip count, sanitises pick errors and
// reads nested option maps the way the creator does.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart'
    show MobileSessionException;
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_file_process_screen.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';
import 'package:quizspace_mobile/services/extraction_errors.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

ExtractionJob _job({
  String status = 'complete',
  List<Map<String, dynamic>> questions = const [
    {
      'type': 'mcq',
      'text': 'أي عضو يفرز الإنسولين؟',
      'options': ['الكبد', 'البنكرياس'],
      'correctIndex': 1,
    },
  ],
}) =>
    ExtractionJob(
      id: 'job-1',
      status: status,
      progress: 100,
      message: null,
      error: null,
      title: 'عنوان',
      questions: questions,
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

  group('bound job retry decision', () {
    test('running and complete bound jobs are watched, not re-uploaded', () {
      expect(boundExtractionJobAction(_job(status: 'processing')),
          BoundExtractionJobAction.watch);
      expect(boundExtractionJobAction(_job(status: 'complete')),
          BoundExtractionJobAction.watch);
      expect(boundExtractionJobAction(_job(status: 'pending')),
          BoundExtractionJobAction.watch);
    });

    test('a terminally failed bound job restarts fresh', () {
      expect(boundExtractionJobAction(_job(status: 'error')),
          BoundExtractionJobAction.restart);
      expect(boundExtractionJobAction(_job(status: 'cancelled')),
          BoundExtractionJobAction.restart);
    });
  });

  group('ExtractionJobStore bound attempt', () {
    const store = ExtractionJobStore();
    const member = 'member-1';
    const fingerprint = 'literal|0|3|aa-bb|file.pdf';

    Future<void> seedAttempt(Map<String, dynamic> attempt) async {
      SharedPreferences.setMockInitialValues({
        store.attemptKeyFor(member): jsonEncode(attempt),
      });
    }

    test('boundAttemptJobId answers only the exact fresh attempt', () async {
      await seedAttempt({
        'key': 'ext-1',
        'fingerprint': fingerprint,
        'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
        'job_id': 'job-9',
      });
      expect(
          await store.boundAttemptJobId(
              memberId: member, fingerprint: fingerprint),
          'job-9');
      expect(
          await store.boundAttemptJobId(
              memberId: member, fingerprint: 'literal|0|4|aa-bb|file.pdf'),
          isNull);
      expect(
          await store.boundAttemptJobId(
              memberId: 'other', fingerprint: fingerprint),
          isNull);
    });

    test('an expired or unbound attempt names no job', () async {
      await seedAttempt({
        'key': 'ext-1',
        'fingerprint': fingerprint,
        'saved_at_ms': DateTime.now()
            .subtract(const Duration(hours: 5))
            .millisecondsSinceEpoch,
        'job_id': 'job-9',
      });
      expect(
          await store.boundAttemptJobId(
              memberId: member, fingerprint: fingerprint),
          isNull);
      await seedAttempt({
        'key': 'ext-1',
        'fingerprint': fingerprint,
        'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      });
      expect(
          await store.boundAttemptJobId(
              memberId: member, fingerprint: fingerprint),
          isNull);
    });

    test('clearUnboundAttempt retires a refused key, never a bound one',
        () async {
      await seedAttempt({
        'key': 'ext-1',
        'fingerprint': fingerprint,
        'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      });
      await store.clearUnboundAttempt(
          memberId: member, idempotencyKey: 'ext-other');
      expect(
          await store.claimIdempotencyKey(
              memberId: member, fingerprint: fingerprint, candidate: 'ext-2'),
          'ext-1',
          reason: 'a different key must not clear this attempt');
      await store.clearUnboundAttempt(
          memberId: member, idempotencyKey: 'ext-1');
      expect(
          await store.claimIdempotencyKey(
              memberId: member, fingerprint: fingerprint, candidate: 'ext-2'),
          'ext-2',
          reason: 'after a definitive refusal the retry mints fresh');

      await seedAttempt({
        'key': 'ext-1',
        'fingerprint': fingerprint,
        'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
        'job_id': 'job-9',
      });
      await store.clearUnboundAttempt(
          memberId: member, idempotencyKey: 'ext-1');
      expect(
          await store.boundAttemptJobId(
              memberId: member, fingerprint: fingerprint),
          'job-9',
          reason: 'a bound attempt owns a paid job and stays');
    });

    test('bind refuses to destroy a corrupt fingerprint slot', () async {
      await seedAttempt({
        'key': 'ext-1',
        'fingerprint': {'nested': true},
        'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      });
      await store.bindAttemptJob(
          memberId: member, idempotencyKey: 'ext-1', jobId: 'job-9');
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(store.attemptKeyFor(member))!;
      expect(jsonDecode(raw)['fingerprint'], {'nested': true},
          reason: 'the slot is left as found, not rewritten empty');
    });

    test('an oversized stored key is replaced, an oversized job id not saved',
        () async {
      await seedAttempt({
        'key': 'x' * 600,
        'fingerprint': fingerprint,
        'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      });
      expect(
          await store.claimIdempotencyKey(
              memberId: member, fingerprint: fingerprint, candidate: 'ext-2'),
          'ext-2');
      SharedPreferences.setMockInitialValues({});
      await store.save(memberId: member, jobId: 'y' * 600);
      expect(await store.read(member), isNull);
    });
  });

  group('ExtractionJob.fromMap hardening', () {
    test('a huge epoch stamp reads as no stamp instead of throwing', () {
      final job = ExtractionJob.fromMap({
        'id': 'job-1',
        'status': 'processing',
        'createdAt': 1e20,
      });
      expect(job.createdAt, isNull);
      final sane = ExtractionJob.fromMap({
        'id': 'job-1',
        'status': 'processing',
        'createdAt': 1767225600000,
      });
      expect(sane.createdAt, isNotNull);
    });

    test('warnings, message, title and file name are gated and capped', () {
      final job = ExtractionJob.fromMap({
        'id': 'job-1',
        'status': 'complete',
        'progressMessage': 'processing PDF_TEXT_LAYER_REJECTED',
        'sourceFileName': 'م' * 400,
        'warnings': [
          'بعض الصفحات كانت صعبة القراءة',
          'بعض الصفحات كانت صعبة القراءة',
          'worker warning in English',
          'شوف https://example.com/secret?token=abc',
          'تحذير COSMO_SAVE_FAILED حصل',
          for (var i = 0; i < 10; i++) 'تنبيه رقم $i عن القراءة',
        ],
        'quiz': {
          'title': 'ع' * 500,
          'questions': const [],
        },
      });
      expect(job.message, isNull);
      expect(job.fileName.runes.length, 255);
      expect(job.title!.runes.length, 300);
      expect(job.warnings.length, 5);
      expect(job.warnings.first, 'بعض الصفحات كانت صعبة القراءة');
      expect(job.warnings.join(' '), isNot(contains('example.com')));
      expect(job.warnings.join(' '), isNot(contains('COSMO')));
      expect(job.warnings.join(' '), isNot(contains('English')));
    });

    test('an oversized job id reads as no id', () {
      final job = ExtractionJob.fromMap({'id': 'z' * 600, 'status': 'x'});
      expect(job.id, isEmpty);
    });
  });

  group('signed upload guard', () {
    test('accepts a plain https signed upload', () {
      final usable = ExtractionService.usableSignedUpload({
        'signed_url': 'https://storage.example.com/up?token=abc',
        'path': 'member/file.pdf',
      });
      expect(usable?.storagePath, 'member/file.pdf');
    });

    test('refuses containers, plaintext and relative urls', () {
      expect(
          ExtractionService.usableSignedUpload({
            'signed_url': {'nested': true},
            'path': 'member/file.pdf',
          }),
          isNull);
      expect(
          ExtractionService.usableSignedUpload({
            'signed_url': 'http://storage.example.com/up',
            'path': 'member/file.pdf',
          }),
          isNull);
      expect(
          ExtractionService.usableSignedUpload({
            'signed_url': '/relative/up',
            'path': {'nested': true},
          }),
          isNull);
      expect(
          ExtractionService.usableSignedUpload({
            'signed_url': 'https://user:pass@storage.example.com/up',
            'path': 'member/file.pdf',
          }),
          isNull);
    });
  });

  group('bounded worker body', () {
    test('reads a normal body', () async {
      final text = await ExtractionService.readBoundedWorkerBody(
        Stream.fromIterable([
          utf8.encode('{"ok":'),
          utf8.encode('true}'),
        ]),
      );
      expect(text, '{"ok":true}');
    });

    test('refuses past the cap as transient instead of buffering', () async {
      await expectLater(
        ExtractionService.readBoundedWorkerBody(
          Stream.fromIterable([
            List<int>.filled(600, 97),
            List<int>.filled(600, 97),
          ]),
          maxBytes: 1024,
        ),
        throwsA(isA<MobileSessionException>()
            .having((e) => e.transient, 'transient', isTrue)),
      );
    });
  });

  group('extraction error copy', () {
    test('a page-long Arabic payload is not a member sentence', () {
      expect(memberFacingExtractionError('حصلت مشكلة ${'في القراءة ' * 200}'),
          extractionUnknownFailureMessage);
    });

    test('the worker Arabic sentence carrying a code is not echoed', () {
      final raw = jsonEncode({
        'code': 'PDF_TEXT_LAYER_REJECTED',
        'reader': 'pdfjs',
        'chars': 1e20,
        'message': {
          'ar': 'طبقة النص مش مقروءة PDF_TEXT_LAYER_REJECTED',
        },
      });
      expect(memberFacingExtractionError(raw), extractionTextLayerMessage);
      expect(PdfTextLayerRejection.parse(raw)!.chars, 100000000);
    });

    test('generation keeps the quota fact in either word order', () {
      final message = generationFacingFileError(
          'خلصت استخدامات الملفات النهاردة (استخراج أو توليد من ملف).');
      expect(message, contains('خلصت استخدامات الملفات'));
      expect(message, contains('توليد أو استخراج'));
    });

    test('pick errors: member Arabic passes, platform English does not', () {
      expect(memberFacingFilePickError('الملف ده مش متاح دلوقتي'),
          'الملف ده مش متاح دلوقتي');
      expect(memberFacingFilePickError('PlatformException(file_picker)'),
          'تعذر قراءة الملف من الجهاز. جرّب ملفًا آخر.');
      expect(memberFacingFilePickError(null),
          'تعذر قراءة الملف من الجهاز. جرّب ملفًا آخر.');
    });

    test('warnings gate drops secrets and caps length', () {
      expect(memberFacingExtractionWarning('تنبيه bearer abc123 عن الملف'),
          isNull);
      final capped =
          memberFacingExtractionWarning('تنبيه ${'عن القراءة ' * 100}');
      expect(capped!.runes.length, 320);
      expect(capped, endsWith('…'));
    });
  });

  group('creator draft store', () {
    test('a cover-only draft is content worth restoring', () {
      final draft = CreatorDraft(
        title: '',
        description: '',
        category: 'عام',
        timeLimit: 0,
        essayGradingMode: 'manual',
        coverUrl: 'https://example.com/cover.png',
        questions: const [],
        savedAt: DateTime.now(),
      );
      expect(draft.hasContent, isTrue);
    });

    test('an epoch-milliseconds stamp restores instead of deleting', () {
      final draft = CreatorDraft.fromJson({
        'title': 'اختبار',
        'questions': const [],
        'saved_at': 1767225600000,
        'dropped_question_count': 999999999,
      });
      expect(draft, isNotNull);
      expect(draft!.droppedQuestionCount, 100000);
    });

    test('a cyclic question map autosaves instead of overflowing', () async {
      SharedPreferences.setMockInitialValues({});
      const store = CreatorDraftStore();
      final cyclic = <String, dynamic>{'type': 'mcq', 'text': 'سؤال؟'};
      cyclic['self'] = cyclic;
      await store.save(
        CreatorDraft(
          title: 'اختبار',
          description: '',
          category: 'عام',
          timeLimit: 0,
          essayGradingMode: 'manual',
          coverUrl: '',
          questions: [cyclic],
          savedAt: DateTime.now(),
        ),
        memberId: 'member-1',
      );
      final loaded = await store.load(memberId: 'member-1');
      expect(loaded, isNotNull);
      expect(loaded!.questions.single['text'], 'سؤال؟');
    });
  });

  group('file process screen', () {
    test('member note drops tokens and caps length', () {
      expect(
          quizFileMemberNote(
              generate: false, raw: 'بيتقرأ الملف bearer abc123 دلوقتي'),
          isNull);
      final note = quizFileMemberNote(
          generate: false, raw: 'بيتقرأ ${'الملف ' * 200}دلوقتي');
      expect(note!.runes.length, 320);
    });

    testWidgets('a non-chip initial count is honoured on start',
        (tester) async {
      int? askedCount;
      await tester.pumpWidget(_app(QuizFileGenerationScreen(
        initialQuestionCount: 30,
        pickFile: () async =>
            (name: 'شرح.pdf', bytes: Uint8List.fromList([1, 2, 3])),
        runJob: ({
          required fileName,
          required bytes,
          required mode,
          required questionCount,
          required onUploadProgress,
          required onJob,
        }) async {
          askedCount = questionCount;
          return _job();
        },
      )));
      await tester.tap(find.text('إرفاق ملف'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ابدأ توليد الأسئلة'));
      await tester.pumpAndSettle();
      expect(askedCount, 30);
    });

    testWidgets('nested option maps summarise like the creator keeps them',
        (tester) async {
      await tester.pumpWidget(_app(QuizFileExtractionScreen(
        pickFile: () async =>
            (name: 'أسئلة.pdf', bytes: Uint8List.fromList([1, 2, 3])),
        runJob: ({
          required fileName,
          required bytes,
          required mode,
          required questionCount,
          required onUploadProgress,
          required onJob,
        }) async =>
            _job(questions: [
          {
            'type': 'mcq',
            'text': {'text': 'أي عضو يفرز الإنسولين؟'},
            'options': [
              {'text': 'الكبد'},
              {'label': 'البنكرياس'},
            ],
            'correctIndex': double.infinity,
            'correctAnswer': {'text': 'البنكرياس'},
          },
        ]),
      )));
      await tester.tap(find.text('إرفاق ملف'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ابدأ استخراج الأسئلة'));
      await tester.pumpAndSettle();
      expect(find.textContaining('اتستخرج 1 سؤال'), findsOneWidget);
      expect(find.textContaining('محتاج مراجعة'), findsNothing);
      expect(find.textContaining('{text:'), findsNothing);
    });

    testWidgets('a picker platform error never reaches the screen raw',
        (tester) async {
      await tester.pumpWidget(_app(QuizFileExtractionScreen(
        pickFile: () async => throw const MobileSessionException(
            'PlatformException(file_picker, read failed)'),
        runJob: ({
          required fileName,
          required bytes,
          required mode,
          required questionCount,
          required onUploadProgress,
          required onJob,
        }) async =>
            _job(),
      )));
      await tester.tap(find.text('إرفاق ملف'));
      await tester.pumpAndSettle();
      expect(find.textContaining('تعذر قراءة الملف من الجهاز'), findsWidgets);
      expect(find.textContaining('PlatformException'), findsNothing);
    });
  });
}
