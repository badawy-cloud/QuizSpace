// Create-round safety (2027-01-01): async landings never overwrite a
// newer draft, a stale restore card cannot destroy newer autosaved
// work, empty/options-only autosaves do not delete the stored draft,
// TF shows two options with a remapped key, blank-marked keys are
// never silently re-keyed, and an exact count/type request is not
// silently published as something else.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _member = 'member-safety';

QuizSpaceRepository _repo() => QuizSpaceRepository(
      supabaseUrl: 'https://offline.invalid',
      supabaseAnonKey: 'offline',
    );

class _FakeExtraction extends ExtractionService {
  _FakeExtraction({this.fetchFuture}) : super(repository: _repo());

  final Future<ExtractionJob>? fetchFuture;

  @override
  String get memberId => _member;

  @override
  Future<ExtractionJob> fetchJob(String jobId, {String? token}) =>
      fetchFuture ??
      Future.value(
        const ExtractionJob(
          id: 'job-1',
          status: 'error',
          progress: 0,
          message: null,
          error: 'x',
          title: null,
          questions: [],
        ),
      );
}

class _PublishingRepository extends QuizSpaceRepository {
  _PublishingRepository()
      : super(
          supabaseUrl: 'https://offline.invalid',
          supabaseAnonKey: 'offline',
        );

  var creates = 0;

  @override
  Future<QuizDetailModel> createQuiz({
    required String title,
    required String description,
    required String category,
    required List<Map<String, dynamic>> questions,
    int timeLimit = 0,
    String essayGradingMode = 'manual',
    String coverUrl = '',
    String? classroomId,
  }) async {
    creates++;
    return QuizDetailModel(
      id: 'quiz-1',
      title: title,
      description: description,
      questions: const [],
      category: category,
      timeLimit: timeLimit,
      creatorName: 'أنا',
      totalPlays: 0,
      averageRating: 0,
    );
  }
}

Future<void> _open(
  WidgetTester tester, {
  ExtractionService? extraction,
  QuizSpaceRepository? repository,
  GeneratedQuizResult? initialGenerated,
  Future<void> Function(String quizId)? classifier,
}) async {
  tester.view.physicalSize = const Size(390 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        body: QuizCreatorScreen(
          repository: repository ?? _repo(),
          extractionService: extraction ?? _FakeExtraction(),
          initialGenerated: initialGenerated,
          classifier: classifier,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapManual(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('كتابة الأسئلة بنفسي'),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(find.text('كتابة الأسئلة بنفسي'));
  await tester.pump(const Duration(milliseconds: 500));
}

CreatorDraft _storedDraft(String title) => CreatorDraft(
      title: title,
      description: '',
      category: 'عام',
      timeLimit: 0,
      essayGradingMode: 'manual',
      coverUrl: '',
      questions: const [
        {
          'type': 'mcq',
          'text': 'سؤال قديم؟',
          'options': ['أ', 'ب'],
          'correctIndex': 0,
        },
      ],
      savedAt: DateTime(2027, 1, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('question draft key safety', () {
    test('MCQ to TF remaps to صح/خطأ and back restores options and key', () {
      final draft = QuizQuestionDraft();
      draft.question.text = 'سؤال؟';
      draft.options[0].text = 'أ';
      draft.options[1].text = 'ب';
      draft.options[2].text = 'ج';
      draft.options[3].text = 'د';
      draft.correctIndex = 2;

      draft.setType('tf');
      expect(draft.visibleOptionCount, 2);
      expect(draft.options[0].text, 'صح');
      expect(draft.options[1].text, 'خطأ');
      // The old key named ج, which صح/خطأ cannot carry: flagged, not
      // silently folded onto صح as a publishable key.
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);

      draft.setType('mcq');
      expect(
        draft.options.map((option) => option.text),
        ['أ', 'ب', 'ج', 'د'],
      );
      expect(draft.correctIndex, 2);
      expect(draft.keyNeedsReview, isFalse);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });

    test('a TF key on خطأ survives the type round trip', () {
      final draft = QuizQuestionDraft(optionCount: 2, type: 'tf');
      draft.question.text = 'سؤال؟';
      draft.options[0].text = 'صح';
      draft.options[1].text = 'خطأ';
      draft.correctIndex = 1;
      draft.setType('mcq');
      expect(draft.options.length, greaterThanOrEqualTo(4));
      expect(draft.correctIndex, 1);
      draft.setType('tf');
      expect(draft.correctIndex, 1);
      expect(draft.keyNeedsReview, isFalse);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });

    test('a key marked on a blank option round-trips un-rekeyed', () {
      final draft = QuizQuestionDraft();
      draft.question.text = 'سؤال؟';
      draft.options[0].text = 'أ';
      draft.options[2].text = 'ج';
      draft.correctIndex = 1;
      final map = draft.toMap();
      expect(map['options'], ['أ', '', 'ج']);
      expect(map['correctIndex'], 1);
      final restored = QuizQuestionDraft.fromMap(map);
      expect(restored.correctIndex, 1);
      expect(restored.options[1].text, '');
      expect(restored.keyNeedsReview, isTrue);
      expect(restored.isComplete, isFalse);
      draft.dispose();
      restored.dispose();
    });

    test('TF with extra options counts the cut and flags an extra key', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'tf',
        'text': 'سؤال؟',
        'options': ['صح', 'خطأ', 'يمكن'],
        'correctIndex': 2,
        'correctAnswer': 'يمكن',
      });
      expect(draft.visibleOptionCount, 2);
      expect(draft.options.map((option) => option.text), ['صح', 'خطأ']);
      expect(draft.droppedOptionCount, 1);
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);
      draft.dispose();
    });

    test('more than eight options are counted, key past them flagged', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['1', '2', '3', '4', '5', '6', '7', '8', '9'],
        'correctIndex': 8,
        'correctAnswer': '9',
      });
      expect(draft.options.length, 8);
      expect(draft.droppedOptionCount, 1);
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.correctIndex, lessThan(draft.options.length));
      draft.dispose();
    });
  });

  testWidgets('typing over a restore card hides it and autosaves the new work',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await const CreatorDraftStore()
        .save(_storedDraft('مسودة قديمة'), memberId: _member);
    await _open(tester);
    expect(find.textContaining('مسودة قديمة'), findsWidgets);

    await _tapManual(tester);
    tester
        .widget<QuizCreatorForm>(find.byType(QuizCreatorForm))
        .titleController
        .text = 'مسودةجديدة';
    await tester.pump(const Duration(milliseconds: 300));
    // The stale card is gone: restore/discard can no longer destroy
    // the newer work.
    expect(find.text('استعدها'), findsNothing);

    final form = tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
    expect(form.titleController.text, 'مسودةجديدة');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    final stored =
        await const CreatorDraftStore().load(memberId: _member);
    expect(stored?.title, 'مسودةجديدة');
  });

  testWidgets('leaving with an empty form does not delete the stored draft',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await const CreatorDraftStore()
        .save(_storedDraft('مسودة محفوظة'), memberId: _member);
    await _open(tester);
    expect(find.textContaining('مسودة محفوظة'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
    final stored =
        await const CreatorDraftStore().load(memberId: _member);
    expect(stored?.title, 'مسودة محفوظة');
  });

  testWidgets('dispose flushes an options-only draft instead of deleting it',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _open(
      tester,
      initialGenerated: const GeneratedQuizResult(
        title: 'اختبار',
        description: '',
        questions: [
          GeneratedQuestionData(
            text: 'سؤال؟',
            type: 'mcq',
            options: ['أ', 'ب'],
            correctIndex: 1,
          ),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final form = tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
    // Title and question text cleared; only the filled options remain
    // — content the store's hasContent cannot see on its own.
    form.titleController.clear();
    form.questions.first.question.clear();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
    final stored =
        await const CreatorDraftStore().load(memberId: _member);
    expect(stored, isNotNull);
    expect(stored!.questions.first['options'], ['أ', 'ب']);
  });

  testWidgets('a resumed job landing after typing is held, not overwritten',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await const ExtractionJobStore()
        .save(memberId: _member, jobId: 'job-1', fileName: 'ملف.pdf');
    final fetch = Completer<ExtractionJob>();
    await _open(
      tester,
      extraction: _FakeExtraction(fetchFuture: fetch.future),
    );

    await _tapManual(tester);
    await tester.enterText(find.byType(TextFormField).first, 'شغلي أنا');
    await tester.pump(const Duration(milliseconds: 200));

    fetch.complete(
      const ExtractionJob(
        id: 'job-1',
        status: 'complete',
        progress: 100,
        message: null,
        error: null,
        title: 'من الملف',
        fileName: 'ملف.pdf',
        questions: [
          {
            'text': 'سؤال من الملف؟',
            'options': ['أ', 'ب'],
            'correctIndex': 0,
          },
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Held behind an explicit choice; the typed title stands.
    expect(find.text('حطها في المسودة'), findsOneWidget);
    final form = tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
    expect(form.titleController.text, 'شغلي أنا');
    expect(
      form.questions.map((q) => q.question.text),
      isNot(contains('سؤال من الملف؟')),
    );

    await tester.tap(find.text('حطها في المسودة'));
    await tester.pump(const Duration(milliseconds: 500));
    final landed =
        tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
    expect(
      landed.questions.map((q) => q.question.text),
      contains('سؤال من الملف؟'),
    );
    final stored = await const ExtractionJobStore().read(_member);
    expect(stored, isNull);
  });

  testWidgets('a short exact-count result is disclosed and needs acceptance',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _open(
      tester,
      initialGenerated: const GeneratedQuizResult(
        title: 'اختبار',
        description: '',
        requestedCount: 3,
        partial: true,
        questions: [
          GeneratedQuestionData(
            text: 'سؤال؟',
            type: 'mcq',
            options: ['أ', 'ب'],
            correctIndex: 0,
          ),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('طلبت 3 سؤال'), findsWidgets);
    expect(find.text('اعتمد العدد والأنواع الحالية'), findsOneWidget);

    await tester.tap(find.text('اعتمد العدد والأنواع الحالية'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('اعتمد العدد والأنواع الحالية'), findsNothing);
  });

  testWidgets('cleanup failure after publish is not a save failure',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _PublishingRepository();
    await _open(
      tester,
      repository: repository,
      classifier: (_) async => throw StateError('classify down'),
      initialGenerated: const GeneratedQuizResult(
        title: 'اختبار جاهز',
        description: '',
        questions: [
          GeneratedQuestionData(
            text: 'سؤال؟',
            type: 'mcq',
            options: ['أ', 'ب'],
            correctIndex: 0,
          ),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    // Questions step -> settings -> review -> publish.
    await tester.tap(find.text('التالي'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('التالي'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('حفظ ونشر الاختبار'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 800));

    expect(repository.creates, 1);
    expect(find.textContaining('تم نشر'), findsWidgets);
    expect(find.textContaining('تعذر حفظ الاختبار'), findsNothing);
    await tester.tap(find.text('تمام'));
    await tester.pump(const Duration(milliseconds: 500));
    // Back at the chooser for the next quiz, published exactly once.
    expect(repository.creates, 1);
    expect(find.text('إنشاء اختبار'), findsWidgets);
  });
}
