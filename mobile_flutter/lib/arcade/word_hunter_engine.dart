// «صياد الكلمات» rules, pure and seeded: the level ladder, the deal, and
// the run's arithmetic. The screen owns pixels and timers; everything that
// decides what a word is worth or when a heart is lost lives here so it can
// be tested without a widget, mirroring the web's WordHunterGame.tsx and
// the ladder in src/data/wordHunterWords.ts value for value.
//
// A level game under the unlimited policy: play and rewards stay open all
// the time. Nothing here counts attempts or knows what day it is; the
// server's star cap and idempotency are unchanged by this file.

import 'dart:math' as math;

import 'word_hunter_words.dart';

/// The id both payout paths know this game by.
const String wordHunterGameId = 'word_hunter';

/// Points the first-letter hint stamps out of the score.
const int wordHunterHintCost = 30;

/// Hearts a run starts with; a wrong word or an empty bar costs one.
const int wordHunterMaxHearts = 3;

/// Every five solved words is a level, and the words lengthen with it.
int wordHunterLevel(int solved) => math.max(0, solved) ~/ 5 + 1;

/// The word lengths a level may deal: L1 3-4, L2 4-5, L3 5, L4 5-6,
/// L5 6, L6 and up 6-7.
({int min, int max}) wordHunterLengthRange(int level) {
  if (level <= 1) return (min: 3, max: 4);
  if (level == 2) return (min: 4, max: 5);
  if (level == 3) return (min: 5, max: 5);
  if (level == 4) return (min: 5, max: 6);
  if (level == 5) return (min: 6, max: 6);
  return (min: 6, max: 7);
}

/// Seconds on the bar for one word: wide at first, never under 15.
int wordHunterSeconds(int level) => math.max(15, 32 - level * 2);

/// The streak multiplier: ×1, then ×2 at a streak of 3, ×3 at 6.
int wordHunterMultiplier(int streak) =>
    1 + math.min(2, math.max(0, streak) ~/ 3);

/// What a caught word pays: its letters and the time left, times the
/// streak multiplier as it stood before this word.
int wordHunterGain({
  required int wordLength,
  required double timeLeft,
  required int streak,
}) =>
    (wordLength * 10 + timeLeft.ceil()) * wordHunterMultiplier(streak);

/// Stars for how deep the hunt went, before the server's own cap.
int wordHunterStars(int solved) => solved >= 15
    ? 3
    : solved >= 8
        ? 2
        : solved >= 1
            ? 1
            : 0;

/// One letterpress tile. Ids are unique within a run so two tiles carrying
/// the same letter never confuse the slots.
class WordHunterTile {
  const WordHunterTile({required this.id, required this.letter});

  final int id;
  final String letter;
}

/// A dealt word: the entry, its shuffled tiles, and the bar's seconds.
class WordHunterDeal {
  const WordHunterDeal({
    required this.entry,
    required this.tiles,
    required this.seconds,
  });

  final WordHunterEntry entry;
  final List<WordHunterTile> tiles;
  final int seconds;
}

/// Deals words for one run without repeating until the level's pool is
/// exhausted, then starts the pool over — the web's `usedWords` rule,
/// including its thin top pools (12 words at L5, 14 at L6+).
///
/// The [math.Random] is injectable so captures and tests deal the same hunt
/// every time; production passes a plain `Random()`.
class WordHunterDealer {
  WordHunterDealer({math.Random? random}) : _random = random ?? math.Random();

  final math.Random _random;
  final Set<String> _usedWords = {};
  int _tileSeq = 0;

  /// Words dealt since the pool last reset; exposed for tests.
  int get usedCount => _usedWords.length;

  /// A fresh run forgets what was dealt. Tile ids keep climbing, as on the
  /// web, so a tile from the last run can never alias one from this run.
  void reset() => _usedWords.clear();

  WordHunterDeal deal(int solved) {
    final level = wordHunterLevel(solved);
    final range = wordHunterLengthRange(level);
    bool inRange(WordHunterEntry entry) {
      final length = entry.word.runes.length;
      return length >= range.min && length <= range.max;
    }

    var pool = [
      for (final entry in wordHunterWords)
        if (inRange(entry) && !_usedWords.contains(entry.word)) entry,
    ];
    if (pool.isEmpty) {
      _usedWords.clear();
      pool = [
        for (final entry in wordHunterWords)
          if (inRange(entry)) entry
      ];
    }
    final entry = pool[_random.nextInt(pool.length)];
    _usedWords.add(entry.word);

    _tileSeq += 1;
    final base = _tileSeq * 100;
    final letters = [
      for (final rune in entry.word.runes) String.fromCharCode(rune)
    ];
    final tiles = _shuffled([
      for (var i = 0; i < letters.length; i++)
        WordHunterTile(id: base + i, letter: letters[i]),
    ]);
    // A shuffle that hands back the solved word is not a puzzle. The web
    // compares tile identity; comparing the letters is stricter and also
    // covers a repeated letter landing in its twin's place.
    if (tiles.length > 1 &&
        tiles.map((tile) => tile.letter).join() == entry.word) {
      for (var i = 1; i < tiles.length; i++) {
        if (tiles[i].letter != tiles[0].letter) {
          final first = tiles[0];
          tiles[0] = tiles[i];
          tiles[i] = first;
          break;
        }
      }
    }
    return WordHunterDeal(
      entry: entry,
      tiles: tiles,
      seconds: wordHunterSeconds(level),
    );
  }

  /// Shuffles only the loose tiles; placed tiles keep their places in the
  /// row, exactly as the web's shuffle leaves the slots' tiles put.
  List<WordHunterTile> shuffleLoose(
    List<WordHunterTile> tiles,
    Set<int> placedIds,
  ) {
    final loose = _shuffled([
      for (final tile in tiles)
        if (!placedIds.contains(tile.id)) tile,
    ]);
    if (loose.length > 1) {
      final before = [
        for (final tile in tiles)
          if (!placedIds.contains(tile.id)) tile.id
      ];
      final after = [for (final tile in loose) tile.id];
      var same = true;
      for (var i = 0; i < before.length; i++) {
        if (before[i] != after[i]) same = false;
      }
      if (same) {
        final first = loose[0];
        loose[0] = loose[1];
        loose[1] = first;
      }
    }
    var cursor = 0;
    return [
      for (final tile in tiles)
        placedIds.contains(tile.id) ? tile : loose[cursor++],
    ];
  }

  List<T> _shuffled<T>(List<T> items) {
    final copy = [...items];
    for (var i = copy.length - 1; i > 0; i--) {
      final j = _random.nextInt(i + 1);
      final held = copy[i];
      copy[i] = copy[j];
      copy[j] = held;
    }
    return copy;
  }
}

/// One run's numbers: score, solved, streak, hearts, and the settle-once
/// guard that keeps a finished run from paying twice.
class WordHunterRun {
  int score = 0;
  int solved = 0;
  int streak = 0;
  int hearts = wordHunterMaxHearts;
  bool _settled = false;

  int get level => wordHunterLevel(solved);
  int get multiplier => wordHunterMultiplier(streak);
  int get stars => wordHunterStars(solved);
  bool get isOver => hearts <= 0;

  /// A caught word: pays by [wordHunterGain] at the streak as it stood,
  /// then the streak climbs. Returns the gain for the +N chip.
  int solve({required int wordLength, required double timeLeft}) {
    final gain = wordHunterGain(
      wordLength: wordLength,
      timeLeft: timeLeft,
      streak: streak,
    );
    score += gain;
    solved += 1;
    streak += 1;
    return gain;
  }

  /// The hint's price, floored at zero: a hint at an empty score is free
  /// rather than a debt.
  void deductHint() => score = math.max(0, score - wordHunterHintCost);

  /// A wrong word or an empty bar: one heart and the streak resets.
  /// Returns true when that was the last heart and the run is over.
  bool loseHeart() {
    hearts -= 1;
    streak = 0;
    return isOver;
  }

  /// True exactly once per run, for the payout. A new run is a new
  /// [WordHunterRun], so playing again always settles again.
  bool trySettle() {
    if (_settled) return false;
    _settled = true;
    return true;
  }
}
