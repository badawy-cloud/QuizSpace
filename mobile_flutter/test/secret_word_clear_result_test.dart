// The unified clear payout, read off the wire: one call carries the
// ladder and the coins, XP and stars it paid, so the screen never asks
// for a separate claim or star award for كلمة السر.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';

void main() {
  test('a paid clear carries progress and the whole payout', () {
    final result = SecretWordClearResult.fromPayload({
      'clear': {
        'ok': true,
        'stage': 1,
        'already_cleared': false,
        'duplicate': false,
        'coins_awarded': 100,
        'xp_awarded': 160,
        'stars_awarded': 3,
        'total_stars': 9,
        'progress': {
          'cleared': [
            {'stage': 1, 'stars': 3, 'cleared_at': '2026-12-31T00:00:00Z'},
          ],
          'highest_cleared': 1,
          'next_stage': 2,
          'stages_since_ad': 1,
          'total_stars': 9,
        },
      },
      'progress': {
        'cleared': [
          {'stage': 1, 'stars': 3},
        ],
        'total_stars': 9,
      },
    });

    expect(result.ok, isTrue);
    expect(result.coinsAwarded, 100);
    expect(result.xpAwarded, 160);
    expect(result.starsAwarded, 3);
    expect(result.totalStars, 9);
    expect(result.progress?.highestCleared, 1);
    expect(result.progress?.nextStage, 2);
  });

  test('a retry reads the original amounts back as duplicate', () {
    final result = SecretWordClearResult.fromPayload({
      'clear': {
        'ok': true,
        'already_cleared': true,
        'duplicate': true,
        'coins_awarded': 100,
        'xp_awarded': 160,
        'stars_awarded': 3,
        'total_stars': 9,
        'progress': {'cleared': [], 'total_stars': 9},
      },
    });

    expect(result.duplicate, isTrue);
    expect(result.coinsAwarded, 100);
    expect(result.starsAwarded, 3);
  });

  test('a fresh replay of a cleared stage pays nothing', () {
    final result = SecretWordClearResult.fromPayload({
      'clear': {
        'ok': true,
        'already_cleared': true,
        'duplicate': false,
        'coins_awarded': 0,
        'xp_awarded': 0,
        'stars_awarded': 0,
        'total_stars': 9,
        'progress': {'cleared': [], 'total_stars': 9},
      },
    });

    expect(result.alreadyCleared, isTrue);
    expect(result.coinsAwarded, 0);
    expect(result.starsAwarded, 0);
    expect(result.totalStars, 9);
  });
}
