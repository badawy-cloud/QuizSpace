// «الكلمة الناقصة» engine arithmetic: score, stars, checking, dealing.

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/missing_letters_engine.dart';
import 'package:quizspace_mobile/arcade/missing_letters_levels.dart';

void main() {
  group('word score', () {
    test('40 + 10 per letter, first-try bonus, hint penalty, floor zero', () {
      expect(
        missingLettersWordScore(wordLength: 4, firstTry: true, hintUsed: false),
        100,
      );
      expect(
        missingLettersWordScore(
            wordLength: 4, firstTry: false, hintUsed: false),
        80,
      );
      expect(
        missingLettersWordScore(wordLength: 7, firstTry: true, hintUsed: true),
        100,
      );
      expect(
        missingLettersWordScore(wordLength: 4, firstTry: false, hintUsed: true),
        50,
      );
      expect(
        missingLettersWordScore(
          wordLength: 7,
          firstTry: true,
          hintUsed: false,
          revealed: true,
        ),
        0,
        reason: 'a revealed word pays nothing',
      );
    });
  });

  group('stars', () {
    test('clean run three, up to two penalties two, else one', () {
      expect(missingLettersStars(mistakes: 0, hints: 0), 3);
      expect(missingLettersStars(mistakes: 1, hints: 0), 2);
      expect(missingLettersStars(mistakes: 1, hints: 1), 2);
      expect(missingLettersStars(mistakes: 2, hints: 1), 1);
      expect(missingLettersStars(mistakes: 9, hints: 5), 1,
          reason: 'finishing always earns at least one star');
    });
  });

  group('checking and unlocking', () {
    test('only the exact answers in blank order check correct', () {
      final word = missingLettersLevels.first.words.first;
      expect(missingLettersCheck(word, word.answers), isTrue);
      expect(missingLettersCheck(word, [null]), isFalse);
      expect(missingLettersCheck(word, const []), isFalse);
      final twoBlank = missingLettersLevel(11).words.first;
      expect(
        missingLettersCheck(twoBlank, twoBlank.answers.reversed.toList()),
        isFalse,
      );
    });

    test('unlock is the next level, capped at the last', () {
      expect(missingLettersUnlockedLevel(0), 1);
      expect(missingLettersUnlockedLevel(5), 6);
      expect(missingLettersUnlockedLevel(29), 30);
      expect(missingLettersUnlockedLevel(30), 30);
      expect(missingLettersUnlockedLevel(99), 30);
    });

    test('level lookup clamps into the ladder', () {
      expect(missingLettersLevel(1).number, 1);
      expect(missingLettersLevel(0).number, 1);
      expect(missingLettersLevel(31).number, 30);
    });
  });

  group('dealing', () {
    test('the same word always deals the same bank', () {
      final level = missingLettersLevel(21);
      expect(missingLettersBankFor(level, 2), missingLettersBankFor(level, 2));
      expect(missingLettersDistractors(level, level.words[2]),
          missingLettersDistractors(level, level.words[2]));
    });

    test('a seed override shuffles but never changes the letters', () {
      final level = missingLettersLevel(26);
      final plain = missingLettersBankFor(level, 0)..sort();
      final seeded = missingLettersBankFor(level, 0, seed: 7)..sort();
      expect(seeded, plain);
    });

    test('confusable families cover the shape groups', () {
      expect(missingLettersConfusables('ب'), containsAll(['ت', 'ث', 'ن', 'ي']));
      expect(missingLettersConfusables('ج'), containsAll(['ح', 'خ']));
      expect(missingLettersConfusables('ة'), ['ه']);
      expect(missingLettersConfusables('م'), isEmpty);
    });
  });
}
