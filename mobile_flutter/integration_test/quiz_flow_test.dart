// The path that matters most, on a real device: a learner opens a quiz, picks
// an answer, moves on, submits, and sees the verdict.
//
// The quiz and the save are served by an in-memory repository, so the real
// solver screen, its state machine, its Arabic layout and its result screen all
// run, while nothing is fetched from or written to the live database. That
// keeps the check repeatable and leaves no test completions on the site.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'uat_frames.dart';

/// Answers from memory: no account, no network, no writes.
class OfflineRepository extends QuizSpaceRepository {
  OfflineRepository() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<QuizDetailModel> loadQuizDetails(String quizId) async => QuizDetailModel.fromMap({
        'id': quizId,
        'title': 'اختبار تجريبي على المحاكي',
        'description': 'بيت شغّل الواجهة من غير ما يلمس بيانات الموقع.',
        'category': 'عام',
        'time_limit': 0,
        'creator_name': 'Quiz Space',
        'total_plays': 12,
        'avg_rating': 4.6,
        // Four questions, one of each reading the review can show: a right
        // answer, a wrong one, an essay waiting for the creator, and a question
        // the server could not resolve a key for. A drive that answers only
        // multiple choice cannot prove what this build shipped.
        'questions': [
          {
            'question': 'إيه عاصمة مصر؟',
            'options': ['القاهرة', 'الإسكندرية', 'أسوان', 'بورسعيد'],
            'correctIndex': 0,
            'correctAnswer': 'القاهرة',
            'explanation': 'القاهرة هي العاصمة.',
          },
          {
            'question': 'كام ضلع في المثلث؟',
            'options': ['٣', '٤', '٥'],
            'correctIndex': 0,
            'correctAnswer': '٣',
          },
          {
            'question': 'اشرح دورة الماء في الطبيعة.',
            'type': 'essay',
            'options': <String>[],
            'correctIndex': -1,
            'correctAnswer': '',
          },
          {
            'question': 'إيه أكبر كوكب في المجموعة الشمسية؟',
            'options': ['المشتري', 'زحل', 'الأرض'],
            'correctIndex': -1,
            'correctAnswer': '',
          },
        ],
      });

  /// The screen asks the server for the verdict on each committed answer, so
  /// offline this stands in for it, answering from the same fixture the save
  /// scores with. Without it the call cannot land and the question stays
  /// unmarked, which is what the drive exists to catch.
  @override
  Future<QuizAnswerCheck?> checkAnswer({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async {
    final quiz = await loadQuizDetails(quizId);
    if (questionIndex < 0 || questionIndex >= quiz.questions.length) return null;
    final question = quiz.questions[questionIndex];
    // A question the payload carries no key for is unknown, not wrong: that is
    // the reading the review has to show, so the stand-in must say so too.
    final noKey = (question.correctIndex == null || question.correctIndex! < 0) &&
        question.correctAnswer.isEmpty;
    if (noKey) return null;
    // The real server answers with the reveal alongside the verdict; this
    // stand-in does the same from its own key.
    return QuizAnswerCheck(
      correct: question.isCorrectOption(selectedIndex),
      correctIndex: question.correctIndex,
      correctAnswer: question.correctAnswer,
      explanation: question.explanation,
    );
  }

  @override
  Future<Map<String, dynamic>> submitQuizAttempt({
    required String quizId,
    required List<String?> answers,
    int? rating,
    String feedback = '',
    String? clientAttemptKey,
    Map<int, String> essayAnswers = const {},
  }) async {
    final quiz = await loadQuizDetails(quizId);
    var score = 0;
    for (var i = 0; i < quiz.questions.length && i < answers.length; i++) {
      final answer = answers[i];
      if (answer == null) continue;
      final index = quiz.questions[i].options.indexOf(answer);
      if (index >= 0 && quiz.questions[i].isCorrectOption(index)) score += 1;
    }
    return {'score': score, 'total_questions': quiz.questions.length};
  }
}

Future<bool> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) return true;
  }
  return false;
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 700));
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('open a quiz, answer its questions, see the verdict', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: QsTheme.light(),
        home: QuizSolveScreen(repository: OfflineRepository(), quizId: 'uat-local-1'),
      ),
    );

    // The first question is on screen.
    expect(await pumpUntil(tester, find.text('السؤال 1 من 4')), isTrue, reason: 'the first question never rendered');
    expect(find.text('إيه عاصمة مصر؟'), findsWidgets);
    await tester.pump(const Duration(seconds: 1));
    // Android cannot read the Flutter surface for a screenshot until it has been
    // converted to an image view, and the conversion needs a pumped frame: the
    // binding throws on the first takeScreenshot without it.
    await uatConvertSurface(binding);
    await tester.pump(const Duration(milliseconds: 400));
    await uatShot(binding, '10-quiz-question');

    // One tap commits the answer and the screen says whether it was right.
    await tapVisible(tester, find.text('القاهرة'));
    expect(await pumpUntil(tester, find.text('الإجابة صحيحة')), isTrue, reason: 'the answer was not marked correct');
    await uatShot(binding, '11-quiz-answered');

    // Second question, answered wrong on purpose: the review must read «إجابة غير صحيحة».
    await tapVisible(tester, find.text('التالي'));
    expect(await pumpUntil(tester, find.text('السؤال 2 من 4')), isTrue, reason: 'the second question never rendered');
    await tapVisible(tester, find.text('٤'));
    // The solver says «الإجابة خاطئة»; the review later says «إجابة غير صحيحة». They are two
    // different strings in two different places, and asserting the review's wording here is what
    // failed the first run of this drive.
    expect(await pumpUntil(tester, find.text('الإجابة خاطئة')), isTrue, reason: 'the wrong answer was not marked wrong');
    await uatShot(binding, '12-quiz-wrong');

    // Third question is the essay: it takes typed text and is never graded on
    // the spot, so it has to read «في انتظار التصحيح» in the review.
    await tapVisible(tester, find.text('التالي'));
    expect(await pumpUntil(tester, find.text('السؤال 3 من 4')), isTrue, reason: 'the essay question never rendered');
    expect(find.text('سؤال مقالي — بيتصحح يدويًا'), findsWidgets, reason: 'the essay field badge is missing');
    await tester.enterText(find.byType(TextField).first, 'الماء بيتبخر من البحر وبعدين يتكثف ويرجع مطر.');
    await tester.pump(const Duration(milliseconds: 400));
    await uatShot(binding, '13-quiz-essay');

    // Fourth question carries no key: the server says unknown, not wrong.
    await tapVisible(tester, find.text('التالي'));
    expect(await pumpUntil(tester, find.text('السؤال 4 من 4')), isTrue, reason: 'the fourth question never rendered');
    await tapVisible(tester, find.text('المشتري'));
    await uatShot(binding, '14-quiz-no-key');

    await tapVisible(tester, find.text('إنهاء وحفظ'));

    // The verdict screen, with the score the repository returned.
    expect(
      await pumpUntil(tester, find.text('تهانينا! لقد أكملت الاختبار بنجاح'), timeout: const Duration(seconds: 90)),
      isTrue,
      reason: 'the verdict screen never rendered',
    );
    await tester.pump(const Duration(seconds: 1));
    await uatShot(binding, '15-quiz-verdict');

    // The review. It is a lazily built list, so each reading is checked by
    // dragging to it rather than expecting all four to exist in one frame, and
    // the scroll target is looked up fresh each time: an earlier version held one
    // finder across drags and failed with "Bad state: No element", which reported
    // a finder fault instead of a product one.
    await tapVisible(tester, find.text('مراجعة الإجابات'));
    // The host photographs the display here, so the frame shows what the tap
    // actually opened: the drive's own failure screenshot is taken after the
    // process is gone and only ever catches the launcher.
    await uatHoldFrame('quiz-after-review-tap');
    expect(await pumpUntil(tester, find.text('إجابة صحيحة')), isTrue, reason: 'the review never rendered');
    await tester.pump(const Duration(seconds: 1));
    await uatShot(binding, '16-quiz-review-top');

    Future<bool> dragUntilText(String text, {int steps = 8}) async {
      for (var i = 0; i < steps; i++) {
        if (find.text(text).evaluate().isNotEmpty) return true;
        await tester.drag(find.byType(ListView).first, const Offset(0, -320));
        await tester.pump(const Duration(milliseconds: 400));
      }
      return find.text(text).evaluate().isNotEmpty;
    }

    expect(await dragUntilText('إجابة غير صحيحة'), isTrue, reason: 'the wrong answer is not in the review');
    await uatShot(binding, '17-quiz-review-wrong');

    expect(await dragUntilText('في انتظار التصحيح'), isTrue,
        reason: 'the essay is not reading as waiting for a person');
    expect(
      find.text('الماء بيتبخر من البحر وبعدين يتكثف ويرجع مطر.'),
      findsWidgets,
      reason: 'the written answer is not shown back in the review',
    );
    await uatShot(binding, '18-quiz-review-essay');

    expect(await dragUntilText('مش متأكدين من الإجابة'), isTrue,
        reason: 'the keyless question is not reading as unknown');
    await uatShot(binding, '19-quiz-review-unknown');
  });
}
