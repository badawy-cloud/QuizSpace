// The verdict's reveal: what the server sends back with right or wrong.
//
// The site's player got this on Dec 22 (Youssef: a wrong answer has to show the
// right one at once). The app reads the same object, so these pin the shape it
// reads and, just as importantly, that a verdict without a reveal stays a bare
// verdict instead of inventing an answer.

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';

void main() {
  test('the server check payload reads into a verdict with its reveal', () {
    final check = QuizAnswerCheck.fromMap(const {
      'correct': false,
      'correct_index': 2,
      'correct_answer': 'ج',
      'explanation': 'لأن ج هي الإجابة الصحيحة.',
    });
    expect(check.correct, isFalse);
    expect(check.correctIndex, 2);
    expect(check.correctAnswer, 'ج');
    expect(check.explanation, 'لأن ج هي الإجابة الصحيحة.');
    expect(check.hasReveal, isTrue);
  });

  test('a verdict without a reveal stays a verdict', () {
    final check = QuizAnswerCheck.fromMap(const {'correct': true});
    expect(check.correct, isTrue);
    expect(check.correctIndex, isNull, reason: 'null is unknown, never option 0');
    expect(check.correctAnswer, isEmpty);
    expect(check.explanation, isEmpty);
    expect(check.hasReveal, isFalse);
  });

  test('a missing index is not option zero', () {
    for (final payload in const <Map<String, dynamic>>[
      {'correct': false, 'correct_index': null},
      {'correct': false},
      {'correct': false, 'correct_index': -1},
      {'correct': false, 'correct_index': 'null'},
    ]) {
      expect(QuizAnswerCheck.fromMap(payload).correctIndex, isNull,
          reason: 'payload $payload');
    }
  });

  test('an explanation alone is still worth showing', () {
    final check = QuizAnswerCheck.fromMap(const {
      'correct': false,
      'correct_index': null,
      'explanation': 'الشرح من السيرفر.',
    });
    expect(check.hasReveal, isTrue);
  });
}
