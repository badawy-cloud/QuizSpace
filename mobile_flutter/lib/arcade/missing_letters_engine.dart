// «الكلمة الناقصة» rules, pure: the letter bank, checking, scoring, stars.
//
// Nothing here touches Flutter or the repository, so the arithmetic the
// payout depends on can be pinned by unit tests alone. The screen owns the
// phases and the timers; this file owns what a word is worth.
//
// Distractors are deterministic — the same level and word always deal the
// same bank — drawn first from the confusable sets (letters a reader mixes
// up: ب/ت/ث/ن/ي, ج/ح/خ, …) and then from frequent letters. Levels 21-25
// draw from the confusable sets only, which is their whole difficulty.
// A candidate is skipped when it already appears in the word or when
// substituting it into a blank would spell another authored word, so the
// bank can never offer a second correct completion.

import 'dart:math' as math;

import 'missing_letters_levels.dart';

/// The game id every server call claims against.
const String missingLettersGameId = 'missing_letters';

/// Wrong confirms allowed per word before it is revealed for zero points.
const int missingLettersMaxMistakesPerWord = 3;

/// Points a hint costs, mirroring word hunter's hint.
const int missingLettersHintPenalty = 30;

/// SharedPreferences key caching the highest cleared level on this device,
/// so unlocks survive offline; the server progress read wins when it
/// answers with more.
const String missingLettersClearedCacheKey = 'qs_missing_letters_cleared';

/// Letters readers confuse with each other, by shape family.
const List<String> missingLettersConfusableSets = [
  'بتثني',
  'جحخ',
  'دذ',
  'رز',
  'سش',
  'صض',
  'طظ',
  'عغ',
  'فق',
  'ةه',
  'اأإآ',
  'ىي',
];

/// Frequent letters, used to top the bank up outside the confusable band.
const String _frequencyLetters = 'المنهويتربسعفحقكدجشطزخضغظذث';

/// The letters confusable with [letter], or empty when it has no family.
List<String> missingLettersConfusables(String letter) {
  for (final set in missingLettersConfusableSets) {
    if (set.contains(letter)) {
      return [
        for (final rune in set.runes)
          if (String.fromCharCode(rune) != letter) String.fromCharCode(rune),
      ];
    }
  }
  return const [];
}

/// The level with [number] (1-based), clamped into the ladder.
MissingLettersLevel missingLettersLevel(int number) =>
    missingLettersLevels[number.clamp(1, missingLettersLevels.length) - 1];

/// The highest level open to a player who has cleared [clearedLevels]:
/// the next one, capped at the last level so a finished ladder stays open
/// for replay. Play and rewards are unlimited; this only gates which
/// levels are unlocked, never how often they may be played.
int missingLettersUnlockedLevel(int clearedLevels) =>
    (clearedLevels + 1).clamp(1, missingLettersLevels.length);

/// The distractors for one word, in deterministic candidate order:
/// confusables of each answer round-robin, then frequent letters (levels
/// 21-25 stop at the confusables). Candidates already in the word, already
/// chosen, or spelling another authored word when substituted into a blank
/// are skipped.
List<String> missingLettersDistractors(
  MissingLettersLevel level,
  MissingLettersWord word,
) {
  final needed = level.bankSize - word.missing.length;
  final answers = word.answers;
  final families = [
    for (final answer in answers) missingLettersConfusables(answer)
  ];
  final candidates = <String>[];
  var depth = 0;
  while (families.any((family) => depth < family.length)) {
    for (final family in families) {
      if (depth < family.length) candidates.add(family[depth]);
    }
    depth++;
  }
  final confusableOnly = level.number >= 21 && level.number <= 25;
  if (!confusableOnly) {
    candidates.addAll([
      for (final rune in _frequencyLetters.runes) String.fromCharCode(rune),
    ]);
  }
  final runes = word.word.runes.toList();
  final chosen = <String>[];
  for (final candidate in candidates) {
    if (chosen.length >= needed) break;
    if (word.word.contains(candidate) || chosen.contains(candidate)) continue;
    var spellsAnotherWord = false;
    for (final index in word.missing) {
      final substituted = [
        for (var i = 0; i < runes.length; i++)
          i == index ? candidate : String.fromCharCode(runes[i]),
      ].join();
      if (missingLettersBank.contains(substituted)) {
        spellsAnotherWord = true;
        break;
      }
    }
    if (!spellsAnotherWord) chosen.add(candidate);
  }
  return chosen;
}

/// The dealt letter bank for one word: the answers plus the distractors,
/// shuffled deterministically from the level and word position so captures
/// and tests see the same deal a player would. [seed] overrides the shuffle
/// seed only; the letters themselves never change.
List<String> missingLettersBankFor(
  MissingLettersLevel level,
  int wordIndex, {
  int? seed,
}) {
  final word = level.words[wordIndex];
  final tiles = [...word.answers, ...missingLettersDistractors(level, word)];
  tiles.shuffle(math.Random(seed ?? level.number * 100 + wordIndex));
  return tiles;
}

/// Whether [filled] — one entry per blank, in blank order — completes
/// [word]. An empty slot never checks correct.
bool missingLettersCheck(MissingLettersWord word, List<String?> filled) {
  if (filled.length != word.missing.length) return false;
  final answers = word.answers;
  for (var i = 0; i < answers.length; i++) {
    if (filled[i] != answers[i]) return false;
  }
  return true;
}

/// Points for one solved word: `40 + 10 × length`, plus 20 for a first-try
/// solve, minus the hint penalty per hint spent on the word, floored at
/// zero. A revealed word (three mistakes) is worth nothing, however it
/// was reached.
int missingLettersWordScore({
  required int wordLength,
  required bool firstTry,
  required bool hintUsed,
  int hintCount = 0,
  bool revealed = false,
}) {
  if (revealed) return 0;
  final hints = hintCount > 0 ? hintCount : (hintUsed ? 1 : 0);
  final score = 40 +
      10 * wordLength +
      (firstTry ? 20 : 0) -
      hints * missingLettersHintPenalty;
  return math.max(0, score);
}

/// Stars for a completed level: a clean run earns three, up to two
/// mistakes plus hints earns two, anything more still earns one — finishing
/// always pays. A timeout never reaches this; it earns nothing.
int missingLettersStars({required int mistakes, required int hints}) {
  final penalties = mistakes + hints;
  if (penalties == 0) return 3;
  if (penalties <= 2) return 2;
  return 1;
}
