import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/parity_depth_models.dart';
import 'package:quizspace_mobile/screens/error_bank_screen.dart';
import 'package:quizspace_mobile/screens/mock_exam_screen.dart';

MockExamSubject _subject(String name, int count) => MockExamSubject(
      subject: name,
      quizCount: 1,
      questionCount: count,
    );

MockExamQuestion _question() => const MockExamQuestion(
      key: 'q1',
      quizTitle: 'Quiz',
      text: 'Pick one',
      options: ['a', 'b', 'c'],
    );

MockExamResult _result({
  int total = 10,
  int correct = 0,
  int wrong = 0,
  int unanswered = 0,
  int percent = 0,
  List<MockExamReviewItem> review = const [],
}) =>
    MockExamResult(
      total: total,
      correct: correct,
      wrong: wrong,
      unanswered: unanswered,
      percent: percent,
      review: review,
    );

ErrorBankItem _item(String id) => ErrorBankItem(
      id: id,
      quizId: 'quiz',
      quizTitle: 'Quiz',
      questionId: 'q',
      questionText: 'Text',
      options: const ['a', 'b'],
      userAnswer: 'a',
      correctAnswer: 'b',
      mistakeCount: 1,
    );

SmartReviewCard _card(String topic, int attempts, {double accuracy = 50}) =>
    SmartReviewCard(
      topic: topic,
      attempts: attempts,
      accuracy: accuracy,
      quizIds: const ['quiz'],
    );

void main() {
  group('mock exam setup', () {
    test('a retired or emptied subject falls back to all subjects', () {
      expect(mockExamResolveSubject('__all__', const []), '__all__');
      expect(
        mockExamResolveSubject('Bio', [_subject('Bio', 5)]),
        'Bio',
      );
      expect(
        mockExamResolveSubject('Bio', [_subject('Chem', 5)]),
        '__all__',
      );
      expect(
        mockExamResolveSubject('Bio', [_subject('Bio', 0)]),
        '__all__',
      );
    });

    test('untouched default clock rescales to the dealt paper', () {
      expect(
        mockExamDealtMinutes(
            capturedMinutes: 30, minutesTouched: false, dealtCount: 10),
        10,
      );
      expect(
        mockExamDealtMinutes(
            capturedMinutes: 5, minutesTouched: false, dealtCount: 12),
        12,
      );
      // A hand-set clock is the member's and never rescales.
      expect(
        mockExamDealtMinutes(
            capturedMinutes: 30, minutesTouched: true, dealtCount: 10),
        30,
      );
      expect(
        mockExamDealtMinutes(
            capturedMinutes: 0, minutesTouched: true, dealtCount: 10),
        1,
      );
      expect(
        mockExamDealtMinutes(
            capturedMinutes: 999, minutesTouched: false, dealtCount: 0),
        180,
      );
    });
  });

  group('mock exam result honesty', () {
    test('percent agrees with the displayed counts, not the payload', () {
      expect(
        mockExamDisplayPercent(
            _result(total: 10, correct: 0, wrong: 10, percent: 100)),
        0,
      );
      expect(
        mockExamDisplayPercent(
            _result(total: 3, correct: 2, wrong: 1, percent: 0)),
        67,
      );
      expect(mockExamDisplayPercent(_result(total: 0, percent: 80)), 0);
      // Correct capped by total before the percent is derived.
      expect(
        mockExamDisplayPercent(_result(total: 4, correct: 99, percent: 12)),
        100,
      );
    });

    test('review verdict: missing row is unknown, indices beat the flag', () {
      final q = _question();
      expect(mockExamReviewVerdict(q, null), isNull);
      MockExamReviewItem item(bool correct, int picked, int? key) =>
          MockExamReviewItem(
            correct: correct,
            pickedIndex: picked,
            correctIndex: key,
            explanation: '',
          );
      expect(mockExamReviewVerdict(q, item(false, 1, 1)), isTrue);
      expect(mockExamReviewVerdict(q, item(true, 0, 1)), isFalse);
      expect(mockExamReviewVerdict(q, item(true, -1, 1)), isFalse);
      expect(mockExamReviewVerdict(q, item(true, 99, 1)), isFalse);
      // No usable key: the server flag stands.
      expect(mockExamReviewVerdict(q, item(true, 0, null)), isTrue);
      expect(mockExamReviewVerdict(q, item(false, 0, 99)), isFalse);
    });

    test('paper key has one row per question even if review is short', () {
      final paper = mockExamPaperText(
        questions: [_question(), _question(), _question()],
        result: _result(review: const [
          MockExamReviewItem(
            correct: true,
            pickedIndex: 1,
            correctIndex: 1,
            explanation: '',
          ),
        ]),
      );
      expect(paper, contains('1: ب'));
      expect(paper, contains('2: —'));
      expect(paper, contains('3: —'));
    });
  });

  group('error bank', () {
    test('visible items dedupe and filter by trimmed id', () {
      final visible = errorBankVisibleItems(
        [_item(' a '), _item('a'), _item('b'), _item('  ')],
        {' b '},
      );
      expect(visible.map((item) => item.id.trim()), ['a']);
    });

    test('smart cards drop attempt-less and duplicated topics', () {
      final cards = errorBankVisibleSmartCards([
        _card('Bio', 0, accuracy: 0),
        _card('Chem', 3),
        _card(' Chem ', 9),
        _card('   ', 4),
        _card('Phys', -2),
      ]);
      expect(cards.length, 1);
      expect(cards.single.attempts, 9);
    });

    test('period accuracy and change need real completions', () {
      expect(errorBankPeriodAccuracy(0, 80), 0);
      expect(errorBankPeriodAccuracy(-1, 80), 0);
      expect(errorBankPeriodAccuracy(5, double.nan), 0);
      expect(errorBankPeriodAccuracy(5, 140), 100);
      expect(errorBankShowAccuracyChange(0, 5), isFalse);
      expect(errorBankShowAccuracyChange(5, 0), isFalse);
      expect(errorBankShowAccuracyChange(5, 5), isTrue);
    });
  });
}
