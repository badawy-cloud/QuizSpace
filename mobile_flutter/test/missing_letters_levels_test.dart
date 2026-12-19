// «الكلمة الناقصة» authored data guards: the ladder bands, clue honesty,
// and solvability of every word against the authored bank.
//
// Also cross-checked against the word-hunter bank (word_hunter_words):
// a pattern+category must not also fit a different hunter word, and a
// distractor substitution must never spell a hunter word — the player
// knows those words from the other game, so either would make a second
// defensible answer.

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/missing_letters_engine.dart';
import 'package:quizspace_mobile/arcade/missing_letters_levels.dart';
import 'package:quizspace_mobile/arcade/word_hunter_words.dart';

final _tashkeel = RegExp(r'[\u064B-\u065F\u0670]');

bool _isSubsequence(String needle, String haystack) {
  var at = 0;
  for (final rune in haystack.runes) {
    if (at < needle.runes.length && rune == needle.runes.elementAt(at)) {
      at++;
    }
  }
  return at == needle.runes.length;
}

void main() {
  group('ladder shape', () {
    test('thirty levels of five words, numbered in order', () {
      expect(missingLettersLevels, hasLength(30));
      for (var i = 0; i < 30; i++) {
        expect(missingLettersLevels[i].number, i + 1);
        expect(missingLettersLevels[i].words, hasLength(5),
            reason: 'level ${i + 1}');
      }
      expect(missingLettersBank, hasLength(150),
          reason: 'no word repeats anywhere in the ladder');
    });

    test('bank sizes and clocks follow the ladder', () {
      int bankFor(int n) => n <= 5
          ? 4
          : n <= 10
              ? 5
              : n <= 15
                  ? 6
                  : n <= 25
                      ? 7
                      : 8;
      int? secondsFor(int n) => n <= 15
          ? null
          : n <= 20
              ? 150
              : n <= 25
                  ? 120
                  : 90;
      for (final level in missingLettersLevels) {
        expect(level.bankSize, bankFor(level.number),
            reason: 'level ${level.number} bank');
        expect(level.seconds, secondsFor(level.number),
            reason: 'level ${level.number} clock');
      }
    });

    test('word lengths and blanks stay in band', () {
      for (final level in missingLettersLevels) {
        final n = level.number;
        for (final word in level.words) {
          final length = word.word.runes.length;
          final reason = 'L$n ${word.word}';
          if (n <= 5) {
            expect(length, 4, reason: reason);
            expect(word.missing, hasLength(1), reason: reason);
            expect(word.missing.single, greaterThan(0),
                reason: '$reason blank is never the first letter');
          } else if (n <= 10) {
            expect(length, inInclusiveRange(4, 5), reason: reason);
            expect(word.missing, hasLength(1), reason: reason);
          } else if (n <= 15) {
            expect(length, 5, reason: reason);
            expect(word.missing, hasLength(2), reason: reason);
            expect((word.missing[0] - word.missing[1]).abs(),
                greaterThanOrEqualTo(2),
                reason: '$reason blanks are non-adjacent');
          } else if (n <= 20) {
            expect(length, inInclusiveRange(5, 6), reason: reason);
            expect(word.missing, hasLength(2), reason: reason);
          } else if (n <= 25) {
            expect(length, 6, reason: reason);
            expect(word.missing, hasLength(2), reason: reason);
          } else {
            expect(length, inInclusiveRange(6, 7), reason: reason);
            expect(word.missing, hasLength(3), reason: reason);
          }
          expect(word.missing.toSet(), hasLength(word.missing.length),
              reason: '$reason blank indices unique');
          for (final index in word.missing) {
            expect(index, inInclusiveRange(0, length - 1), reason: reason);
          }
          expect(word.answers.toSet(), hasLength(word.answers.length),
              reason: '$reason answer letters distinct');
        }
      }
    });
  });

  group('words and clues', () {
    test('no tashkeel anywhere, categories and clues present', () {
      for (final level in missingLettersLevels) {
        for (final word in level.words) {
          expect(_tashkeel.hasMatch(word.word), isFalse, reason: word.word);
          expect(_tashkeel.hasMatch(word.clue), isFalse, reason: word.clue);
          expect(_tashkeel.hasMatch(word.category), isFalse);
          expect(word.category.trim(), isNotEmpty, reason: word.word);
          expect(word.clue.trim(), isNotEmpty, reason: word.word);
          expect(word.clue.runes.length, lessThanOrEqualTo(60),
              reason: '${word.word} clue stays one short line');
        }
      }
    });

    test('clues never contain the word or its letters in order', () {
      for (final level in missingLettersLevels) {
        for (final word in level.words) {
          expect(word.clue.contains(word.word), isFalse, reason: word.word);
          expect(_isSubsequence(word.word, word.clue), isFalse,
              reason: '${word.word}: ${word.clue}');
        }
      }
    });
  });

  group('solvability', () {
    test('pattern plus category matches exactly one authored word', () {
      final all = [
        for (final level in missingLettersLevels) ...level.words,
      ];
      for (final level in missingLettersLevels) {
        for (final word in level.words) {
          final matches = all.where((other) {
            if (other.category != word.category) return false;
            if (other.word.runes.length != word.word.runes.length) {
              return false;
            }
            final mine = word.word.runes.toList();
            final theirs = other.word.runes.toList();
            for (var i = 0; i < mine.length; i++) {
              if (!word.missing.contains(i) && mine[i] != theirs[i]) {
                return false;
              }
            }
            return true;
          }).toList();
          expect(matches, hasLength(1),
              reason: 'L${level.number} ${word.word} also matches '
                  '${matches.map((m) => m.word)}');
        }
      }
    });

    test('distractors never spell another authored word', () {
      for (final level in missingLettersLevels) {
        for (final word in level.words) {
          final distractors = missingLettersDistractors(level, word);
          expect(distractors, hasLength(level.bankSize - word.missing.length),
              reason: 'L${level.number} ${word.word} distractor count');
          expect(distractors.toSet(), hasLength(distractors.length),
              reason: '${word.word} distractors distinct');
          final runes = word.word.runes.toList();
          for (final distractor in distractors) {
            expect(word.word.contains(distractor), isFalse,
                reason: '${word.word} distractor $distractor already in word');
            for (final index in word.missing) {
              final substituted = [
                for (var i = 0; i < runes.length; i++)
                  i == index ? distractor : String.fromCharCode(runes[i]),
              ].join();
              expect(missingLettersBank.contains(substituted), isFalse,
                  reason: '${word.word} + $distractor = $substituted');
            }
          }
        }
      }
    });

    test('levels 21-25 distractors are confusable only', () {
      for (final level in missingLettersLevels) {
        if (level.number < 21 || level.number > 25) continue;
        for (final word in level.words) {
          final allowed = {
            for (final answer in word.answers)
              ...missingLettersConfusables(answer),
          };
          for (final distractor in missingLettersDistractors(level, word)) {
            expect(allowed.contains(distractor), isTrue,
                reason: 'L${level.number} ${word.word} distractor '
                    '$distractor is not confusable with ${word.answers}');
          }
        }
      }
    });

    test('every bank holds the answers exactly once plus distractors', () {
      for (final level in missingLettersLevels) {
        for (var i = 0; i < level.words.length; i++) {
          final word = level.words[i];
          final bank = missingLettersBankFor(level, i);
          expect(bank, hasLength(level.bankSize),
              reason: 'L${level.number} ${word.word} bank size');
          for (final answer in word.answers) {
            expect(bank.where((tile) => tile == answer), hasLength(1),
                reason: '${word.word} answer $answer in bank once');
          }
          expect(bank.toSet(), hasLength(bank.length),
              reason: '${word.word} bank tiles distinct');
        }
      }
    });
  });

  group('cross-check against the word-hunter bank', () {
    test('pattern plus category fits no other hunter word', () {
      for (final level in missingLettersLevels) {
        for (final word in level.words) {
          final mine = word.word.runes.toList();
          final matches = wordHunterWords.where((entry) {
            if (entry.category != word.category) return false;
            if (entry.word == word.word) return false;
            final theirs = entry.word.runes.toList();
            if (theirs.length != mine.length) return false;
            for (var i = 0; i < mine.length; i++) {
              if (!word.missing.contains(i) && mine[i] != theirs[i]) {
                return false;
              }
            }
            return true;
          }).toList();
          expect(matches, isEmpty,
              reason: 'L${level.number} ${word.word} (${word.category}) '
                  'also fits hunter ${matches.map((m) => m.word)}');
        }
      }
    });

    test('distractor substitutions never spell a hunter word', () {
      final hunterWords = {for (final entry in wordHunterWords) entry.word};
      for (final level in missingLettersLevels) {
        for (final word in level.words) {
          final runes = word.word.runes.toList();
          for (final distractor in missingLettersDistractors(level, word)) {
            for (final index in word.missing) {
              final substituted = [
                for (var i = 0; i < runes.length; i++)
                  i == index ? distractor : String.fromCharCode(runes[i]),
              ].join();
              expect(hunterWords.contains(substituted), isFalse,
                  reason: 'L${level.number} ${word.word} + $distractor '
                      '= $substituted (hunter bank)');
            }
          }
        }
      }
    });
  });
}
