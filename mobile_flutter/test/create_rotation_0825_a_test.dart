import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('type switch through an essay detour', () {
    test('MCQ -> TF -> essay -> TF -> MCQ keeps the original options', () {
      final draft = QuizQuestionDraft();
      draft.question.text = 'سؤال؟';
      draft.options[0].text = 'أ';
      draft.options[1].text = 'ب';
      draft.options[2].text = 'ج';
      draft.options[3].text = 'د';
      draft.correctIndex = 2;

      draft.setType('tf');
      draft.setType('essay');
      draft.setType('tf');
      expect(draft.options[0].text, 'صح');
      expect(draft.options[1].text, 'خطأ');

      draft.setType('mcq');
      expect(draft.options.map((option) => option.text), ['أ', 'ب', 'ج', 'د']);
      expect(draft.correctIndex, 2);
      expect(draft.keyNeedsReview, isFalse);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });

    test('MCQ -> TF -> essay -> MCQ restores the stashed options', () {
      final draft = QuizQuestionDraft();
      draft.question.text = 'سؤال؟';
      draft.options[0].text = 'أ';
      draft.options[1].text = 'ب';
      draft.options[2].text = 'ج';
      draft.options[3].text = 'د';
      draft.correctIndex = 1;

      draft.setType('tf');
      draft.setType('essay');
      draft.setType('mcq');
      expect(draft.options.map((option) => option.text), ['أ', 'ب', 'ج', 'د']);
      expect(draft.correctIndex, 1);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });

    test('a TF key marked خطأ survives the essay detour', () {
      final draft = QuizQuestionDraft();
      draft.question.text = 'سؤال؟';
      draft.options[0].text = 'أ';
      draft.options[1].text = 'ب';
      draft.setType('tf');
      draft.correctIndex = 1;
      draft.keyNeedsReview = false;
      draft.setType('essay');
      draft.setType('tf');
      expect(draft.correctIndex, 1);
      expect(draft.keyNeedsReview, isFalse);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });
  });

  group('fromMap stored-key hardening', () {
    test('NaN and Infinity correctIndex do not throw and flag review', () {
      for (final bad in [double.nan, double.infinity, double.negativeInfinity]) {
        final draft = QuizQuestionDraft.fromMap({
          'type': 'mcq',
          'text': 'سؤال؟',
          'options': ['أ', 'ب'],
          'correctIndex': bad,
        });
        expect(draft.keyNeedsReview, isTrue, reason: '$bad');
        expect(draft.isComplete, isFalse, reason: '$bad');
        draft.dispose();
      }
    });

    test('a huge correctIndex flags review instead of re-keying', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['أ', 'ب'],
        'correctIndex': 1e30,
      });
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);
      draft.dispose();
    });

    test('a missing key flags review; an answer-only key still resolves', () {
      final noKey = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['أ', 'ب'],
      });
      expect(noKey.keyNeedsReview, isTrue);
      expect(noKey.isComplete, isFalse);
      noKey.dispose();

      final answerOnly = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['أ', 'ب'],
        'correctAnswer': 'ب',
      });
      expect(answerOnly.correctIndex, 1);
      expect(answerOnly.keyNeedsReview, isFalse);
      expect(answerOnly.isComplete, isTrue);
      answerOnly.dispose();
    });

    test('an answer naming no shown option flags review', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['أ', 'ب'],
        'correctIndex': 0,
        'correctAnswer': 'ج',
      });
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);
      draft.dispose();
    });

    test('a TF map with no key flags review instead of defaulting صح', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'tf',
        'text': 'سؤال؟',
        'options': ['صح', 'خطأ'],
      });
      expect(draft.keyNeedsReview, isTrue);
      expect(draft.isComplete, isFalse);
      draft.dispose();
    });

    test('null and nested-map options never become literal garbage', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': [
          null,
          {'text': 'ب'},
          {'label': 'ج'},
          ['د'],
        ],
        'correctIndex': 1,
        'correctAnswer': 'ب',
      });
      expect(draft.options.map((option) => option.text), ['ب', 'ج']);
      expect(draft.correctIndex, 0);
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });

    test('key-on-blank past eight slots counts the cut options', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['1', '2', '3', '4', '5', '6', '7', '8', '9', ''],
        'correctIndex': 9,
      });
      expect(draft.options.length, 8);
      expect(draft.droppedOptionCount, 2);
      expect(draft.keyNeedsReview, isTrue);
      draft.dispose();
    });
  });

  group('degenerate option counts', () {
    test('a one-option TF is incomplete and toMap does not throw', () {
      final draft = QuizQuestionDraft(optionCount: 1, type: 'tf');
      draft.question.text = 'سؤال؟';
      draft.options[0].text = 'صح';
      expect(draft.keptOptionCount, 1);
      expect(draft.isComplete, isFalse);
      expect(draft.toMap()['options'], ['صح']);
      draft.dispose();
    });

    test('a zero-option draft autosaves without throwing', () {
      final draft = QuizQuestionDraft(optionCount: 0);
      draft.question.text = 'سؤال؟';
      expect(draft.isComplete, isFalse);
      expect(draft.toMap()['options'], ['']);
      draft.dispose();
    });
  });

  group('time-limit digits', () {
    test('Arabic-Indic and Eastern digits normalize to Western', () {
      expect(normalizeCreatorDigits('٣٠'), '30');
      expect(normalizeCreatorDigits('۱۲۳'), '123');
      expect(normalizeCreatorDigits('1٢3'), '123');
      expect(normalizeCreatorDigits(''), '');
    });

    test('the formatter converts Arabic digits and drops the rest', () {
      const old = TextEditingValue.empty;
      final typed = creatorDigitsFormatter.formatEditUpdate(
        old,
        const TextEditingValue(
          text: '٣٠ دقيقة',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      expect(typed.text, '30');
      expect(typed.selection.baseOffset, 2);

      final huge = creatorDigitsFormatter.formatEditUpdate(
        old,
        const TextEditingValue(
          text: '99999999999999999999',
          selection: TextSelection.collapsed(offset: 20),
        ),
      );
      // Still digits; the range check (0-1440) refuses it in words.
      expect(int.tryParse(huge.text), isNull);
    });
  });
}
