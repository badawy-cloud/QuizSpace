// The job the member started has to outlive the app. These tests hold the two
// halves of that: the id is written down and read back per account, and a job
// that finished while the app was closed lands its questions when the screen
// opens again - which is the case his complaint was about.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_creation_screens.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/services/extraction_errors.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _member = 'member-abc';
const String _fileName = 'دورة الماء في الطبيعة.pdf';
const String _question = 'إيه اللي بيحصل للماء لما الشمس تسخنه؟';

ExtractionJob _job({
  required String status,
  List<Map<String, dynamic>> questions = const [],
  String? error,
  Duration age = Duration.zero,
}) =>
    ExtractionJob(
      id: 'job-1',
      status: status,
      progress: status == 'complete' ? 100 : 20,
      message: status == 'complete' ? null : 'بيتم قراءة الصفحات...',
      error: error,
      title: 'اختبار من الملف',
      questions: questions,
      fileName: _fileName,
      createdAt: DateTime.now().subtract(age),
    );

class _FakeExtraction extends ExtractionService {
  _FakeExtraction(this.job, {this.watchThrowsStillRunning = false})
      : super(
          repository: QuizSpaceRepository(
            supabaseUrl: 'https://offline.invalid',
            supabaseAnonKey: 'offline',
          ),
        );

  final ExtractionJob job;
  final bool watchThrowsStillRunning;
  int fetches = 0;

  @override
  String get memberId => _member;

  @override
  Future<ExtractionJob> fetchJob(String jobId, {String? token}) async {
    fetches += 1;
    return job;
  }

  @override
  Future<ExtractionJob> watch({
    required ExtractionJob job,
    required void Function(ExtractionJob job) onJob,
    Duration budget = const Duration(minutes: 6),
  }) async {
    if (watchThrowsStillRunning) {
      throw ExtractionStillRunning(jobId: job.id, fileName: job.fileName);
    }
    onJob(job);
    return job;
  }
}

Future<void> _storeJob() async {
  SharedPreferences.setMockInitialValues({});
  await const ExtractionJobStore()
      .save(memberId: _member, jobId: 'job-1', fileName: _fileName);
}

Future<void> _open(WidgetTester tester, ExtractionService extraction) async {
  tester.view.physicalSize = const Size(390 * 3, 900 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    locale: const Locale('ar'),
    builder: (context, child) => Directionality(
      textDirection: TextDirection.rtl,
      child: child ?? const SizedBox.shrink(),
    ),
    home: Scaffold(
      body: QuizCreatorScreen(
        repository: QuizSpaceRepository(
          supabaseUrl: 'https://offline.invalid',
          supabaseAnonKey: 'offline',
        ),
        extractionService: extraction,
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('a job that finished while the app was closed lands its questions',
      (tester) async {
    await _storeJob();
    final fake = _FakeExtraction(_job(status: 'complete', questions: [
      {'text': _question, 'options': ['بيتبخر', 'بيتجمد', 'بيختفي'], 'correctIndex': 0},
      {'text': 'الماء بيتجمد عند كام؟', 'options': ['0', '100'], 'correctIndex': 0},
    ]));

    await _open(tester, fake);

    expect(fake.fetches, 1, reason: 'the stored job was never read back');
    // The wizard is what the member is looking at, so it is what the test reads:
    // the questions the closed run produced, and the note that says where they
    // came from. Asserting on the tree alone would depend on which step happens
    // to be open, and the point here is the data, not the step.
    final form = tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
    final questions = form.questions
        .map((question) => question.question.text.trim())
        .where((text) => text.isNotEmpty)
        .toList();
    expect(questions, contains(_question),
        reason: 'the questions from the closed run never reached the form');
    expect(questions.length, 2);
    expect(form.extractionNote ?? '', contains('اتستخرج 2 سؤال موجود'),
        reason: 'the member was not told what came back');
    expect(form.extractionNote ?? '', contains(_fileName),
        reason: 'the member was not told which file came back');
    expect(form.titleController.text, 'اختبار من الملف',
        reason: 'the title the file produced did not reach the form');
    // The id is spent once its questions are in the form.
    final stored = await const ExtractionJobStore().read(_member);
    expect(stored, isNull, reason: 'a finished job was left stored for next time');
  });

  testWidgets('a completed job older than retention still lands its questions',
      (tester) async {
    await _storeJob();
    final fake = _FakeExtraction(_job(
      status: 'complete',
      questions: [
        {'text': _question, 'options': ['بيتبخر', 'بيتجمد'], 'correctIndex': 0},
      ],
      age: const Duration(hours: 4),
    ));

    await _open(tester, fake);

    // The questions are in the completed job itself; the uploaded
    // file's 3-hour retention no longer matters, so paid work is
    // not thrown away for being read late.
    final form = tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
    expect(
        form.questions
            .map((question) => question.question.text.trim())
            .where((text) => text.isNotEmpty),
        contains(_question),
        reason: 'a completed job must land even past the file retention');
    final stored = await const ExtractionJobStore().read(_member);
    expect(stored, isNull, reason: 'a landed job should not be resumed again');
  });

  testWidgets('an unfinished job older than retention is dropped, not resumed',
      (tester) async {
    await _storeJob();
    final fake = _FakeExtraction(_job(
      status: 'processing',
      age: const Duration(hours: 4),
    ));

    await _open(tester, fake);

    expect(find.byType(QuizCreationChooserScreen), findsOneWidget);
    expect(find.text(extractionJobExpiredMessage), findsWidgets,
        reason: 'the member has to be told the file expired and to upload again');
    final stored = await const ExtractionJobStore().read(_member);
    expect(stored, isNull, reason: 'an expired job should not be resumed again');
  });

  testWidgets('a job inside the retention window still resumes', (tester) async {
    await _storeJob();
    final fake = _FakeExtraction(_job(
      status: 'complete',
      questions: [
        {'text': _question, 'options': ['بيتبخر', 'بيتجمد'], 'correctIndex': 0},
      ],
      age: const Duration(hours: 2),
    ));

    await _open(tester, fake);

    final form = tester.widget<QuizCreatorForm>(find.byType(QuizCreatorForm));
    expect(
        form.questions
            .map((question) => question.question.text.trim())
            .where((text) => text.isNotEmpty),
        contains(_question),
        reason: 'a file from two hours ago is still there and must come back');
  });

  testWidgets('a job still running says so and keeps its id', (tester) async {
    await _storeJob();
    final fake = _FakeExtraction(_job(status: 'processing'),
        watchThrowsStillRunning: true);

    await _open(tester, fake);

    // Still running: the chooser carries the running file card, named,
    // with the keeps-running note, until its questions land.
    expect(find.byType(QuizCreationChooserScreen), findsOneWidget);
    expect(find.text(_fileName), findsWidgets);
    expect(find.text(extractionKeepsRunningMessage), findsOneWidget,
        reason: 'the member was not told the file is still being read');
    final stored = await const ExtractionJobStore().read(_member);
    expect(stored?.id, 'job-1',
        reason: 'the id has to survive, or the work is paid for twice');
  });

  testWidgets('a failed job says what went wrong and clears the id',
      (tester) async {
    await _storeJob();
    final fake = _FakeExtraction(_job(
      status: 'error',
      error: 'PDF_TEXT_LAYER_REJECTED|pdfjs|13890',
    ));

    await _open(tester, fake);

    expect(find.textContaining('طبقة النص'), findsOneWidget,
        reason: 'the member has to read what is wrong with the file');
    expect(find.textContaining('PDF_TEXT_LAYER_REJECTED'), findsNothing,
        reason: 'our vocabulary must not reach the screen');
    final stored = await const ExtractionJobStore().read(_member);
    expect(stored, isNull, reason: 'a failed job should not be resumed');
  });
}
