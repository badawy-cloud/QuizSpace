// The one level ladder, shared with the web roadmap
// (`src/lib/levelingSystem.ts`): fixed XP thresholds for levels 1–100,
// level 100 at exactly 1,000,000 XP. The app used to run a flat 500-XP
// step, so the same account named a different level here than on the
// site's roadmap. Profile and achievements both read this table now.

/// XP at which [level] (1–100) starts. Levels outside the range clamp.
///
/// The web recurrence overshoots 1,000,000 XP long before level 100
/// (level 69's raw threshold is already 1,050,650) and only the last
/// threshold is normalised back, so levels 69–99 are never actually
/// stood on: at 1,000,000 XP the level is 100 by fiat. A printed gate
/// for those levels therefore never claims more than the summit costs.
int qsLevelThreshold(int level) {
  final clamped = level.clamp(1, 100);
  final raw = _thresholds[clamped];
  return raw > _thresholds[100] ? _thresholds[100] : raw;
}

/// Where [xp] stands on the ladder.
class QsLevelStanding {
  const QsLevelStanding({
    required this.level,
    required this.intoLevel,
    required this.levelSpan,
    required this.remaining,
  });

  /// Current level, 1–100.
  final int level;

  /// XP earned inside the current level.
  final int intoLevel;

  /// XP the current level spans (to the next threshold). At level 100
  /// this is the last effective span and [remaining] is 0. Always
  /// positive, so progress division can never go negative or blow up.
  final int levelSpan;

  /// XP still needed for the next level; 0 at level 100.
  final int remaining;

  bool get isMax => level >= 100;

  /// The level [remaining] actually buys. Because the raw thresholds
  /// overshoot the 1,000,000-XP summit from level 69 on, the last
  /// reachable rung below the top is 68 and its next level is 100,
  /// not 69.
  int get nextLevel {
    if (isMax) return 100;
    final rawNext = _thresholds[level + 1];
    return rawNext > _thresholds[100] ? 100 : level + 1;
  }

  /// Progress through the current level, 0–1, safe for any standing.
  double get progress {
    if (levelSpan <= 0) return isMax ? 1 : 0;
    return (intoLevel / levelSpan).clamp(0.0, 1.0);
  }
}

/// The standing for [xp] total experience (negative reads as 0).
QsLevelStanding qsLevelStanding(int xp) {
  final total = xp < 0 ? 0 : xp;
  final summit = _thresholds[100];
  // The web's cap check, replicated exactly: its recurrence overshoots
  // 1,000,000 long before level 100 and only the last threshold is
  // normalised back, so at/above 1,000,000 XP the level is 100 by fiat
  // (calculateUserLevel checks the cap before searching).
  if (total >= summit) {
    // The last effective span is summit minus the highest threshold
    // still under it (level 68). Using thresholds[99] here made the
    // span hugely negative, which rendered as a negative progress
    // fraction and a "-2,861,650 / -2,861,650 XP" label at the top.
    final span = summit - _lastThresholdBelowSummit;
    return QsLevelStanding(
      level: 100,
      intoLevel: span,
      levelSpan: span,
      remaining: 0,
    );
  }
  var level = 1;
  while (level < 100 && total >= _thresholds[level + 1]) {
    level++;
  }
  final start = _thresholds[level];
  // The next change of level happens at the raw next threshold or at
  // the summit, whichever comes first: from level 68 the summit is
  // nearer, so "remaining" must count to 1,000,000, not to the raw
  // level-69 threshold the player will never stand on.
  final rawNext = _thresholds[level + 1];
  final next = rawNext > summit ? summit : rawNext;
  return QsLevelStanding(
    level: level,
    intoLevel: total - start,
    levelSpan: next - start,
    remaining: next - total,
  );
}

/// Highest raw threshold still under the summit (level 68's).
final int _lastThresholdBelowSummit = () {
  var best = _thresholds[1];
  for (var level = 2; level < 100; level++) {
    if (_thresholds[level] < _thresholds[100] && _thresholds[level] > best) {
      best = _thresholds[level];
    }
  }
  return best;
}();

/// Built with the web's exact recurrence so both sides agree to the XP:
/// level 2 at 100, then widening steps per band, level 100 normalised
/// to exactly 1,000,000.
final List<int> _thresholds = () {
  final table = List<int>.filled(101, 0);
  table[1] = 0;
  table[2] = 100;
  for (var level = 3; level <= 100; level++) {
    table[level] = table[level - 1] +
        switch (level) {
          <= 10 => level * 50,
          <= 30 => level * 120 + 100,
          <= 60 => level * 350 + 800,
          <= 90 => level * 800 + 3000,
          _ => level * 1600 + 4000,
        };
  }
  table[100] = 1000000;
  return table;
}();
