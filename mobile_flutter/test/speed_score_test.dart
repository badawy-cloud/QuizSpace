import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/speed_score.dart';

void main() {
  test('tiers follow the web bands', () {
    expect(speedTierFor(0, 120), SpeedTier.fast);
    expect(speedTierFor(60, 120), SpeedTier.fast);
    expect(speedTierFor(61, 120), SpeedTier.middle);
    expect(speedTierFor(96, 120), SpeedTier.middle);
    expect(speedTierFor(97, 120), SpeedTier.slow);
    expect(speedTierFor(120, 120), SpeedTier.timeout);
    expect(speedTierFor(10, 0), SpeedTier.slow);
  });

  test('a hint costs one star and a timeout pays none', () {
    expect(speedStars(SpeedTier.fast), 3);
    expect(speedStars(SpeedTier.fast, hintsUsed: 1), 2);
    expect(speedStars(SpeedTier.middle), 2);
    expect(speedStars(SpeedTier.slow, hintsUsed: 3), 1);
    expect(speedStars(SpeedTier.timeout), 0);
    expect(speedStars(SpeedTier.timeout, hintsUsed: 1), 0);
  });

  test('the score is multiplied by the band', () {
    expect(speedScore(100, SpeedTier.fast), 150);
    expect(speedScore(100, SpeedTier.middle), 120);
    expect(speedScore(100, SpeedTier.slow), 100);
    expect(speedScore(100, SpeedTier.timeout), 0);
    expect(speedSummary(SpeedTier.timeout), 'الوقت خلص: من غير نقاط');
    expect(speedSummary(SpeedTier.fast), 'سريع ×1.5');
  });
}
