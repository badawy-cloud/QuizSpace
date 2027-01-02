import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/parity_depth_models.dart';
import 'package:quizspace_mobile/screens/error_bank_screen.dart';
import 'package:quizspace_mobile/screens/mock_exam_screen.dart';

MockExamQuestion _q(String text, List<String> options) => MockExamQuestion(
      key: text,
      quizTitle: '',
      text: text,
      options: options,
    );

ErrorBankItem _item(
  String id, {
  DateTime? resolvedAt,
  String correctAnswer = 'صح',
  List<String> options = const ['صح', 'غلط'],
}) =>
    ErrorBankItem(
      id: id,
      quizId: 'quiz-1',
      quizTitle: 'اختبار',
      questionId: 'q-$id',
      questionText: 'سؤال $id',
      options: options,
      userAnswer: 'غلط',
      correctAnswer: correctAnswer,
      mistakeCount: 1,
      resolvedAt: resolvedAt,
    );

void main() {
  group('mock exam clock', () {
    test('moving the device clock back gains no time', () {
      final start = DateTime(2027, 1, 2, 8);
      // Wall clock says 9 minutes left (set back), stopwatch says the
      // full 10 minutes are spent: the exam is over.
      expect(
        mockExamSecondsLeft(
          deadline: start.add(const Duration(minutes: 10)),
          now: start.add(const Duration(minutes: 1)),
          elapsed: const Duration(minutes: 10),
          durationSeconds: 600,
        ),
        0,
      );
    });

    test('background wall time still counts', () {
      final start = DateTime(2027, 1, 2, 8);
      expect(
        mockExamSecondsLeft(
          deadline: start.add(const Duration(minutes: 10)),
          now: start.add(const Duration(minutes: 9)),
          elapsed: const Duration(minutes: 2),
          durationSeconds: 600,
        ),
        60,
      );
    });

    test('never negative', () {
      final start = DateTime(2027, 1, 2, 8);
      expect(
        mockExamSecondsLeft(
          deadline: start,
          now: start.add(const Duration(hours: 1)),
          elapsed: const Duration(hours: 2),
          durationSeconds: 600,
        ),
        0,
      );
    });
  });

  group('mock exam answers by position', () {
    final questions = [
      _q('أ؟', ['1', '2']),
      _q('ب؟', ['1', '2', '3']),
      _q('ج؟', ['1', '2']),
    ];

    test('out-of-range picks are blanks, not answered', () {
      expect(mockExamUnansweredCount(questions, {0: 1, 1: 99, 2: -1}), 2);
      expect(mockExamAnswerValid(questions, {1: 2}, 1), isTrue);
      expect(mockExamAnswerValid(questions, {5: 0}, 5), isFalse);
    });

    test('payload sends -1 for missing or invalid picks', () {
      expect(
        mockExamAnswerPayload(questions, {0: 0, 1: 7}),
        [0, -1, -1],
      );
    });
  });

  group('mock exam subjects sanitize', () {
    test('duplicates merge by max, sentinel and negatives dropped', () {
      final result = mockExamSanitizeSubjects(
        const [
          MockExamSubject(subject: 'تشريح', quizCount: 2, questionCount: 10),
          MockExamSubject(subject: 'تشريح', quizCount: 3, questionCount: 14),
          MockExamSubject(subject: '__all__', quizCount: 9, questionCount: 99),
          MockExamSubject(subject: '  ', quizCount: 1, questionCount: 5),
          MockExamSubject(subject: 'أدوية', quizCount: -1, questionCount: -4),
        ],
        0,
      );
      expect(result.subjects.map((s) => s.subject), ['تشريح', 'أدوية']);
      expect(result.subjects.first.questionCount, 14);
      expect(result.subjects.last.questionCount, 0);
      // all-count contradicting its subjects is raised to their sum.
      expect(result.allCount, 14);
    });

    test('a larger honest all-count is kept', () {
      final result = mockExamSanitizeSubjects(
        const [
          MockExamSubject(subject: 'تشريح', quizCount: 1, questionCount: 10),
        ],
        40,
      );
      expect(result.allCount, 40);
    });
  });

  group('mock exam result counts', () {
    test('buckets cannot exceed the total together', () {
      final counts = mockExamDisplayCounts(
        const MockExamResult(
          total: 10,
          correct: 8,
          wrong: 8,
          unanswered: 8,
          percent: 80,
          review: [],
        ),
      );
      expect(counts.correct, 8);
      expect(counts.wrong, 2);
      expect(counts.unanswered, 0);
    });

    test('negatives floor at zero', () {
      final counts = mockExamDisplayCounts(
        const MockExamResult(
          total: -3,
          correct: -1,
          wrong: -2,
          unanswered: -1,
          percent: 0,
          review: [],
        ),
      );
      expect(counts.total, 0);
      expect(counts.correct + counts.wrong + counts.unanswered, 0);
    });

    test('paper answer key stops at the last question', () {
      final text = mockExamPaperText(
        questions: [_q('س؟', ['أ', 'ب'])],
        result: const MockExamResult(
          total: 1,
          correct: 1,
          wrong: 0,
          unanswered: 0,
          percent: 100,
          review: [
            MockExamReviewItem(
              correct: true,
              pickedIndex: 0,
              correctIndex: 0,
              explanation: '',
            ),
            MockExamReviewItem(
              correct: true,
              pickedIndex: 1,
              correctIndex: 1,
              explanation: '',
            ),
          ],
        ),
      );
      expect(text, contains('1: أ'));
      expect(text, isNot(contains('2: ب')));
    });
  });

  group('error bank visible items', () {
    test('resolved, blank-id, duplicate and already-resolved rows drop', () {
      final items = [
        _item('a'),
        _item('a'),
        _item(''),
        _item('b', resolvedAt: DateTime(2027)),
        _item('c'),
      ];
      final visible = errorBankVisibleItems(items, {'c'});
      expect(visible.map((item) => item.id), ['a']);
    });
  });

  group('error bank retry options', () {
    test('duplicates collapse and the correct answer is always present', () {
      expect(
        errorBankRetryOptions(['نعم', ' نعم ', 'لا', ''], 'يمكن'),
        ['نعم', 'لا', 'يمكن'],
      );
    });

    test('empty correct answer adds nothing', () {
      expect(errorBankRetryOptions(['أ', 'ب'], '  '), ['أ', 'ب']);
    });
  });

  group('error bank malformed smart-review numbers', () {
    test('NaN and infinity read as zero, never crash a round', () {
      expect(errorBankSafePercent(double.nan), 0);
      expect(errorBankSafePercent(double.infinity), 0);
      expect(errorBankSafePercent(140), 100);
      expect(errorBankSafePercent(-5), 0);
      expect(errorBankSafeChange(double.nan), 0);
      expect(errorBankSafeChange(-250), -100);
    });

    test('counts and window days stay plausible', () {
      expect(errorBankSafeCount(-3), 0);
      expect(errorBankSafeWindowDays(-5), 60);
      expect(errorBankSafeWindowDays(100000), 366);
      expect(errorBankSafeWindowDays(60), 60);
    });

    test('first usable quiz id skips blanks', () {
      expect(errorBankFirstQuizId(['', '  ', ' quiz-9 ']), 'quiz-9');
      expect(errorBankFirstQuizId(['', ' ']), isNull);
    });
  });
}
