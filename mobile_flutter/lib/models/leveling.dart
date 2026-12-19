// The one level ladder, shared with the web roadmap
// (`src/lib/levelingSystem.ts`): fixed XP thresholds for levels 1–100,
// level 100 at exactly 1,000,000 XP. The app used to run a flat 500-XP
// step, so the same account named a different level here than on the
// site's roadmap. Profile and achievements both read this table now.

/// XP at which [level] (1–100) starts. Levels outside the range clamp.
int qsLevelThreshold(int level) {
  final clamped = level.clamp(1, 100);
  return _thresholds[clamped];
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
  /// this is the last span and [remaining] is 0.
  final int levelSpan;

  /// XP still needed for the next level; 0 at level 100.
  final int remaining;

  bool get isMax => level >= 100;
}

/// The standing for [xp] total experience (negative reads as 0).
QsLevelStanding qsLevelStanding(int xp) {
  final total = xp < 0 ? 0 : xp;
  // The web's cap check, replicated exactly: its recurrence overshoots
  // 1,000,000 long before level 100 and only the last threshold is
  // normalised back, so at/above 1,000,000 XP the level is 100 by fiat
  // (calculateUserLevel checks the cap before searching).
  if (total >= _thresholds[100]) {
    final span = _thresholds[100] - _thresholds[99];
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
  final next = level < 100 ? _thresholds[level + 1] : start;
  final span = level < 100 ? next - start : _thresholds[100] - _thresholds[99];
  return QsLevelStanding(
    level: level,
    intoLevel: total - start,
    levelSpan: span,
    remaining: level < 100 ? next - total : 0,
  );
}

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
