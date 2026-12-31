// Create-rotation fixes (2026-12-31): a blank or duplicate option must
// not publish, the answer key must survive blank-compaction and
// duplicate texts, a TF question sends exactly two options, and the
// creator draft belongs to its member alone.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

QuizQuestionDraft _draft(List<String> options, {int correct = 0}) {
  final draft = QuizQuestionDraft(optionCount: options.length);
  draft.question.text = 'سؤال؟';
  for (var i = 0; i < options.length; i++) {
    draft.options[i].text = options[i];
  }
  draft.correctIndex = correct;
  return draft;
}

CreatorDraft _creatorDraft(String title) => CreatorDraft(
      title: title,
      description: '',
      category: 'عام',
      timeLimit: 0,
      essayGradingMode: 'manual',
      coverUrl: '',
      questions: const [
        {'text': 'سؤال؟'}
      ],
      savedAt: DateTime(2026, 12, 31),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('publish completeness', () {
    test('a blank option between filled ones is not complete', () {
      expect(_draft(['أ', 'ب', '', 'د']).isComplete, isFalse);
    });

    test('a blank option marked correct is not complete', () {
      expect(_draft(['أ', 'ب', '', ''], correct: 3).isComplete, isFalse);
    });

    test('duplicate options are not complete', () {
      expect(_draft(['أ', 'ب', 'أ', 'د']).isComplete, isFalse);
    });

    test('trailing blank slots stay publishable', () {
      expect(_draft(['أ', 'ب', '', '']).isComplete, isTrue);
    });

    test('a TF question sends exactly its two options', () {
      final draft = _draft(['صح', 'خطأ', 'زيادة', 'زيادة تانية'], correct: 1)
        ..type = 'tf';
      expect(draft.isComplete, isTrue);
      final map = draft.toMap();
      expect(map['options'], ['صح', 'خطأ']);
      expect(map['correctIndex'], 1);
      expect(map['correctAnswer'], 'خطأ');
    });

    test('toMap compacts a blank and the key follows its option', () {
      final map = _draft(['أ', '', 'ج', 'د'], correct: 2).toMap();
      expect(map['options'], ['أ', 'ج', 'د']);
      expect(map['correctIndex'], 1);
      expect(map['correctAnswer'], 'ج');
    });
  });

  group('answer key resolution', () {
    test('fromMap translates the stored position past a blank option', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['أ', '', 'ج'],
        'correctIndex': 2,
        'correctAnswer': 'ج',
      });
      expect(draft.options.map((c) => c.text), containsAll(['أ', 'ج']));
      expect(draft.correctIndex, 1);
    });

    test('fromMap keeps the stored copy among duplicate options', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['أ', 'ب', 'أ'],
        'correctIndex': 2,
        'correctAnswer': 'أ',
      });
      expect(draft.correctIndex, 2);
    });

    test('fromMap reads a snake_case answer with no index', () {
      final draft = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'text': 'سؤال؟',
        'options': ['أ', 'ب'],
        'correct_answer': 'ب',
      });
      expect(draft.correctIndex, 1);
    });

    test('the question model translates the stored position past a blank',
        () {
      final question = QuizQuestionModel.fromMap({
        'text': 'سؤال؟',
        'options': ['أ', '', 'ج'],
        'correctIndex': 2,
        'correctAnswer': 'ج',
      });
      expect(question.options, ['أ', 'ج']);
      expect(question.correctIndex, 1);
      expect(question.isCorrectOption(1), isTrue);
    });
  });

  group('creator draft ownership', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('one member never loads another member\'s draft', () async {
      const store = CreatorDraftStore();
      await store.save(_creatorDraft('مسودة أ'), memberId: 'member-a');
      expect(await store.load(memberId: 'member-b'), isNull);
      expect((await store.load(memberId: 'member-a'))?.title, 'مسودة أ');
    });

    test('clearing one member\'s draft leaves the other\'s', () async {
      const store = CreatorDraftStore();
      await store.save(_creatorDraft('أ'), memberId: 'member-a');
      await store.save(_creatorDraft('ب'), memberId: 'member-b');
      await store.clear(memberId: 'member-a');
      expect(await store.load(memberId: 'member-a'), isNull);
      expect((await store.load(memberId: 'member-b'))?.title, 'ب');
    });

    test('a pre-scoping draft is claimed once, then never offered again',
        () async {
      SharedPreferences.setMockInitialValues({
        CreatorDraftStore.legacyKey:
            '{"title":"قديمة","description":"","category":"عام",'
                '"time_limit":0,"essay_grading_mode":"manual",'
                '"cover_url":"","questions":[{"text":"سؤال؟"}],'
                '"saved_at":"2026-12-31T00:00:00.000"}',
      });
      const store = CreatorDraftStore();
      expect((await store.load(memberId: 'member-a'))?.title, 'قديمة');
      // Claimed under member-a: member-b must not see it now.
      expect(await store.load(memberId: 'member-b'), isNull);
      expect((await store.load(memberId: 'member-a'))?.title, 'قديمة');
    });
  });
}
