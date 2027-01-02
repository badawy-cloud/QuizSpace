import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/services/offline_queue.dart'
    show QsStorageLock;
import 'package:quizspace_mobile/services/quiz_offline_pack.dart';
import 'package:shared_preferences/shared_preferences.dart';

QuizOfflinePack _pack(List<Object?> questions) => QuizOfflinePack(
      quizId: 'q1',
      ownerUid: 'u1',
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      quiz: {'id': 'q1', 'questions': questions},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => QsStorageLock.debugForceEnabled = true);
  tearDownAll(() => QsStorageLock.debugForceEnabled = false);

  group('QuizQuestionModel.fromMap malformed payloads', () {
    test('null and nested options are blank, never the text "null"', () {
      final q = QuizQuestionModel.fromMap({
        'question': 'Pick',
        'options': [
          null,
          'a',
          {'x': 1},
          'b'
        ],
        'correctIndex': 3,
      });
      expect(q.options, ['a', 'b']);
      expect(q.originalOptionIndexes, [1, 3]);
      expect(q.correctIndex, 1);
    });

    test('more than eight options keep the correct one', () {
      final q = QuizQuestionModel.fromMap({
        'question': 'Pick',
        'options': [for (var i = 0; i < 10; i++) 'o$i'],
        'correctIndex': 9,
      });
      expect(q.options, hasLength(10));
      expect(q.correctIndex, 9);
      expect(q.isCorrectOption(9), isTrue);
    });

    test('integral string/double indexes parse; fractional and NaN do not', () {
      Map<String, dynamic> withIndex(Object? index) => {
            'question': 'Pick',
            'options': ['a', 'b'],
            'correctIndex': index,
          };
      expect(QuizQuestionModel.fromMap(withIndex('1.0')).correctIndex, 1);
      expect(QuizQuestionModel.fromMap(withIndex(1.0)).correctIndex, 1);
      expect(QuizQuestionModel.fromMap(withIndex(1.6)).correctIndex, isNull);
      expect(QuizQuestionModel.fromMap(withIndex(double.nan)).correctIndex,
          isNull);
      expect(QuizQuestionModel.fromMap(withIndex(double.infinity)).correctIndex,
          isNull);
    });

    test('padded essay type survives the detail filter', () {
      final quiz = QuizDetailModel.fromMap({
        'id': 'q1',
        'questions': [
          {'question': 'Explain', 'type': ' Essay ', 'options': <String>[]},
        ],
      });
      expect(quiz.questions, hasLength(1));
      expect(quiz.questions.single.isEssay, isTrue);
    });

    test('isCorrectOption is bounds-safe and duplicate-text aware', () {
      final q = QuizQuestionModel.fromMap({
        'question': 'Pick',
        'options': ['same', 'same', 'other'],
        'correctIndex': 1,
      });
      expect(q.isCorrectOption(0), isTrue);
      expect(q.isCorrectOption(2), isFalse);
      expect(q.isCorrectOption(-1), isFalse);
      expect(q.isCorrectOption(99), isFalse);
      const keyless = QuizQuestionModel(
        text: 'Pick',
        options: ['a', 'b'],
        correctAnswer: '',
      );
      expect(keyless.isCorrectOption(99), isFalse);
      expect(keyless.isCorrectOption(-1), isFalse);
    });

    test('toMap round trip keeps id, type and the keyed duplicate', () {
      final q = QuizQuestionModel.fromMap({
        'id': 'row-7',
        'type': 'essay',
        'question': 'Explain',
        'options': <String>[],
        'correctAnswer': '',
      });
      final back = QuizQuestionModel.fromMap(q.toMap());
      expect(back.id, 'row-7');
      expect(back.isEssay, isTrue);
    });
  });

  group('QuizDetailModel.fromMap malformed payloads', () {
    test('non-finite, negative and huge numbers cannot corrupt fields', () {
      final quiz = QuizDetailModel.fromMap({
        'id': ' q1 ',
        'title': '   ',
        'category': '',
        'time_limit': double.nan,
        'total_plays': -12,
        'avg_rating': 'Infinity',
        'essay_grading_mode': ' AI ',
        'questions': const [],
      });
      expect(quiz.id, 'q1');
      expect(quiz.title, 'اختبار بدون اسم');
      expect(quiz.category, 'عام');
      expect(quiz.timeLimit, 0);
      expect(quiz.totalPlays, 0);
      expect(quiz.averageRating, 0);
      expect(quiz.essayGradingMode, 'ai');

      final huge = QuizDetailModel.fromMap({
        'time_limit': 1e30,
        'total_plays': '42.0',
        'avg_rating': 99,
      });
      expect(huge.timeLimit, 86400);
      expect(huge.totalPlays, 42);
      expect(huge.averageRating, 5);
    });

    test('a question row with non-string keys does not throw', () {
      final quiz = QuizDetailModel.fromMap({
        'questions': [
          <Object?, Object?>{
            'question': 'Pick',
            'options': ['a', 'b'],
            'correctIndex': 0,
          },
        ],
      });
      expect(quiz.questions, hasLength(1));
    });
  });

  group('answer check and review payloads', () {
    test('check index accepts 1.0 and rejects fractional/NaN', () {
      expect(
          QuizAnswerCheck.fromMap({'correct': true, 'correct_index': 1.0})
              .correctIndex,
          1);
      expect(
          QuizAnswerCheck.fromMap({'correct': true, 'correct_index': '1.0'})
              .correctIndex,
          1);
      expect(
          QuizAnswerCheck.fromMap({'correct': true, 'correct_index': 1.6})
              .correctIndex,
          isNull);
      expect(
          QuizAnswerCheck.fromMap(
              {'correct': true, 'correct_index': double.nan}).correctIndex,
          isNull);
    });

    test('a review item with no key is unknown, never option 0', () {
      final item = QuizReviewItem.fromMap({'position': 1, 'type': 'mcq'});
      expect(item.keyIndex, isNull);
      final camel = QuizReviewItem.fromMap(
          {'position': '2.0', 'correctIndex': 1, 'correctAnswer': 'b'});
      expect(camel.position, 2);
      expect(camel.keyIndex, 1);
      expect(camel.correctAnswer, 'b');
      final fractional =
          QuizReviewItem.fromMap({'position': 1.6, 'correct_index': 0});
      expect(fractional.position, 0);
    });
  });

  group('QuizOfflinePack key resolution', () {
    test('essay with a stale key is never judged or counted', () {
      final pack = _pack([
        {
          'question': 'Explain',
          'type': ' Essay ',
          'options': ['a', 'b'],
          'correctIndex': 0,
        },
      ]);
      expect(pack.hasKey, isFalse);
      expect(pack.verdict(0, 0), isNull);
      expect(pack.localScore(['a']), (score: 0, total: 0));
    });

    test('a key on a blank option falls back to the answer text', () {
      final pack = _pack([
        {
          'question': 'Pick',
          'options': ['', 'a', 'b'],
          'correctIndex': 0,
          'correctAnswer': 'b',
        },
      ]);
      expect(QuizOfflinePack.correctIndexOf(pack.questions.single), 2);
      expect(pack.verdict(0, 2), isTrue);
      expect(pack.localScore([null, 'b']).score, 0);
      expect(pack.localScore(['b']).score, 1);
    });

    test('disagreeing answer text wins over the stored position', () {
      final pack = _pack([
        {
          'question': 'Pick',
          'options': ['a', 'b'],
          'correctIndex': 1,
          'correctAnswer': 'a',
        },
      ]);
      expect(pack.verdict(0, 0), isTrue);
      expect(pack.verdict(0, 1), isFalse);
      expect(pack.localScore(['a']).score, 1);
    });

    test('null options and integral-string keys resolve safely', () {
      final pack = _pack([
        {
          'question': 'Pick',
          'options': [null, 'a', 'b'],
          'correctIndex': '2.0',
        },
      ]);
      expect(pack.verdict(0, 2), isTrue);
      expect(pack.verdict(0, 0), isFalse);
      expect(pack.localScore(['b']), (score: 1, total: 1));
    });

    test('a non-map row keeps its server position', () {
      final pack = _pack([
        'garbage',
        {
          'question': 'Pick',
          'options': ['a', 'b'],
          'correctIndex': 1,
        },
      ]);
      expect(pack.questions, hasLength(2));
      expect(pack.verdict(0, 0), isNull);
      expect(pack.verdict(1, 1), isTrue);
      expect(pack.localScore([null, 'b']), (score: 1, total: 1));
    });

    test('localScore denominator is the shown objective questions', () {
      final pack = _pack([
        // Shown but keyless: counts, cannot score.
        {
          'question': 'Keyless',
          'options': ['a', 'b'],
        },
        // Keyed but never shown (blank text): outside both numbers.
        {
          'question': '  ',
          'options': ['a', 'b'],
          'correctIndex': 0,
        },
        // Shown, unanswered: counts in the total.
        {
          'question': 'Skipped',
          'options': ['a', 'b'],
          'correctIndex': 0,
        },
        {
          'question': 'Explain',
          'type': 'essay',
          'options': <String>[],
        },
      ]);
      expect(pack.localScore(['a', 'a', null, 'text']), (score: 0, total: 2));
    });

    test('fromMap tolerates string timestamps and padded ids', () {
      final pack = QuizOfflinePack.fromMap({
        'quiz_id': ' q1 ',
        'owner_uid': ' u1 ',
        'fetched_at_ms': '1700000000000',
        'quiz': {'id': 'q1', 'questions': const []},
      });
      expect(pack?.quizId, 'q1');
      expect(pack?.ownerUid, 'u1');
      expect(pack?.fetchedAtMs, 1700000000000);
      final nan = QuizOfflinePack.fromMap({
        'quiz_id': 'q1',
        'owner_uid': 'u1',
        'fetched_at_ms': double.nan,
        'quiz': {'id': 'q1'},
      });
      expect(nan?.fetchedAtMs, 0);
    });
  });

  group('QuizOfflinePackStore robustness', () {
    late SharedPreferences prefs;
    late QuizOfflinePackStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = QuizOfflinePackStore(prefs: prefs);
    });

    QuizOfflinePack packFor(String quizId, String owner) => QuizOfflinePack(
          quizId: quizId,
          ownerUid: owner,
          fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
          quiz: {
            'id': quizId,
            'questions': [
              {
                'question': 'Pick',
                'options': ['a', 'b'],
                'correctIndex': 1,
              },
            ],
          },
        );

    test('padded ids save and load in the same slot; empty ids never save',
        () async {
      await store.save(packFor(' q1 ', ' u1 '));
      expect((await store.load('q1', 'u1'))?.quizId, 'q1');
      await store.save(packFor('  ', 'u1'));
      await store.save(packFor('q2', ''));
      expect(prefs.getKeys().where((k) => k.contains('pack_v2')), hasLength(1));
    });

    test('a tampered negative-length key cannot crash eviction', () async {
      await prefs.setString('qs_quiz_pack_v2_-1_x_y', 'junk');
      for (var i = 0; i < 11; i++) {
        await store.save(packFor('q$i', 'u1'));
      }
      expect(await store.load('q10', 'u1'), isNotNull);
    });

    test('duplicated index entries do not evict a real pack', () async {
      for (var i = 0; i < 10; i++) {
        await store.save(packFor('q$i', 'u1'));
      }
      final index =
          jsonDecode(prefs.getString('qs_quiz_packs_index_v1')!) as List;
      await prefs.setString(
        'qs_quiz_packs_index_v1',
        jsonEncode([...index, ...index]),
      );
      await store.save(packFor('q0', 'u1'));
      for (var i = 0; i < 10; i++) {
        expect(await store.load('q$i', 'u1'), isNotNull, reason: 'q$i');
      }
    });

    test('corrupt owner slot falls back to a good legacy pack same load',
        () async {
      final legacy = packFor('q1', 'u1');
      await prefs.setString('qs_quiz_pack_v1_q1', jsonEncode(legacy.toMap()));
      await prefs.setString('qs_quiz_pack_v2_2_u1_q1', 'v2:not-base64!!');
      final loaded = await store.load('q1', 'u1');
      expect(loaded?.verdict(0, 1), isTrue);
    });

    test("another account's legacy pack is never deleted by a load", () async {
      final other = QuizOfflinePack(
        quizId: 'different',
        ownerUid: 'u2',
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: const {'id': 'different', 'questions': []},
      );
      await prefs.setString('qs_quiz_pack_v1_q1', jsonEncode(other.toMap()));
      expect(await store.load('q1', 'u1'), isNull);
      expect(prefs.getString('qs_quiz_pack_v1_q1'), isNotNull);
    });
  });
}
