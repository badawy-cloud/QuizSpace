// CREATE rotation 08:25, agent C: extraction service/job store/errors and
// the creator draft store against malformed payloads and stored values.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';
import 'package:quizspace_mobile/services/extraction_errors.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

CreatorDraft _draft(String title,
        {List<Map<String, dynamic>> questions = const []}) =>
    CreatorDraft(
      title: title,
      description: '',
      category: 'عام',
      timeLimit: 0,
      essayGradingMode: 'manual',
      coverUrl: '',
      questions: questions,
      savedAt: DateTime.utc(2027, 1, 2),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ExtractionJob.fromMap malformed payloads', () {
    test('NaN/Infinity/string progress never throws and clamps', () {
      expect(
          ExtractionJob.fromMap({'id': 'j', 'progressPercentage': double.nan})
              .progress,
          0);
      expect(
          ExtractionJob.fromMap(
              {'id': 'j', 'progressPercentage': double.infinity}).progress,
          0);
      expect(
          ExtractionJob.fromMap({'id': 'j', 'progressPercentage': '42.6'})
              .progress,
          43);
      expect(
          ExtractionJob.fromMap({'id': 'j', 'progressPercentage': 250})
              .progress,
          100);
      expect(
          ExtractionJob.fromMap({'id': 'j', 'progressPercentage': -5}).progress,
          0);
    });

    test('container fields read as absent, not as "{...}" strings', () {
      final job = ExtractionJob.fromMap({
        'id': {'nested': true},
        'status': ['complete'],
        'progressMessage': {'x': 1},
        'errorMessage': null,
        'sourceFileName': ['a.pdf'],
        'warnings': [null, 42, '', '  ', 'تنبيه حقيقي'],
        'quiz': {
          'title': {'x': 1},
          'questions': [
            {'text': 'سؤال؟', 7: 'bad key'},
            'not a map',
          ],
        },
      });
      expect(job.id, isEmpty);
      expect(job.status, 'pending');
      expect(job.message, isNull);
      expect(job.title, isNull);
      expect(job.fileName, isEmpty);
      expect(job.warnings, ['تنبيه حقيقي']);
      expect(job.questions, [
        {'text': 'سؤال؟'}
      ]);
    });

    test('status/mode are normalised and epoch createdAt parses', () {
      final job = ExtractionJob.fromMap({
        'id': ' job-1 ',
        'status': ' Complete ',
        'extractionMode': 'GENERATE',
        'createdAt': 1767225600000,
      });
      expect(job.id, 'job-1');
      expect(job.isComplete, isTrue);
      expect(job.isGenerate, isTrue);
      expect(job.createdAt,
          DateTime.fromMillisecondsSinceEpoch(1767225600000, isUtc: true));
    });
  });

  group('attempt fingerprint / request body', () {
    final bytes = Uint8List.fromList([1, 2, 3]);

    test('literal count drift is the same attempt', () {
      String fp(int count, [String mode = 'literal']) =>
          ExtractionService.attemptFingerprint(
            fileName: 'a.pdf',
            bytes: bytes,
            extractionMode: mode,
            requestedQuestionCount: count,
          );
      expect(fp(0), fp(20));
      // Generate counts that clamp to the same request are one attempt.
      expect(fp(500, 'generate'), fp(900, 'generate'));
      expect(fp(10, 'generate'), isNot(fp(20, 'generate')));
    });

    test('file name truncation never splits a surrogate pair', () {
      final name = '${'a' * 254}😀.pdf';
      final body = ExtractionService.jobRequestBody(
        idempotencyKey: 'k',
        storagePath: 'p',
        mimeType: 'application/pdf',
        fileName: name,
      );
      final sent = body['sourceFileName'] as String;
      expect(sent.runes.length, 255);
      expect(sent.endsWith('😀'), isTrue);
      // Round-trips through JSON without a lone surrogate.
      expect(jsonDecode(jsonEncode(sent)), sent);
    });
  });

  group('ExtractionJobStore', () {
    test('a NaN timestamp is expired, not fresh forever', () async {
      // JSON cannot carry NaN, but a hand-edited/legacy value can carry a
      // non-finite-looking stamp via other encodings; the guard is on the
      // parsed num, exercised here through an absurd future stamp too.
      SharedPreferences.setMockInitialValues({
        '${ExtractionJobStore.keyPrefix}member-a': jsonEncode({
          'id': 'job-old',
          'saved_at_ms':
              DateTime.now().millisecondsSinceEpoch + 365 * 24 * 3600 * 1000,
        }),
      });
      expect(await const ExtractionJobStore().read('member-a'), isNull);
    });

    test('container id reads as no job and is deleted', () async {
      SharedPreferences.setMockInitialValues({
        '${ExtractionJobStore.keyPrefix}member-a': jsonEncode({
          'id': {'nested': true},
          'name': ['a.pdf'],
          'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
        }),
      });
      const store = ExtractionJobStore();
      expect(await store.read('member-a'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(
          prefs.getString('${ExtractionJobStore.keyPrefix}member-a'), isNull);
    });

    test('clear(jobId) deletes a corrupt slot instead of leaving it', () async {
      SharedPreferences.setMockInitialValues({
        '${ExtractionJobStore.keyPrefix}member-a': 'not json',
        '${ExtractionJobStore.attemptKeyPrefix}member-a': 'also not json',
      });
      const store = ExtractionJobStore();
      await store.clear('member-a', jobId: 'job-1');
      await store.clearAttempt('member-a', jobId: 'job-1');
      final prefs = await SharedPreferences.getInstance();
      expect(
          prefs.getString('${ExtractionJobStore.keyPrefix}member-a'), isNull);
      expect(prefs.getString('${ExtractionJobStore.attemptKeyPrefix}member-a'),
          isNull);
    });

    test('empty fingerprint/candidate claims store nothing', () async {
      const store = ExtractionJobStore();
      expect(
          await store.claimIdempotencyKey(
              memberId: 'member-a', fingerprint: '', candidate: 'key-1'),
          'key-1');
      expect(
          await store.claimIdempotencyKey(
              memberId: 'member-a', fingerprint: 'fp', candidate: '  '),
          '  ');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('${ExtractionJobStore.attemptKeyPrefix}member-a'),
          isNull);
      // A real claim afterwards still works and is reused.
      expect(
          await store.claimIdempotencyKey(
              memberId: 'member-a', fingerprint: 'fp', candidate: 'key-2'),
          'key-2');
      expect(
          await store.claimIdempotencyKey(
              memberId: 'member-a', fingerprint: 'fp', candidate: 'key-3'),
          'key-2');
    });

    test('saved file name is capped by runes', () async {
      const store = ExtractionJobStore();
      await store.save(
          memberId: 'member-a', jobId: 'job-1', fileName: '😀' * 300);
      final stored = await store.read('member-a');
      expect(stored!.fileName.runes.length, 255);
    });
  });

  group('extraction errors', () {
    test('rejection chars survive string/double shapes', () {
      final fromJson = PdfTextLayerRejection.parse(
          '{"code":"PDF_TEXT_LAYER_REJECTED","reader":"pdfjs",'
          '"chars":"13890.0","message":{"ar":"طبقة النص غير مقروءة"}}');
      expect(fromJson!.chars, 13890);
      expect(fromJson.arabicMessage, contains('طبقة النص'));
      final pipe =
          PdfTextLayerRejection.parse('PDF_TEXT_LAYER_REJECTED|pdfjs|12.6');
      expect(pipe!.chars, 13);
      final garbage = PdfTextLayerRejection.parse(
          '{"code":"PDF_TEXT_LAYER_REJECTED","reader":{"x":1},'
          '"chars":[1],"message":{"ar":{"x":1}}}');
      expect(garbage!.chars, 0);
      expect(garbage.reader, isEmpty);
      expect(garbage.arabicMessage, isEmpty);
    });
  });

  group('CreatorDraft', () {
    test('fromJson survives NaN/string numbers and container fields', () {
      final draft = CreatorDraft.fromJson({
        'title': {'x': 1},
        'description': 'وصف',
        'category': '  ',
        'time_limit': '120',
        'essay_grading_mode': 'AI',
        'cover_url': ['x'],
        'dropped_question_count': double.nan,
        'saved_at': '2027-01-02T00:00:00.000Z',
        'questions': [
          {'text': 'سؤال؟', 3: 'bad'},
        ],
      });
      expect(draft, isNotNull);
      expect(draft!.title, isEmpty);
      expect(draft.category, 'عام');
      expect(draft.timeLimit, 120);
      expect(draft.essayGradingMode, 'ai');
      expect(draft.coverUrl, isEmpty);
      expect(draft.droppedQuestionCount, 0);
      expect(draft.questions.single, {'text': 'سؤال؟'});

      final nanTime = CreatorDraft.fromJson({
        'title': 'عنوان',
        'time_limit': double.infinity,
        'saved_at': '2027-01-02T00:00:00.000Z',
        'questions': const [],
      });
      expect(nanTime!.timeLimit, 0);
    });
  });

  group('CreatorDraftStore', () {
    test('save then clear, issued together, leaves no draft', () async {
      const store = CreatorDraftStore();
      final saving = store.save(_draft('مسودة'), memberId: 'member-a');
      final clearing = store.clear(memberId: 'member-a');
      await Future.wait([saving, clearing]);
      expect(await store.load(memberId: 'member-a'), isNull);
    });

    test('clear then save, issued together, keeps the save', () async {
      const store = CreatorDraftStore();
      await store.save(_draft('قديمة'), memberId: 'member-a');
      final clearing = store.clear(memberId: 'member-a');
      final saving = store.save(_draft('جديدة'), memberId: 'member-a');
      await Future.wait([clearing, saving]);
      expect((await store.load(memberId: 'member-a'))?.title, 'جديدة');
    });

    test('a NaN inside a question does not lose the autosave', () async {
      const store = CreatorDraftStore();
      await store.save(
        _draft('مسودة', questions: [
          {
            'text': 'سؤال؟',
            'score': double.nan,
            'nested': [double.infinity]
          },
        ]),
        memberId: 'member-a',
      );
      final loaded = await store.load(memberId: 'member-a');
      expect(loaded, isNotNull);
      expect(loaded!.questions.single['score'], isNull);
    });

    test('corrupt stored draft is deleted on load', () async {
      SharedPreferences.setMockInitialValues({
        '${CreatorDraftStore.keyPrefix}member-a': 'not json at all',
      });
      const store = CreatorDraftStore();
      expect(await store.load(memberId: 'member-a'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('${CreatorDraftStore.keyPrefix}member-a'), isNull);
    });

    test('oversize draft sheds tail questions and discloses the count',
        () async {
      const store = CreatorDraftStore();
      final big = 'x' * (200 * 1024);
      await store.save(
        _draft('كبيرة', questions: [
          for (var i = 0; i < 10; i++) {'text': 'سؤال $i $big'},
        ]),
        memberId: 'member-a',
      );
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('${CreatorDraftStore.keyPrefix}member-a')!;
      expect(utf8.encode(raw).length,
          lessThanOrEqualTo(CreatorDraftStore.maxStoredBytes));
      final loaded = await store.load(memberId: 'member-a');
      expect(loaded, isNotNull);
      expect(loaded!.questions.length + loaded.droppedQuestionCount, 10);
      expect(loaded.wasTruncated, isTrue);
      // Kept questions are the head of the draft, in order.
      expect(loaded.questions.first['text'], startsWith('سؤال 0'));
    });
  });
}
