// Solving/results rotation 13:55 (agent C), second pass over
// quiz_models + quiz_offline_pack: alias shadowing, essay-type
// spellings, Arabic-Indic numerals, boolean/numeric option
// canonicalization, answer-text-vs-position agreement, mutation
// isolation, and pack storage hygiene (inner-id mismatch,
// no-shown-question and oversized packs, garbage rows).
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

  group('alias shadowing: first usable alias wins', () {
    test('blank/fractional camelCase key does not bury snake_case', () {
      final q = QuizQuestionModel.fromMap({
        'question': '',
        'text': 'Pick',
        'options': ['a', 'b'],
        'correctIndex': 1.6,
        'correct_index': 1,
        'correctAnswer': '  ',
        'correct_answer': 'b',
        'imageUrl': '',
        'image_url': 'https://example.com/x.png',
      });
      expect(q.text, 'Pick');
      expect(q.correctIndex, 1);
      expect(q.correctAnswer, 'b');
      expect(q.imageUrl, 'https://example.com/x.png');
      expect(q.isCorrectOption(1), isTrue);
    });

    test('detail numbers fall through NaN/blank but a real 0 wins', () {
      final quiz = QuizDetailModel.fromMap({
        'id': 'q1',
        'time_limit': double.nan,
        'timeLimit': 30,
        'total_plays': 'junk',
        'totalPlays': 7,
        'avg_rating': '',
        'averageRating': 4.5,
        'creator_name': '',
        'creatorName': 'Youssef',
        'essay_grading_mode': 'garbled',
        'essayGradingMode': 'ai',
        'questions': const [],
      });
      expect(quiz.timeLimit, 30);
      expect(quiz.totalPlays, 7);
      expect(quiz.averageRating, 4.5);
      expect(quiz.creatorName, 'Youssef');
      expect(quiz.essayGradingMode, 'ai');

      final zero = QuizDetailModel.fromMap({
        'time_limit': 0,
        'timeLimit': 30,
        'avg_rating': 0,
        'averageRating': 5,
      });
      expect(zero.timeLimit, 0);
      expect(zero.averageRating, 0);
    });

    test('pack key resolution falls through invalid aliases', () {
      final pack = _pack([
        {
          'question': 'Pick',
          'options': ['a', 'b'],
          'correctIndex': 'junk',
          'correct_index': 1,
          'correctAnswer': '',
          'correct_answer': 'b',
        },
      ]);
      expect(pack.verdict(0, 1), isTrue);
      expect(pack.localScore(['b']), (score: 1, total: 1));
    });
  });

  group('essay type spellings', () {
    test('open_ended/short_answer survive the detail filter as essays', () {
      final quiz = QuizDetailModel.fromMap({
        'id': 'q1',
        'questions': [
          {'question': 'Explain', 'type': 'open_ended', 'options': []},
          {
            'question': 'Why?',
            'type': '',
            'questionType': 'short_answer',
            'options': []
          },
          {
            'question': 'Pick',
            'type': 'true_false',
            'options': ['صح', 'خطأ'],
            'correctIndex': 0
          },
        ],
      });
      expect(quiz.questions, hasLength(3));
      expect(quiz.questions[0].isEssay, isTrue);
      expect(quiz.questions[0].type, 'essay');
      expect(quiz.questions[1].isEssay, isTrue);
      expect(quiz.questions[2].type, 'tf');
    });

    test('pack never judges an essay spelled open_ended', () {
      final pack = _pack([
        {
          'question': 'Explain',
          'type': 'mcq',
          'questionType': 'open_ended',
          'options': ['a', 'b'],
          'correctIndex': 0,
        },
        _shown(),
      ]);
      expect(pack.verdict(0, 0), isNull);
      expect(pack.localScore(['a', 'b']), (score: 1, total: 1));
    });

    test('review essay alias reads as essay', () {
      final item = QuizReviewItem.fromMap(
          {'position': 1, 'type': 'short_answer', 'correct_index': -1});
      expect(item.isEssay, isTrue);
    });
  });

  group('Arabic-Indic numerals and scalar canonicalization', () {
    test('Arabic digit index/limit/rating parse', () {
      final q = QuizQuestionModel.fromMap({
        'question': 'Pick',
        'options': ['a', 'b'],
        'correctIndex': '١',
      });
      expect(q.correctIndex, 1);

      final quiz = QuizDetailModel.fromMap({
        'time_limit': '٣٠',
        'total_plays': '١٬٠٠٠',
        'avg_rating': '٤٫٥',
      });
      expect(quiz.timeLimit, 30);
      expect(quiz.totalPlays, 1000);
      expect(quiz.averageRating, 4.5);

      final pack = _pack([
        {
          'question': 'Pick',
          'options': ['a', 'b'],
          'correctIndex': '١',
        },
      ]);
      expect(pack.verdict(0, 1), isTrue);
    });

    test('integral double options match an integer answer', () {
      final q = QuizQuestionModel.fromMap({
        'question': 'Pick',
        'options': [1.0, 2.0],
        'correctAnswer': 1,
      });
      expect(q.options, ['1', '2']);
      expect(q.isCorrectOption(0), isTrue);

      final pack = _pack([
        {
          'question': 'Pick',
          'options': [1.0, 2.0],
          'correctAnswer': '1',
        },
      ]);
      expect(pack.verdict(0, 0), isTrue);
      expect(pack.localScore(['1']), (score: 1, total: 1));
    });

    test('boolean options are content, not blank rows', () {
      final q = QuizQuestionModel.fromMap({
        'question': 'Sky is blue',
        'type': 'tf',
        'options': [true, false],
        'correctAnswer': true,
      });
      expect(q.options, ['true', 'false']);
      expect(q.isCorrectOption(0), isTrue);

      final pack = _pack([
        {
          'question': 'Sky is blue',
          'options': [true, false],
          'correctAnswer': true,
        },
      ]);
      expect(pack.verdict(0, 0), isTrue);
      expect(pack.localScore(['true']), (score: 1, total: 1));
    });

    test('numeric question id canonicalizes like the pack id', () {
      final q = QuizQuestionModel.fromMap({
        'id': 123.0,
        'question': 'Pick',
        'options': ['a', 'b'],
      });
      expect(q.id, '123');
    });
  });

  group('verdict agreement', () {
    test('model answer text wins over a disagreeing position', () {
      const q = QuizQuestionModel(
        text: 'Pick',
        options: ['a', 'b'],
        correctAnswer: 'a',
        correctIndex: 1,
      );
      expect(q.isCorrectOption(0), isTrue);
      expect(q.isCorrectOption(1), isFalse);
    });

    test('model position still judges when answer names no option', () {
      const q = QuizQuestionModel(
        text: 'Pick',
        options: ['a', 'b'],
        correctAnswer: 'stale',
        correctIndex: 1,
      );
      expect(q.isCorrectOption(1), isTrue);
      expect(q.isCorrectOption(0), isFalse);
    });

    test('pack verdict is unknown for unshown rows and stale picks', () {
      final pack = _pack([
        {
          'question': '  ',
          'options': ['a', 'b'],
          'correctIndex': 0,
        },
        _shown(),
      ]);
      expect(pack.verdict(0, 0), isNull);
      expect(pack.verdict(1, 99), isNull);
      expect(pack.verdict(1, -1), isNull);
      expect(pack.verdict(1, 1), isTrue);
    });

    test('hasKey counts only shown objective questions', () {
      final unshownOnly = _pack([
        {
          'question': '',
          'options': ['a', 'b'],
          'correctIndex': 0,
        },
      ]);
      expect(unshownOnly.hasKey, isFalse);
      expect(unshownOnly.hasShownQuestion, isFalse);
      expect(_pack([_shown()]).hasKey, isTrue);
    });

    test('stringified correct flag is still a correct verdict', () {
      expect(QuizAnswerCheck.fromMap({'correct': 'true'}).correct, isTrue);
      expect(QuizAnswerCheck.fromMap({'correct': 1}).correct, isTrue);
      expect(QuizAnswerCheck.fromMap({'correct': 'false'}).correct, isFalse);
      expect(QuizAnswerCheck.fromMap({'correct': 0}).correct, isFalse);
    });

    test('review drops duplicate and positionless rows, first wins', () {
      final review = QuizReviewModel.fromMap({
        'quiz_id': '',
        'quizId': 'q1',
        'questions': [
          {'position': 1, 'correct_index': 0, 'correct_answer': 'a'},
          {'position': 1, 'correct_index': 1, 'correct_answer': 'b'},
          {'position': 0, 'correct_index': 1},
          {'correct_index': 1},
          'garbage',
          {
            'position': 2,
            'correct_index': 'junk',
            'correctIndex': 1,
            'correct_answer': '',
            'correctAnswer': 'b'
          },
        ],
      });
      expect(review.quizId, 'q1');
      expect(review.items, hasLength(2));
      expect(review.items[0].correctAnswer, 'a');
      expect(review.items[1].keyIndex, 1);
      expect(review.items[1].correctAnswer, 'b');
    });
  });

  group('mutation isolation', () {
    test('parsed model lists are unmodifiable; toMap hands out a copy', () {
      final quiz = QuizDetailModel.fromMap({
        'id': 'q1',
        'questions': [
          {
            'question': 'Pick',
            'options': ['', 'a', 'b'],
            'correctIndex': 2,
          },
        ],
      });
      final q = quiz.questions.single;
      expect(() => q.options.add('c'), throwsUnsupportedError);
      expect(() => q.originalOptionIndexes.add(9), throwsUnsupportedError);
      expect(() => quiz.questions.clear(), throwsUnsupportedError);
      final map = q.toMap();
      (map['options'] as List).add('tampered');
      expect(q.options, ['a', 'b']);
    });

    test('decoded pack quiz is deep-frozen', () {
      final pack = QuizOfflinePack.fromMap({
        'quiz_id': 'q1',
        'owner_uid': 'u1',
        'fetched_at_ms': DateTime.now().millisecondsSinceEpoch,
        'quiz': {
          'id': 'q1',
          'questions': [_shown()],
        },
      })!;
      expect(() => pack.quiz['title'] = 'x', throwsUnsupportedError);
      final questions = pack.quiz['questions'] as List;
      expect(() => questions.clear(), throwsUnsupportedError);
      expect(() => (questions.single as Map)['correctIndex'] = 0,
          throwsUnsupportedError);
      expect(pack.verdict(0, 1), isTrue);
    });
  });

  group('pack storage hygiene', () {
    late SharedPreferences prefs;
    late QuizOfflinePackStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = QuizOfflinePackStore(prefs: prefs);
    });

    QuizOfflinePack packFor(String quizId,
            {String marker = 'mine', String? innerId}) =>
        QuizOfflinePack(
          quizId: quizId,
          ownerUid: 'u1',
          fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
          quiz: {
            'id': innerId ?? quizId,
            'marker': marker,
            'questions': [_shown(marker: marker)],
          },
        );

    test('inner-id mismatch is refused and keeps the good pack', () async {
      await store.save(packFor('q1', marker: 'good'));
      await store.save(packFor('q1', marker: 'other', innerId: 'q2'));
      final loaded = await store.load('q1', 'u1');
      expect(loaded?.quiz['marker'], 'good');
      expect(
          QuizOfflinePack.fromMap({
            'quiz_id': 'q1',
            'owner_uid': 'u1',
            'quiz': {
              'id': 'q2',
              'questions': [_shown()]
            },
          }),
          isNull);
    });

    test('a pack with no shown question never overwrites a good one', () async {
      await store.save(packFor('q1', marker: 'good'));
      await store.save(QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: const {'id': 'q1', 'marker': 'empty', 'questions': []},
      ));
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'good');
    });

    test('stored empty pack is discarded for the good legacy pack', () async {
      final legacy = packFor('q1', marker: 'legacy');
      await prefs.setString('qs_quiz_pack_v1_q1', jsonEncode(legacy.toMap()));
      final empty = QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: const {'id': 'q1', 'questions': []},
      );
      await prefs.setString(
          'qs_quiz_pack_v2_2_u1_q1', jsonEncode(empty.toMap()));
      final loaded = await store.load('q1', 'u1');
      expect(loaded?.quiz['marker'], 'legacy');
    });

    test('oversized save is refused; oversized row is discarded', () async {
      await store.save(packFor('q1', marker: 'good'));
      final huge = QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: {
          'id': 'q1',
          'marker': 'huge',
          'questions': [
            {
              'question': 'x' * (QuizOfflinePackStore.maxStoredChars),
              'options': ['a', 'b'],
              'correctIndex': 1,
            },
          ],
        },
      );
      await store.save(huge);
      expect((await store.load('q1', 'u1'))?.quiz['marker'], 'good');

      await prefs.setString('qs_quiz_pack_v2_2_u1_q9',
          'v2:${'A' * (QuizOfflinePackStore.maxStoredChars + 1)}');
      expect(await store.load('q9', 'u1'), isNull);
      expect(prefs.getString('qs_quiz_pack_v2_2_u1_q9'), isNull);
    });

    test('garbage slots are pruned instead of evicting real packs', () async {
      // Empty and wrong-typed rows in both slot shapes.
      await prefs.setString('qs_quiz_pack_v2_2_u1_garbage', '');
      await prefs.setInt('qs_quiz_pack_v1_legacygarbage', 42);
      for (var i = 0; i < QuizOfflinePackStore.maxPacks; i++) {
        await store.save(packFor('q$i'));
      }
      for (var i = 0; i < QuizOfflinePackStore.maxPacks; i++) {
        expect(await store.load('q$i', 'u1'), isNotNull, reason: 'q$i');
      }
      expect(prefs.containsKey('qs_quiz_pack_v2_2_u1_garbage'), isFalse);
      expect(prefs.containsKey('qs_quiz_pack_v1_legacygarbage'), isFalse);
    });

    test('load cleans a garbage owner slot and serves the legacy pack',
        () async {
      final legacy = packFor('q1', marker: 'legacy');
      await prefs.setString('qs_quiz_pack_v1_q1', jsonEncode(legacy.toMap()));
      await prefs.setInt('qs_quiz_pack_v2_2_u1_q1', 7);
      final loaded = await store.load('q1', 'u1');
      expect(loaded?.quiz['marker'], 'legacy');
      expect(prefs.containsKey('qs_quiz_pack_v2_2_u1_q1'), isFalse);
    });

    test('mutating the quiz map after save() is called changes nothing',
        () async {
      final quiz = <String, dynamic>{
        'id': 'q1',
        'marker': 'original',
        'questions': [_shown()],
      };
      final pending = store.save(QuizOfflinePack(
        quizId: 'q1',
        ownerUid: 'u1',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: quiz,
      ));
      quiz['marker'] = 'tampered';
      (quiz['questions'] as List).clear();
      await pending;
      final loaded = await store.load('q1', 'u1');
      expect(loaded?.quiz['marker'], 'original');
      expect(loaded?.verdict(0, 1), isTrue);
    });

    test('a giant tampered index does not stall or lose packs', () async {
      await store.save(packFor('q1'));
      await prefs.setString(
          'qs_quiz_packs_index_v1', jsonEncode(['x' * 100000]));
      await store.save(packFor('q2'));
      expect(await store.load('q1', 'u1'), isNotNull);
      expect(await store.load('q2', 'u1'), isNotNull);
    });
  });
}
