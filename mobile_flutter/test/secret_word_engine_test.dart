import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';

void main() {
  test('every board is complete, and no two words share a letter', () {
    for (var seed = 1; seed <= 25; seed++) {
      final puzzle = buildSecretWordPuzzle(seed: seed);
      final reason = 'seed $seed';

      expect(puzzle.words.length, greaterThanOrEqualTo(secretWordMinCount),
          reason: reason);
      expect(puzzle.words.length, lessThanOrEqualTo(secretWordMaxCount),
          reason: reason);

      // No cell belongs to two words: this is the rule the player asked for.
      final seen = <(int, int)>{};
      for (final placed in puzzle.words) {
        expect(placed.cells.length, placed.word.length, reason: reason);
        expect(cellsFormStraightLine(placed.cells), isTrue,
            reason: '$reason ${placed.word}');
        for (var i = 0; i < placed.word.length; i++) {
          final cell = placed.cells[i];
          expect(seen.add(cell), isTrue,
              reason: '$reason ${placed.word} shares $cell');
          expect(puzzle.letterAt(cell.$1, cell.$2), placed.word[i],
              reason: reason);
        }
      }

      // The leftovers are exactly the cells no word uses, and the letters on
      // them are the answer's letters plus a few decoys, nothing else.
      final empty = <(int, int)>[];
      for (var row = 0; row < puzzle.rows; row++) {
        for (var column = 0; column < puzzle.columns; column++) {
          expect(puzzle.letters[row][column], isNotNull,
              reason: '$reason hole at $row,$column');
          final inWord =
              puzzle.words.any((word) => word.cells.contains((row, column)));
          expect(puzzle.isWordCell(row, column), inWord,
              reason: '$reason word cell at $row,$column');
          if (!inWord) empty.add((row, column));
        }
      }
      expect(puzzle.leftoverCells, empty, reason: '$reason leftover cells');
      expect(puzzle.leftoverLetters.length, empty.length, reason: reason);
      for (var i = 0; i < empty.length; i++) {
        expect(puzzle.letterAt(empty[i].$1, empty[i].$2),
            puzzle.leftoverLetters[i],
            reason: '$reason leftover letter $i');
      }
      final decoys = empty.length - puzzle.answer.length;
      expect(decoys, greaterThanOrEqualTo(secretWordMinDecoys), reason: reason);
      expect(decoys, lessThanOrEqualTo(secretWordMaxDecoys), reason: reason);
      expect(wordsCoverAnswer(puzzle.leftoverLetters, puzzle.answer), isTrue,
          reason: '$reason answer not spellable');
      expect(puzzle.answer, puzzle.riddle.answer, reason: reason);

      // Different words, all three letters or longer.
      expect(puzzle.words.map((word) => word.word).toSet().length,
          puzzle.words.length,
          reason: reason);
      for (final placed in puzzle.words) {
        expect(placed.word.length, greaterThanOrEqualTo(3), reason: reason);
        expect(
            placed.word.length,
            lessThanOrEqualTo(
                puzzle.columns > puzzle.rows ? puzzle.columns : puzzle.rows),
            reason: reason);
      }
    }
  });

  test('a board is built out of long words, not only short ones', () {
    for (var seed = 1; seed <= 10; seed++) {
      final puzzle = buildSecretWordPuzzle(seed: seed);
      final longest = puzzle.words
          .map((placed) => placed.word.length)
          .reduce((a, b) => a > b ? a : b);
      expect(longest, greaterThanOrEqualTo(4),
          reason: 'seed $seed has no long word');
    }
  });

  test('the pool is the web board: five letter answer plus four decoys', () {
    for (var seed = 1; seed <= 10; seed++) {
      final puzzle = buildSecretWordPuzzle(seed: seed);
      final reason = 'seed $seed';
      expect(puzzle.answer.length, secretWordAnswerLength, reason: reason);
      expect(puzzle.leftoverLetters.length,
          secretWordAnswerLength + secretWordDecoys,
          reason: reason);
      // The leftovers are what the grid shows: no pad, no hidden cell.
      final used =
          puzzle.words.fold<int>(0, (sum, word) => sum + word.word.length);
      expect(puzzle.leftoverCells.length, puzzle.rows * puzzle.columns - used,
          reason: reason);
    }
  });

  test('no two words share a cell, and every word crosses another path', () {
    for (var seed = 1; seed <= 60; seed++) {
      final puzzle = buildSecretWordPuzzle(seed: seed);
      final reason = 'seed $seed';

      final seen = <(int, int)>{};
      for (final placed in puzzle.words) {
        for (final cell in placed.cells) {
          expect(seen.add(cell), isTrue, reason: '$reason ${placed.word} shares $cell');
        }
      }

      expect(everyWordCrosses(puzzle.words), isTrue,
          reason: '$reason has a word that crosses nothing');
      expect(crossings(puzzle.words), isNotEmpty, reason: reason);
    }
  });

  test('a crossing is counted where the strokes meet, not where they touch', () {
    // Two parallel runs never meet.
    expect(wordPathsCross([(1, 0), (1, 1), (1, 2)], [(2, 0), (2, 1), (2, 2)]), isFalse);
    // A vertical run sharing a cell with a horizontal one is a touch, not a crossing.
    expect(wordPathsCross([(2, 0), (2, 1), (2, 2), (2, 3)], [(0, 1), (1, 1), (2, 1), (3, 1)]), isFalse);
    // Crossing between cells: the vertical run passes between two letters.
    expect(wordPathsCross([(2, 0), (2, 2)], [(1, 1), (3, 1)]), isTrue);
  });

  test('every word runs the way Arabic reads: right to left, top to bottom',
      () {
    for (var seed = 1; seed <= 25; seed++) {
      final puzzle = buildSecretWordPuzzle(seed: seed);
      for (final placed in puzzle.words) {
        final first = placed.cells.first;
        final last = placed.cells.last;
        final reason = 'seed $seed, ${placed.word} ${placed.cells}';
        if (first.$2 != last.$2) {
          final rightmost = placed.cells
              .map((cell) => cell.$2)
              .reduce((a, b) => a > b ? a : b);
          expect(first.$2, rightmost, reason: '$reason runs left to right');
        } else {
          final topmost = placed.cells
              .map((cell) => cell.$1)
              .reduce((a, b) => a < b ? a : b);
          expect(first.$1, topmost, reason: '$reason runs bottom to top');
        }
      }
    }
  });

  test(
      'every riddle is five letters, and the board answers the riddle it shows',
      () {
    for (final riddle in secretWordRiddles) {
      expect(riddle.answer.length, secretWordAnswerLength,
          reason:
              'riddle "${riddle.question}" has a ${riddle.answer.length} letter answer');
      expect(riddle.question.contains(riddle.answer), isFalse,
          reason: 'riddle "${riddle.question}" gives its own answer away');
    }
    // The bank is a set of answers, not a set of questions sharing one.
    expect(secretWordRiddles.map((riddle) => riddle.answer).toSet().length,
        secretWordRiddles.length);
    // And the board carries the riddle's own answer, never another entry's.
    for (var seed = 1; seed <= 10; seed++) {
      final puzzle = buildSecretWordPuzzle(seed: seed);
      expect(puzzle.answer, puzzle.riddle.answer, reason: 'seed $seed');
      expect(puzzle.answer.length, secretWordAnswerLength,
          reason: 'seed $seed');
    }
  });

  test('the riddle can be chosen by the caller', () {
    final riddle = secretWordRiddles.first;
    final puzzle = buildSecretWordPuzzle(seed: 7, riddle: riddle);
    expect(puzzle.answer, riddle.answer);
    expect(wordsCoverAnswer(puzzle.leftoverLetters, riddle.answer), isTrue);
  });

  test('cellsBetween walks a row, a column and a diagonal', () {
    expect(cellsBetween((0, 0), (0, 3)), [(0, 0), (0, 1), (0, 2), (0, 3)]);
    expect(cellsBetween((3, 2), (0, 2)), [(3, 2), (2, 2), (1, 2), (0, 2)]);
    expect(cellsBetween((1, 1), (3, 3)), [(1, 1), (2, 2), (3, 3)]);
    expect(cellsBetween((0, 0), (2, 3)), isNull);
  });

  test('a straight line of two letters is not a word', () {
    expect(cellsFormStraightLine([(0, 1), (0, 0)]), isFalse);
    // Right to left is a run; left to right is a word spelled backwards and is
    // not one of the directions a word may take.
    expect(cellsFormStraightLine([(0, 2), (0, 1), (0, 0)]), isTrue);
    expect(cellsFormStraightLine([(0, 0), (0, 1), (0, 2)]), isFalse);
    expect(cellsFormStraightLine([(0, 3), (1, 2), (2, 1), (3, 0)]), isTrue);
    expect(cellsFormStraightLine([(0, 0), (1, 1), (2, 3)]), isFalse);
  });

  test('the small letter forms are the same letter when matching', () {
    // The board is written in plain letters, but a word list can carry the
    // written forms. Both sides are normalised, so a word is never unfindable
    // because of a haa against a taa marbuta, or a hamza alef against a bare one.
    expect(normaliseArabicWord('مهندسة'), normaliseArabicWord('مهندسه'));
    expect(normaliseArabicWord('أستاذة'), normaliseArabicWord('استاذه'));
    expect(normaliseArabicWord('مستشفى'), normaliseArabicWord('مستشفي'));
    for (var seed = 1; seed <= 5; seed++) {
      final puzzle = buildSecretWordPuzzle(seed: seed);
      for (final placed in puzzle.words) {
        final onBoard = placed.cells
            .map((cell) => puzzle.letterAt(cell.$1, cell.$2))
            .join();
        expect(normaliseArabicWord(onBoard), normaliseArabicWord(placed.word),
            reason: 'seed $seed ${placed.word}');
      }
    }
  });

  test('wordsCoverAnswer counts repeats over a pool of letters', () {
    expect(
        wordsCoverAnswer(
            ['ق', 'م', 'ر', 'ع', 'ل', 'م', 'ك', 'ت', 'ا', 'ب'], 'القمر'),
        isTrue);
    expect(wordsCoverAnswer(['ق', 'م', 'ر'], 'القمر'), isFalse);
    // السلام needs the alef and the lam twice.
    expect(wordsCoverAnswer(['س', 'ل', 'ا', 'م'], 'السلام'), isFalse);
    expect(wordsCoverAnswer(['س', 'ل', 'ا', 'م', 'ا', 'ل'], 'السلام'), isTrue);
  });
}
