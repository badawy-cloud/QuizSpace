// Solving/results rotation 19:55 (agent C), third pass over
// quiz_models + quiz_offline_pack: alias values that parse but
// name nothing, separator type spellings, mutation aliasing,
// blank-slot picks, and dead packs evicting fresh ones.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/services/offline_queue.dart'
    show QsStorageLock;
import 'package:quizspace_mobile/services/quiz_offline_pack.dart';
import 'package:shared_preferences/shared_preferences.dart';

QuizOfflinePack _pack(List<Object?> questions, {String quizId = 'q1'}) =>
    QuizOfflinePack(
      quizId: quizId,
      ownerUid: 'u1',
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      quiz: {'id': quizId, 'questions': questions},
    );

Map<String, Object?> _shown({String marker = 'mine'}) => {
      'question': 'Pick $marker',
      'options': ['a', 'b'],
      'correctIndex': 1,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => QsStorageLock.debugForceEnabled = true);
  tearDownAll(() => QsStorageLock.debugForceEnabled = false);

  group('aliases that parse but name nothing do not shadow usable ones', () {
    test('question key falls through out-of-range and stale aliases', () {
      final byIndex = QuizQuestionModel.fromMap({
        'question': 'Pick',
        'options': ['a', 'b'],
        'correctIndex': 99,
        'correct_index': 1,
      });
      expect(byIndex.correctIndex, 1);
      expect(byIndex.isCorrectOption(1), isTrue);

      final byAnswer = QuizQuestionModel.fromMap({
        'question': 'Pick',
        'options': ['a', 'b'],
        'correctAnswer': 'stale',
        'correct_answer': 'b',
      });
      expect(byAnswer.correctIndex, 1);
      expect(byAnswer.correctAnswer, 'b');
      expect(byAnswer.isCorrectOption(1), isTrue);

      // An index on a blank slot is stale too; the second alias wins.
      final blankSlot = QuizQuestionModel.fromMap({
        'question': 'Pick',
        'options': ['', 'a', 'b'],
        'correctIndex': 0,
        'correct_index': 2,
      });
      expect(blankSlot.correctIndex, 1);
      expect(blankSlot.isCorrectOption(1), isTrue);
    });

    test('pack key falls through out-of-range and stale aliases', () {
      final pack = _pack([
        {
          'question': 'Pick',
          'options': ['a', 'b'],
          'correctIndex': 99,
          'correct_index': 1,
          'correctAnswer': 'stale',
          'correct_answer': 'b',
        },
      ]);
      expect(pack.verdict(0, 1), isTrue);
      expect(pack.localScore(['b']), (score: 1, total: 1));
    });

    test('a -1 sentinel does not bury the second key alias', () {
      expect(
        QuizAnswerCheck.fromMap(
                {'correct': true, 'correct_index': -1, 'correctIndex': 2})
            .correctIndex,
        2,
      );
      final item = QuizReviewItem.fromMap(
          {'position': 1, 'correct_index': -1, 'correctIndex': 2});
      expect(item.keyIndex, 2);
    });

    test('off-scale detail numbers yield to an in-range alias', () {
      final quiz = QuizDetailModel.fromMap({
        'id': true,
        'quiz_id': 'q1',
        'title': '',
        'quiz_title': 'Named',
        'time_limit': -5,
        'timeLimit': 30,
        'total_plays': -1,
        'totalPlays': '1,000',
        'avg_rating': 99,
        'averageRating': '4,5',
        'cover_url': 123,
        'coverUrl': 'https://example.com/cover.png',
        'questions': const [],
      });
      expect(quiz.id, 'q1');
      expect(quiz.title, 'Named');
      expect(quiz.timeLimit, 30);
      expect(quiz.totalPlays, 1000);
      expect(quiz.averageRating, 4.5);
      expect(quiz.coverUrl, 'https://example.com/cover.png');
    });

    test('boolean id/image fields are corruption, not content', () {
      final q = QuizQuestionModel.fromMap({
        'id': true,
        'question_id': 'row-1',
        'question': 'Pick',
        'options': ['a', 'b'],
        'imageUrl': 42,
        'image_url': 'https://example.com/x.png',
      });
      expect(q.id, 'row-1');
      expect(q.imageUrl, 'https://example.com/x.png');
    });

    test('an epoch fetched_at alias does not bury a real timestamp', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final pack = QuizOfflinePack.fromMap({
        'quiz_id': 'q1',
        'owner_uid': 'u1',
        'fetched_at_ms': 0,
        'fetchedAtMs': now,
        'quiz': {
          'id': 'q1',
          'questions': [_shown()],
        },
      });
      expect(pack?.fetchedAtMs, now);
    });
  });

  group('type spellings and paper shape', () {
    test('spaced type spellings read as their underscored forms', () {
      final quiz = QuizDetailModel.fromMap({
        'id': 'q1',
        'questions': [
          {'question': 'Explain', 'type': 'open ended', 'options': []},
          {'question': 'Why?', 'type': 'short answer', 'options': []},
          {
            'question': 'Pick',
            'type': 'multiple choice',
            'options': ['a', 'b'],
            'correctIndex': 0,
          },
          {
            'question': 'Sky?',
            'type': 'true false',
            'options': ['صح', 'خطأ'],
            'correctIndex': 0,
          },
        ],
      });
      expect(quiz.questions, hasLength(4));
      expect(quiz.questions[0].isEssay, isTrue);
      expect(quiz.questions[1].isEssay, isTrue);
      expect(quiz.questions[2].type, 'mcq');
      expect(quiz.questions[3].type, 'tf');

      final pack = _pack([
        {
          'question': 'Explain',
          'type': 'open ended',
          'options': ['a', 'b'],
          'correctIndex': 0,
        },
        _shown(),
      ]);
      expect(pack.verdict(0, 0), isNull);
      expect(pack.localScore(['a', 'b']), (score: 1, total: 1));
    });

    test('items carries the paper when questions is empty or absent', () {
      final quiz = QuizDetailModel.fromMap({
        'id': 'q1',
        'questions': const [],
        'items': [
          {
            'question': 'Pick',
            'options': ['a', 'b'],
            'correctIndex': 1,
          },
        ],
      });
      expect(quiz.questions, hasLength(1));
      expect(quiz.questions.single.correctIndex, 1);

      final review = QuizReviewModel.fromMap({
        'quiz_id': 'q1',
        'items': [
          {'position': 1, 'correct_index': 1, 'correct_answer': 'b'},
        ],
      });
      expect(review.items.single.keyIndex, 1);

      final pack = QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: {
          'id': 'q1',
          'questions': const [],
          'items': [_shown()],
        },
      );
      expect(pack.hasShownQuestion, isTrue);
      expect(pack.verdict(0, 1), isTrue);
      expect(pack.localScore(['b']), (score: 1, total: 1));
    });

    test('an essay is never judged by the model or the review key', () {
      const essay = QuizQuestionModel(
        type: 'essay',
        text: 'Explain',
        options: ['a', 'b'],
        correctAnswer: 'a',
        correctIndex: 0,
      );
      expect(essay.isCorrectOption(0), isFalse);

      final item = QuizReviewItem.fromMap(
          {'position': 1, 'type': 'essay', 'correct_index': 0});
      expect(item.keyIndex, isNull);
    });

    test('a yes verdict flag is a correct verdict', () {
      expect(QuizAnswerCheck.fromMap({'correct': 'yes'}).correct, isTrue);
      expect(QuizAnswerCheck.fromMap({'correct': '١'}).correct, isTrue);
      expect(QuizAnswerCheck.fromMap({'correct': 'no'}).correct, isFalse);
    });
  });

  group('mutation isolation', () {
    test('withServerIndex copies the option lists', () {
      final options = ['a', 'b'];
      final originals = [0, 1];
      final q = QuizQuestionModel(
        text: 'Pick',
        options: options,
        correctAnswer: 'b',
        correctIndex: 1,
        originalOptionIndexes: originals,
      );
      final copy = q.withServerIndex(3);
      options[1] = 'tampered';
      originals[1] = 9;
      expect(copy.options, ['a', 'b']);
      expect(copy.originalOptionIndexes, [0, 1]);
      expect(copy.isCorrectOption(1), isTrue);
    });

    test('pack toMap and questions hand out copies, not the key', () {
      final pack = _pack([_shown()]);
      final map = pack.toMap();
      final quiz = map['quiz'] as Map<String, dynamic>;
      ((quiz['questions'] as List).single as Map)['correctIndex'] = 0;
      expect(pack.verdict(0, 1), isTrue);

      final row = pack.questions.single;
      expect(() => (row['options'] as List).add('tampered'),
          throwsUnsupportedError);
      expect(() => row['correctIndex'] = 0, throwsUnsupportedError);
      expect(pack.verdict(0, 1), isTrue);
    });
  });

  group('pack storage', () {
    late SharedPreferences prefs;
    late QuizOfflinePackStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = QuizOfflinePackStore(prefs: prefs);
    });

    QuizOfflinePack packFor(String quizId, {int? fetchedAtMs}) =>
        QuizOfflinePack(
          quizId: quizId,
          ownerUid: 'u1',
          fetchedAtMs: fetchedAtMs ?? DateTime.now().millisecondsSinceEpoch,
          quiz: {
            'id': quizId,
            'questions': [_shown(marker: quizId)],
          },
        );

    test('nested rows keyed by non-strings still save and load', () async {
      await store.save(QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: {
          'id': 'q1',
          'questions': [
            <Object?, Object?>{
              'question': 'Pick',
              'options': ['a', 'b'],
              'correctIndex': 1,
              7: 'extra',
            },
          ],
        },
      ));
      final loaded = await store.load('q1', 'u1');
      expect(loaded, isNotNull);
      expect(loaded!.verdict(0, 1), isTrue);
    });

    test('an inner quiz_id naming another quiz is refused', () async {
      await store.save(packFor('q1'));
      await store.save(QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: {
          'quiz_id': 'q2',
          'questions': [_shown(marker: 'other')],
        },
      ));
      final loaded = await store.load('q1', 'u1');
      expect(loaded?.questions.single['question'], 'Pick q1');
      expect(
        QuizOfflinePack.fromMap({
          'quiz_id': 'q1',
          'owner_uid': 'u1',
          'quiz': {
            'quiz_id': 'q2',
            'questions': [_shown()],
          },
        }),
        isNull,
      );
    });

    test('an expired newest pack is swept instead of evicting a fresh one',
        () async {
      for (var i = 0; i < QuizOfflinePackStore.maxPacks; i++) {
        await store.save(packFor('q$i'));
      }
      // The newest slot now holds an expired row (tampered/clock).
      final expired = packFor('q9',
          fetchedAtMs: DateTime.now().millisecondsSinceEpoch -
              const Duration(days: 8).inMilliseconds);
      await prefs.setString(
          'qs_quiz_pack_v2_2_u1_q9', jsonEncode(expired.toMap()));
      await store.save(packFor('q10'));
      expect(await store.load('q0', 'u1'), isNotNull,
          reason: 'oldest fresh pack must survive');
      expect(await store.load('q9', 'u1'), isNull);
      expect(await store.load('q10', 'u1'), isNotNull);
    });

    test('a corrupt newest pack is swept instead of evicting a fresh one',
        () async {
      for (var i = 0; i < QuizOfflinePackStore.maxPacks; i++) {
        await store.save(packFor('q$i'));
      }
      await prefs.setString('qs_quiz_pack_v2_2_u1_q9', 'not a pack at all');
      await store.save(packFor('q10'));
      expect(await store.load('q0', 'u1'), isNotNull,
          reason: 'oldest fresh pack must survive');
      expect(await store.load('q9', 'u1'), isNull);
      expect(await store.load('q10', 'u1'), isNotNull);
    });
  });
}
