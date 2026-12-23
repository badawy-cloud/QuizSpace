// The arcade's shared rules: which games are capped and which are not, the
// memory game's pairs, ladder and deck, and the score arithmetic the web
// and the database agree on.
//
// Play policy (owner's ruling, 2026-12-13): level games — كلمة السر، صياد
// الكلمات، الذاكرة الفضائية and the newer ladder games — are unlimited.
// Play and rewards stay open all the time; there is no daily attempt count,
// no exhausted-attempts lockout and no allowance gate in front of them.
// Only the one-shot stations (عجلة الحظ، صندوق الغموض) pay once a day, and
// the server owns that count.
import 'package:flutter/material.dart';

/// Daily paid-play limits per game id, mirroring the server's table.
///
/// A negative limit is the unlimited sentinel (the same -1 the allowance
/// payload uses): level games are absent from the daily-cap world, so a
/// reader must treat a negative value as "no cap, show no count", never as
/// a number of attempts left. Only `spin_wheel` still counts down.
const Map<String, int> arcadeDailyLimits = {
  'secret_word': -1,
  'cosmic_match': -1,
  'spin_wheel': 1,
};

/// Stars a cleared memory level is worth, flat at every level so the first
/// level pays exactly what the single board used to pay. The database
/// clamps to three a level and nine a day per game, so this is a ceiling.
const int arcadeStarsPerRound = 3;

class MemoryCard {
  MemoryCard(
      {required this.id,
      required this.pairId,
      required this.label,
      required this.icon});

  final String id;
  final String pairId;
  final String label;
  final IconData icon;

  bool matched = false;
  bool faceUp = false;
}

/// The twelve medallion pairs, in ladder order: a level deals the first
/// [MemoryLevelSpec.pairs] of these, so level one is the web's original six
/// in the same order with the same labels, and higher levels add the rest.
const List<({String pairId, String label, IconData icon})> memoryPairs = [
  (pairId: 'star', label: 'نجم التميز', icon: Icons.star_rounded),
  (pairId: 'trophy', label: 'كأس البطولة', icon: Icons.emoji_events_rounded),
  (pairId: 'sparkles', label: 'بريق المعرفة', icon: Icons.auto_awesome_rounded),
  (pairId: 'book', label: 'كتاب الحكمة', icon: Icons.menu_book_rounded),
  (
    pairId: 'crown',
    label: 'تاج الصدارة',
    icon: Icons.workspace_premium_rounded
  ),
  (
    pairId: 'flame',
    label: 'شعلة النشاط',
    icon: Icons.local_fire_department_rounded
  ),
  (
    pairId: 'rocket',
    label: 'صاروخ الاستكشاف',
    icon: Icons.rocket_launch_rounded
  ),
  (pairId: 'planet', label: 'كوكب المعرفة', icon: Icons.public_rounded),
  (pairId: 'moon', label: 'قمر السهر', icon: Icons.nightlight_round),
  (pairId: 'sun', label: 'شمس الصباح', icon: Icons.wb_sunny_rounded),
  (
    pairId: 'satellite',
    label: 'محطة فضائية',
    icon: Icons.satellite_alt_rounded
  ),
  (pairId: 'gem', label: 'جوهرة نادرة', icon: Icons.diamond_rounded),
];

/// One rung of the memory ladder: how many pairs are dealt and how long
/// the clock runs.
class MemoryLevelSpec {
  const MemoryLevelSpec(
      {required this.level, required this.pairs, required this.seconds});

  /// 1-based ladder level; also the level the star award is recorded at.
  final int level;
  final int pairs;
  final int seconds;

  /// Board columns: three while the board is small, four once it grows,
  /// so a card never shrinks under a fingertip at phone width.
  int get columns => pairs <= 6 ? 3 : 4;
}

/// The ten-level ladder. Level one is the board the game always had —
/// six pairs, 45 seconds — and each rung after it trades pairs against
/// time, ending at twelve pairs in 50 seconds.
const List<MemoryLevelSpec> memoryLevels = [
  MemoryLevelSpec(level: 1, pairs: 6, seconds: 45),
  MemoryLevelSpec(level: 2, pairs: 6, seconds: 40),
  MemoryLevelSpec(level: 3, pairs: 8, seconds: 50),
  MemoryLevelSpec(level: 4, pairs: 8, seconds: 45),
  MemoryLevelSpec(level: 5, pairs: 8, seconds: 40),
  MemoryLevelSpec(level: 6, pairs: 10, seconds: 55),
  MemoryLevelSpec(level: 7, pairs: 10, seconds: 50),
  MemoryLevelSpec(level: 8, pairs: 10, seconds: 45),
  MemoryLevelSpec(level: 9, pairs: 12, seconds: 60),
  MemoryLevelSpec(level: 10, pairs: 12, seconds: 50),
];

/// The spec for [level], clamped into the ladder so a stale progress read
/// can never deal a board that does not exist.
MemoryLevelSpec memoryLevelSpec(int level) =>
    memoryLevels[(level - 1).clamp(0, memoryLevels.length - 1)];

/// The highest level open to a player who has cleared [clearedLevels]:
/// the next rung, or the top of the ladder once everything is cleared.
/// Replaying a cleared level is always allowed.
int memoryUnlockedLevel(int clearedLevels) =>
    (clearedLevels + 1).clamp(1, memoryLevels.length);

/// A shuffled deck of [pairCount] pairs — twelve cards from the first six
/// pairs by default, exactly the board the game always dealt. [seed] makes
/// the shuffle repeatable for a capture or a test.
List<MemoryCard> buildMemoryDeck(
    {int? seed, int? randomSeed, int pairCount = 6}) {
  final pairs = memoryPairs.take(pairCount.clamp(1, memoryPairs.length));
  final cards = <MemoryCard>[];
  for (final pair in pairs) {
    cards.add(MemoryCard(
        id: '${pair.pairId}_a',
        pairId: pair.pairId,
        label: pair.label,
        icon: pair.icon));
    cards.add(MemoryCard(
        id: '${pair.pairId}_b',
        pairId: pair.pairId,
        label: pair.label,
        icon: pair.icon));
  }
  final random = _SeededRandom(
      seed ?? randomSeed ?? DateTime.now().millisecondsSinceEpoch);
  for (var i = cards.length - 1; i > 0; i--) {
    final j = random.nextInt(i + 1);
    final tmp = cards[i];
    cards[i] = cards[j];
    cards[j] = tmp;
  }
  return cards;
}

/// What a match is worth, from CosmicMatchGame: 32 times the combo plus six
/// for every second left. The old 100/5 weights put every cleared board over
/// the server's 1600 score cap, so a slow clear paid exactly what a perfect
/// round paid and the score stopped meaning anything.
int matchScore({required int combo, required int secondsLeft}) =>
    32 * (combo < 1 ? 1 : combo) + 6 * (secondsLeft < 0 ? 0 : secondsLeft);

/// Coins a score is worth, from the web's recordGamePlay: a quarter of the
/// score, never under ten.
int coinsForScore(int score) =>
    score <= 0 ? 0 : (score * 0.25).floor().clamp(10, 1 << 30);

class _SeededRandom {
  _SeededRandom(this._state);

  int _state;

  int nextInt(int max) {
    _state = (_state * 1103515245 + 12345) & 0x7FFFFFFF;
    return max <= 0 ? 0 : _state % max;
  }
}
