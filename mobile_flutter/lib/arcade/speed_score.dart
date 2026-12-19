// Speed scoring, the same rule the web plays by: a level runs against a clock,
// and finishing early pays more. Under half the clock is fast, under eight
// tenths is steady, the last stretch pays the base, and a clock that runs out
// pays nothing. A hint costs one star.
enum SpeedTier { fast, middle, slow, timeout }

const Map<SpeedTier, double> speedMultiplier = {
  SpeedTier.fast: 1.5,
  SpeedTier.middle: 1.2,
  SpeedTier.slow: 1,
  SpeedTier.timeout: 0,
};

const Map<SpeedTier, int> speedTierStars = {
  SpeedTier.fast: 3,
  SpeedTier.middle: 2,
  SpeedTier.slow: 1,
  SpeedTier.timeout: 0,
};

SpeedTier speedTierFor(int elapsedSeconds, int limitSeconds) {
  if (limitSeconds <= 0) return SpeedTier.slow;
  if (elapsedSeconds >= limitSeconds) return SpeedTier.timeout;
  final used = (elapsedSeconds < 0 ? 0 : elapsedSeconds) / limitSeconds;
  if (used <= 0.5) return SpeedTier.fast;
  if (used <= 0.8) return SpeedTier.middle;
  return SpeedTier.slow;
}

int speedScore(int basePoints, SpeedTier tier) {
  final scaled = (basePoints * speedMultiplier[tier]!).round();
  return scaled < 0 ? 0 : scaled;
}

/// Stars a cleared level pays: the tier's stars, one less for a hint, and never
/// fewer than one unless the clock ran out.
int speedStars(SpeedTier tier, {int hintsUsed = 0}) {
  final stars = speedTierStars[tier]!;
  if (stars == 0) return 0;
  final reduced = stars - (hintsUsed > 0 ? 1 : 0);
  return reduced < 1 ? 1 : reduced;
}

String speedLabel(SpeedTier tier) {
  switch (tier) {
    case SpeedTier.fast:
      return 'سريع';
    case SpeedTier.middle:
      return 'متوسط';
    case SpeedTier.slow:
      return 'بطيء';
    case SpeedTier.timeout:
      return 'الوقت خلص';
  }
}

/// The line that says what the clock paid for this level.
String speedSummary(SpeedTier tier) {
  if (tier == SpeedTier.timeout) return 'الوقت خلص: من غير نقاط';
  return '${speedLabel(tier)} ×${speedMultiplier[tier]}';
}
