// «كلمة السر» — the app's word board, the way the game is actually played.
//
// Words are hidden in the grid in all eight directions. The player crosses them
// out, and what is LEFT on the board when the last word falls is the set of
// letters the secret word is worked out from: the answer's own letters plus a
// few decoys, and nothing else. Three rules decide the shape of a board:
//
//  * A letter belongs to exactly one word. Words never cross and never share a
//    cell, so a letter is found once and belongs to one word.
//  * The cells no word uses are exactly the answer's letters plus a small set
//    of decoys. The grid is sized to leave that many cells, never padded.
//  * The answer is therefore always spellable from the leftovers, repeats and
//    all, and the leftovers are what the player sees on the grid at the end.
//
// Letters are plain Arabic without hamza forms, tashkeel or taa marbuta, so a
// word is always written the way it is read off the grid.
import 'dart:math';

import 'secret_word_stages.dart';

/// The grids a board can be built on. The first one that can hold the words and
/// leave the right number of leftover cells wins; a taller grid is the fallback
/// when a 7×7 would have to drop too many words to leave enough letters.
const List<(int, int)> secretWordGridSizes = [
  (6, 6),
  (6, 7),
  (7, 6),
  (7, 7),
  (6, 8),
  (8, 6),
  (7, 8),
  (8, 8),
];

/// The default grid, for anything that needs a number before a board exists.
const int secretWordSize = 7;

/// How many words a board carries at most, and at least.
const int secretWordMaxCount = 12;
const int secretWordMinCount = 6;

/// The secret word is five letters, and exactly this many decoy letters sit
/// among the leftovers beside it, so the pool under the riddle is always nine
/// letters: the five the answer is spelled from and four that are not.
const int secretWordAnswerLength = 5;
const int secretWordDecoys = 4;

/// How many decoy letters sit among the leftovers beyond the answer itself.
/// A few: enough to make the choice a choice, not so many that the pool is the
/// whole board again.
const int secretWordMinDecoys = 2;
const int secretWordMaxDecoys = 6;

/// Words that can be hidden. Three or four letters: with no two words sharing a
/// letter, twelve longer words do not fit on a 7×7 board.
const List<String> secretWordBank = [
  'سماء', 'نجم', 'شمس', 'قمر', 'بحر', 'جبل', 'نور', 'علم', 'حلم', 'وطن',
  'قلب', 'عقل', 'طريق', 'صديق', 'شجرة', 'طائر', 'ماء', 'نار', 'هواء', 'ارض',
  'كتاب', 'قلم', 'باب', 'بيت', 'معلم', 'طالب', 'درس', 'نجاح', 'صبر', 'امل',
  'عمل', 'فكر', 'عدل', 'حق', 'خير', 'سلام', 'حب', 'ضحك', 'سفر', 'زرع',
  'سوق', 'ليل', 'نهار', 'فجر', 'ظل', 'مطر', 'ريح', 'نهر', 'حجر', 'ذهب',
  'جسر', 'مفتاح', 'سراج', 'شاطئ', 'مركب', 'حكيم', 'امير', 'وزير', 'جيش', 'سيف',
  // Five and six letter words, so a board can be built out of long words and
  // not only short ones: no two words share a letter, so the count follows
  // whatever the longest words leave room for.
  'مدرسه',
  'مكتبه',
  'حديقه',
  'سياره',
  'ملعقه',
  'طاوله',
  'نافذه',
  'سفينه',
  'حقيبه',
  'مزرعه',
  'سبوره',
  'فاكهه',
  'جامعه',
  'مهندس',
  'معلمه',
  'مدينه',
  'مشاعر',
  'شوارع',
  'مساجد',
  'مكاتب',
  'حدائق',
  'ملاعب',
  'مكتبات',
  'سيارات',
  'معلمات',
  'طاولات',
  'مفاتيح',
  'مهندسه',
  'استاذه',
];

/// One riddle and the word it answers. The answer is spelled from the letters
/// of the words the player found, never typed.
class SecretWordRiddle {
  const SecretWordRiddle({required this.question, required this.answer});

  final String question;
  final String answer;
}

/// Every question is written for its own answer, and every answer is five
/// letters. The two are one entry on purpose: a question and an answer kept in
/// separate lists drift apart the moment either is edited, and a riddle whose
/// answer is not the word its question asks for is unplayable.
const List<SecretWordRiddle> secretWordRiddles = [
  SecretWordRiddle(
    question:
        'بيطلع كل ليلة في السما وبينوّر، وشكله بيتغيّر على مدار الشهر. إيه هو؟',
    answer: 'القمر',
  ),
  SecretWordRiddle(
    question: 'أقرب نجم لينا، بيصحّينا الصبح وبيغيب بالليل. إيه هو؟',
    answer: 'الشمس',
  ),
  SecretWordRiddle(
    question: 'بنكتب بيه على الورق، وبيحتاج حبر عشان يشتغل. إيه هو؟',
    answer: 'القلم',
  ),
  SecretWordRiddle(
    question: 'بينزل من السما في الشتا، وبيخلّي الأرض تخضر. إيه هو؟',
    answer: 'المطر',
  ),
  SecretWordRiddle(
    question: 'بيدق جوّه صدرك من غير ما توقّفه، وبيحب. إيه هو؟',
    answer: 'القلب',
  ),
  SecretWordRiddle(
    question: 'ميّة مالحه كبيرة، فيها مراكب وسمك، وبنسبح فيها. إيه هي؟',
    answer: 'البحر',
  ),
];

/// Letters that fill the cells no word uses, so the board reads as a full grid
/// and an empty gap never marks where a word is not.
const List<String> secretFillerLetters = [
  'ا',
  'ب',
  'ت',
  'ح',
  'خ',
  'ر',
  'س',
  'ش',
  'ص',
  'ط',
  'ع',
  'ق',
  'ك',
  'ل',
  'م',
  'ن',
  'ه',
  'و',
  'ي',
];

/// The eight directions a word can run in.
/// The ways a word may run, in row and column steps.
///
/// Arabic is read right to left and top to bottom, so a word's first letter has
/// to be the rightmost cell of a horizontal or diagonal run and the topmost cell
/// of a vertical one. A board that lets a word run left to right spells it
/// backwards, which is the first thing a player notices, so the four mirrored
/// directions are not used at all.
const List<(int, int)> secretWordDirections = [
  (0, -1), // right to left
  (1, -1), // down and to the left
  (-1, -1), // up and to the left
  (1, 0), // top to bottom
];

class PlacedWord {
  const PlacedWord({required this.word, required this.cells});

  final String word;

  /// Row and column of each letter, in reading order of the word.
  final List<(int, int)> cells;
}

class SecretWordPuzzle {
  const SecretWordPuzzle({
    required this.rows,
    required this.columns,
    required this.letters,
    required this.words,
    required this.riddle,
    required this.answer,
    required this.wordCells,
    required this.leftoverCells,
    required this.leftoverLetters,
  });

  final int rows;
  final int columns;

  /// Row-major grid. Every cell carries a letter: the words, and the leftovers
  /// that spell the answer once the words are crossed out.
  final List<List<String?>> letters;
  final List<PlacedWord> words;
  final SecretWordRiddle riddle;
  final String answer;

  /// Every cell a listed word runs through. No two words share one.
  final Set<(int, int)> wordCells;

  /// The cells no word uses, in reading order, and the letters sitting in them.
  /// This is the pool the secret word is spelled from, and it is the same set
  /// the grid shows once every word is crossed out.
  final List<(int, int)> leftoverCells;
  final List<String> leftoverLetters;

  String letterAt(int row, int column) => letters[row][column] ?? '';

  bool isWordCell(int row, int column) => wordCells.contains((row, column));

  /// Whether [cell] is one of the cells that survive the words.
  bool isLeftoverCell((int, int) cell) => leftoverCells.contains(cell);
}

/// A board played from a fixed stage, the way the ladder plays it.
///
/// Nothing is generated: the grid, the words and their cells come from the stage
/// row, and the leftover cells are the stage's own password cells. Those cells
/// hold exactly the password's letters, repeats counted, but the ladder shuffles
/// their order on purpose, so what is left on the board is the answer's letters
/// in the answer's own arrangement only after the player arranges them.
SecretWordPuzzle puzzleFromStage(SecretWordStage stage) {
  final words = [
    for (final placed in stage.placed) PlacedWord(word: placed.word, cells: placed.cells),
  ];
  final leftoverLetters = [
    for (final cell in stage.passwordCells) stage.grid[cell.$1][cell.$2],
  ];
  return SecretWordPuzzle(
    rows: stage.size,
    columns: stage.size,
    letters: stage.grid,
    words: words,
    riddle: SecretWordRiddle(question: stage.clue, answer: stage.password),
    answer: stage.password,
    wordCells: {for (final word in words) ...word.cells},
    leftoverCells: stage.passwordCells,
    leftoverLetters: leftoverLetters,
  );
}

/// Builds a complete board. Throws [StateError] only if every attempt failed,
/// which the test suite guards against.
SecretWordPuzzle buildSecretWordPuzzle({int? seed, SecretWordRiddle? riddle}) {
  final random = Random(seed ?? DateTime.now().millisecondsSinceEpoch);
  final chosenRiddle =
      riddle ?? secretWordRiddles[random.nextInt(secretWordRiddles.length)];
  // The smallest grid that can hold the words and leave the right number of
  // cells wins, so the board stays 7×7 unless a 7×7 would have to drop so many
  // words that the leftovers would not cover the answer.
  for (final size in secretWordGridSizes) {
    SecretWordPuzzle? best;
    for (var attempt = 0; attempt < 400; attempt++) {
      final puzzle = _attempt(random, chosenRiddle, size);
      if (puzzle == null) continue;
      if (best == null || _isBetter(puzzle, best)) best = puzzle;
      if (best.words.length >= secretWordMaxCount) break;
    }
    if (best != null) return best;
  }
  throw StateError('could not build a secret word board');
}

/// More words wins; at the same count, more letters wins, so a board of long
/// words beats a board of short ones.
bool _isBetter(SecretWordPuzzle candidate, SecretWordPuzzle current) {
  final byCount = candidate.words.length.compareTo(current.words.length);
  if (byCount != 0) return byCount > 0;
  return candidate.words.fold<int>(0, (sum, word) => sum + word.word.length) >
      current.words.fold<int>(0, (sum, word) => sum + word.word.length);
}

SecretWordPuzzle? _attempt(
    Random random, SecretWordRiddle riddle, (int, int) size) {
  final rows = size.$1;
  final columns = size.$2;
  final grid = List.generate(rows, (_) => List<String?>.filled(columns, null));

  // Longest words first, so the board is built out of five and six letter
  // words and the short ones only fill what is left.
  final order = [...secretWordBank.where((word) => word.length >= 3)]
    ..shuffle(random);
  order.sort((a, b) => b.length.compareTo(a.length));

  // What has to be left over is fixed: the answer's letters plus its decoys.
  // Words are placed until the cells left unclaimed are exactly that many, so
  // the grid is sized to the leftovers rather than padded after the fact.
  final targetLeftovers = riddle.answer.length + secretWordDecoys;
  final targetUsed = rows * columns - targetLeftovers;

  final placed = <PlacedWord>[];
  var used = 0;
  for (final word in order) {
    if (placed.length >= secretWordMaxCount) break;
    if (used + word.length > targetUsed) continue;
    final spots = _spotsFor(grid, word);
    if (spots.isEmpty) continue;
    final cells = spots[random.nextInt(spots.length)];
    for (var i = 0; i < word.length; i++) {
      grid[cells[i].$1][cells[i].$2] = word[i];
    }
    placed.add(PlacedWord(word: word, cells: cells));
    used += word.length;
  }
  if (placed.length < secretWordMinCount) return null;
  if (used != targetUsed) return null;
  // No two words share a cell, and the paths must visibly cross: a board whose
  // words all stand apart is not the board the game is played on.
  if (!everyWordCrosses(placed)) return null;

  // What no word uses is what the player has left to work the answer out of:
  // the answer's own letters plus a few decoys. The grid is chosen to leave
  // that many cells, so this is a fit test rather than a pad.
  final leftovers = <(int, int)>[];
  for (var row = 0; row < rows; row++) {
    for (var column = 0; column < columns; column++) {
      if (grid[row][column] == null) leftovers.add((row, column));
    }
  }
  if (leftovers.length != targetLeftovers) return null;
  final decoyCount = secretWordDecoys;

  final letters = <String>[
    ...riddle.answer.split(''),
    for (var i = 0; i < decoyCount; i++)
      secretFillerLetters[random.nextInt(secretFillerLetters.length)],
  ]..shuffle(random);
  final leftoverLetters = <String>[];
  for (var i = 0; i < leftovers.length; i++) {
    grid[leftovers[i].$1][leftovers[i].$2] = letters[i];
    leftoverLetters.add(letters[i]);
  }

  return SecretWordPuzzle(
    rows: rows,
    columns: columns,
    letters: grid,
    words: placed,
    riddle: riddle,
    answer: riddle.answer,
    wordCells: {for (final word in placed) ...word.cells},
    leftoverCells: leftovers,
    leftoverLetters: leftoverLetters,
  );
}

/// Every place [word] fits without touching a cell another word already owns.
List<List<(int, int)>> _spotsFor(List<List<String?>> grid, String word) {
  final rows = grid.length;
  final columns = grid.first.length;
  final spots = <List<(int, int)>>[];
  for (final direction in secretWordDirections) {
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final cells = <(int, int)>[];
        var ok = true;
        for (var i = 0; i < word.length; i++) {
          final r = row + direction.$1 * i;
          final c = column + direction.$2 * i;
          if (r < 0 ||
              c < 0 ||
              r >= rows ||
              c >= columns ||
              grid[r][c] != null) {
            ok = false;
            break;
          }
          cells.add((r, c));
        }
        if (ok) spots.add(cells);
      }
    }
  }
  return spots;
}

/// Whether [cells] run in a straight line in one of the eight directions.
bool cellsFormStraightLine(List<(int, int)> cells) {
  if (cells.length < 3) return false;
  final dr = cells[1].$1 - cells[0].$1;
  final dc = cells[1].$2 - cells[0].$2;
  if (!secretWordDirections.contains((dr, dc))) return false;
  for (var i = 1; i < cells.length; i++) {
    if (cells[i].$1 - cells[i - 1].$1 != dr ||
        cells[i].$2 - cells[i - 1].$2 != dc) {
      return false;
    }
  }
  return true;
}

/// Whether two words' paths cross each other between their letters.
///
/// A word is a straight run of cells, so its path is one segment from its first
/// letter to its last. Two paths cross when those segments meet at a point that
/// is not a shared cell: the ribbons pass over one another, which is what makes a
/// board look woven rather than stacked. Sharing a cell is a different thing and
/// is forbidden outright, so a meeting at a cell never counts as a crossing.
bool wordPathsCross(List<(int, int)> first, List<(int, int)> second) {
  if (first.isEmpty || second.isEmpty) return false;
  final a1 = _point(first.first);
  final a2 = _point(first.last);
  final b1 = _point(second.first);
  final b2 = _point(second.last);
  final meeting = _segmentMeeting(a1, a2, b1, b2);
  if (meeting == null) return false;
  // A meeting that lands on a cell of either word is the words touching, not
  // crossing: the strokes would overlap at a letter rather than weave.
  for (final cell in [...first, ...second]) {
    final p = _point(cell);
    if ((meeting.$1 - p.$1).abs() < 1e-9 && (meeting.$2 - p.$2).abs() < 1e-9) return false;
  }
  // A cell intersection was rejected above; this meeting is between cells.
  return true;
}

(double, double) _point((int, int) cell) => (cell.$2.toDouble(), cell.$1.toDouble());

/// The single point where two segments cross, or null when they do not cross
/// properly (parallel, touching at an end, or not meeting at all).
(double, double)? _segmentMeeting((double, double) a1, (double, double) a2, (double, double) b1, (double, double) b2) {
  final d1x = a2.$1 - a1.$1, d1y = a2.$2 - a1.$2;
  final d2x = b2.$1 - b1.$1, d2y = b2.$2 - b1.$2;
  final denominator = d1x * d2y - d1y * d2x;
  if (denominator.abs() < 1e-9) return null;
  final t = ((b1.$1 - a1.$1) * d2y - (b1.$2 - a1.$2) * d2x) / denominator;
  final u = ((b1.$1 - a1.$1) * d1y - (b1.$2 - a1.$2) * d1x) / denominator;
  if (t <= 0 || t >= 1 || u <= 0 || u >= 1) return null;
  return (a1.$1 + t * d1x, a1.$2 + t * d1y);
}

/// Every pair of words on this board whose paths cross.
List<((int, int), (int, int))> crossings(List<PlacedWord> words) {
  final pairs = <((int, int), (int, int))>[];
  for (var i = 0; i < words.length; i++) {
    for (var j = i + 1; j < words.length; j++) {
      if (wordPathsCross(words[i].cells, words[j].cells)) {
        pairs.add((words[i].cells.first, words[j].cells.first));
      }
    }
  }
  return pairs;
}

/// Whether every word on the board crosses at least one other. A board where a
/// word stands alone is a board whose paths do not visibly cross.
bool everyWordCrosses(List<PlacedWord> words) {
  if (words.length < 2) return false;
  final crossed = <int>{};
  for (var i = 0; i < words.length; i++) {
    for (var j = i + 1; j < words.length; j++) {
      if (wordPathsCross(words[i].cells, words[j].cells)) {
        crossed
          ..add(i)
          ..add(j);
      }
    }
  }
  return crossed.length == words.length;
}

/// Cells between two grid points when they share a row, a column or a diagonal.
List<(int, int)>? cellsBetween((int, int) from, (int, int) to) {
  final dr = (to.$1 - from.$1).sign;
  final dc = (to.$2 - from.$2).sign;
  if (dr != 0 &&
      dc != 0 &&
      (to.$1 - from.$1).abs() != (to.$2 - from.$2).abs()) {
    return null;
  }
  if (dr == 0 && dc == 0) return [from];
  final cells = <(int, int)>[];
  var row = from.$1;
  var column = from.$2;
  while (true) {
    cells.add((row, column));
    if (row == to.$1 && column == to.$2) break;
    row += dr;
    column += dc;
  }
  return cells;
}

/// Whether [letters] carry every letter [answer] needs, counting repeats: the
/// answer can only be spelled out of letters that are actually there.
bool wordsCoverAnswer(Iterable<String> letters, String answer) {
  final pool = <String, int>{};
  for (final letter in letters) {
    pool[letter] = (pool[letter] ?? 0) + 1;
  }
  for (final letter in answer.split('')) {
    final left = (pool[letter] ?? 0) - 1;
    if (left < 0) return false;
    pool[letter] = left;
  }
  return true;
}

/// The same word written with the letters people actually type. A board is
/// built from plain letters, but a word list and a grid can disagree on the
/// small forms: taa marbuta against haa, the hamza forms against a bare alef,
/// alef maqsura against yaa. Matching normalises both sides, so a word can
/// never be unfindable because of a letter that only looks different.
String normaliseArabicWord(String word) {
  final buffer = StringBuffer();
  for (final rune in word.runes) {
    switch (String.fromCharCode(rune)) {
      case 'أ':
      case 'إ':
      case 'آ':
        buffer.write('ا');
      case 'ى':
        buffer.write('ي');
      case 'ة':
        buffer.write('ه');
      case 'ؤ':
        buffer.write('و');
      case 'ئ':
        buffer.write('ي');
      default:
        buffer.write(String.fromCharCode(rune));
    }
  }
  return buffer.toString();
}
