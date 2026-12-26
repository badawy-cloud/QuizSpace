// The job the member started has to outlive the app. These tests hold the two
// halves of that: the id is written down and read back per account, and a job
// that finished while the app was closed lands its questions when the screen
// opens again - which is the case his complaint was about.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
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
    expect(find.textContaining('اتقرأ 2 سؤال'), findsOneWidget,
        reason: 'the questions from the closed run never reached the form');
    expect(find.textContaining(_fileName), findsWidgets,
        reason: 'the member was not told which file came back');
    expect(find.text('اختبار من الملف'), findsWidgets,
        reason: 'the title the file produced did not reach the form');
    // The id is spent once its questions are in the form.
    final stored = await const ExtractionJobStore().read(_member);
    expect(stored, isNull, reason: 'a finished job was left stored for next time');
  });

  testWidgets('a job still running says so and keeps its id', (tester) async {
    await _storeJob();
    final fake = _FakeExtraction(_job(status: 'processing'),
        watchThrowsStillRunning: true);

    await _open(tester, fake);

    expect(find.text(extractionKeepsRunningMessage), findsOneWidget);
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
