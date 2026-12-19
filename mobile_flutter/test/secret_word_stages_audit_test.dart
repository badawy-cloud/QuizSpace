// The audit of the thirty authored stages against the board rules: every word is
// one straight run whose letters are the grid's, no cell belongs to two words,
// and the cells no word uses are exactly the password's letters.
//
// Crossing is checked here too, with the engine's own definition: a word's path
// is the line between the centres of its first and last cell, and two paths cross
// when those lines meet between cells. A meeting at a cell is the words touching,
// not crossing, and sharing a cell is forbidden outright, so the two rules never
// fight.
//
// The floor is the owner's own file, not an ideal: his stage one crosses eight
// times, and several of his stages do not cross at all, so "every word crosses"
// was never the rule. Every stage must cross at least once, except the stages
// named in [knownGapStages] with their reason. That list may only shrink: a stage
// off it that stops crossing fails as a regression, and a stage on it that starts
// crossing fails as a stale excuse.

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_engine.dart';
import 'package:quizspace_mobile/arcade/secret_word_stages.dart';

/// The stages that do not cross yet, and why. A row and a column meet only at a
/// cell, which is touching rather than crossing, so a board whose words all run
/// along rows and columns has no crossing at all however many words it holds.
/// These nine were re-laid that way. The list can only shrink.
const Map<int, String> knownGapStages = {
  2: 'six words along their own rows, and the one diagonal does not reach them',
  3: 'six rows and one column: every meeting is at a cell',
  4: 'six rows and one column: every meeting is at a cell',
  5: 'six rows and one column: every meeting is at a cell',
  12: 'seven rows and two columns: every meeting is at a cell',
  17: 'every word runs along a row or a column, so every meeting is at a cell',
  23: 'nine rows and three columns: every meeting is at a cell',
  24: 'nine rows and four columns: every meeting is at a cell',
  28: 'nine rows and three columns: every meeting is at a cell',
};

/// Whether the cells run in one straight line: the same step from each cell to
/// the next, and never the same cell twice.
bool _isStraightRun(List<(int, int)> cells) {
  if (cells.length < 2) return false;
  final dr = cells[1].$1 - cells[0].$1;
  final dc = cells[1].$2 - cells[0].$2;
  if (dr == 0 && dc == 0) return false;
  for (var i = 1; i < cells.length; i++) {
    if (cells[i].$1 - cells[i - 1].$1 != dr ||
        cells[i].$2 - cells[i - 1].$2 != dc) {
      return false;
    }
  }
  return true;
}

void main() {
  test('every stage is a complete board whose leftovers spell its password', () {
    final problems = <String>[];
    for (final stage in secretWordStages) {
      final puzzle = puzzleFromStage(stage);
      final reason = 'stage ${stage.id} (${stage.title})';

      // Every word is a straight run whose letters match the grid. The run is
      // checked here rather than with cellsFormStraightLine: that one answers a
      // narrower question, whether a run is one the board generator may place,
      // and the authored ladder uses directions the generator does not.
      for (final placed in puzzle.words) {
        if (!_isStraightRun(placed.cells)) {
          problems.add('$reason: ${placed.word} is not a straight run');
          continue;
        }
        for (var i = 0; i < placed.cells.length; i++) {
          final cell = placed.cells[i];
          if (puzzle.letterAt(cell.$1, cell.$2) != placed.word[i]) {
            problems.add('$reason: ${placed.word} does not match the grid at $cell');
            break;
          }
        }
      }

      // No cell in two words.
      final seen = <(int, int)>{};
      for (final placed in puzzle.words) {
        for (final cell in placed.cells) {
          if (!seen.add(cell)) problems.add('$reason: $cell is in two words');
        }
      }

      // The leftovers are the cells no word uses, and they spell the password.
      final unused = <(int, int)>[];
      for (var row = 0; row < stage.size; row++) {
        for (var column = 0; column < stage.size; column++) {
          if (!seen.contains((row, column))) unused.add((row, column));
        }
      }
      if (unused.length != puzzle.leftoverCells.length) {
        problems.add('$reason: ${unused.length} cells unused but ${puzzle.leftoverCells.length} password cells');
      }
      // The letters are the password's, repeats counted. Their order is not the
      // password's: the ladder shuffles them so the password phase stays a
      // puzzle, which the web's own validator says is on purpose.
      final leftovers = [...puzzle.leftoverLetters]..sort();
      final answer = stage.password.split('')..sort();
      if (leftovers.join() != answer.join()) {
        problems.add('$reason: leftovers are ${puzzle.leftoverLetters.join()}, '
            'which cannot spell ${stage.password}');
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('every stage crosses, except the stages recorded as gaps', () {
    var totalCrossings = 0;
    var totalWords = 0;
    final regressions = <String>[];
    final stale = <String>[];
    final lines = <String>[];

    for (final stage in secretWordStages) {
      final puzzle = puzzleFromStage(stage);
      var crossings = 0;
      for (var i = 0; i < puzzle.words.length; i++) {
        for (var j = i + 1; j < puzzle.words.length; j++) {
          if (wordPathsCross(puzzle.words[i].cells, puzzle.words[j].cells)) {
            crossings += 1;
          }
        }
      }
      totalCrossings += crossings;
      totalWords += puzzle.words.length;
      final listed = knownGapStages.containsKey(stage.id);
      lines.add('stage ${stage.id} (${stage.title}): '
          '$crossings crossing(s) over ${puzzle.words.length} word(s)'
          '${listed ? ' — recorded gap' : ''}');
      if (crossings == 0 && !listed) {
        regressions.add('stage ${stage.id} (${stage.title}) has no crossing and '
            'is not one of the recorded gaps');
      }
      if (crossings > 0 && listed) {
        stale.add('stage ${stage.id} (${stage.title}) now crosses $crossings '
            'time(s) and is still listed as a gap: drop it from the list');
      }
    }

    final perWord = totalWords == 0 ? 0 : totalCrossings / totalWords;
    // ignore: avoid_print
    print('crossings across the ladder: $totalCrossings over $totalWords words, '
        '${perWord.toStringAsFixed(2)} per word\n${lines.join('\n')}');

    for (final id in knownGapStages.keys) {
      expect(secretWordStages.any((stage) => stage.id == id), isTrue,
          reason: 'stage $id is recorded as a gap but the ladder has no such stage');
    }
    expect(regressions, isEmpty,
        reason: 'stages that lost their crossing:\n${regressions.join('\n')}');
    expect(stale, isEmpty,
        reason: 'the gap list is out of date:\n${stale.join('\n')}');
  });
}
