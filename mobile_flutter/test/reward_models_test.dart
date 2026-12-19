import 'package:flutter_test/flutter_test.dart';

import 'package:quizspace_mobile/models/reward_models.dart';

void main() {
  group('GameProgress.fromMap', () {
    test('parses the mobile_my_game_progress contract', () {
      final progress = GameProgress.fromMap(const {
        'game': 'missing_letters',
        'cleared_levels': 7,
        'stars': 18,
        'total_stars': 42,
      });

      expect(progress.game, 'missing_letters');
      expect(progress.clearedLevels, 7);
      expect(progress.stars, 18);
      expect(progress.totalStars, 42);
    });

    test('a player who cleared nothing reads as zeros, not invented numbers', () {
      final progress = GameProgress.fromMap(const {
        'game': 'sequence_challenge',
        'cleared_levels': 0,
        'stars': 0,
        'total_stars': 0,
      });

      expect(progress.clearedLevels, 0);
      expect(progress.stars, 0);
      expect(progress.totalStars, 0);
    });

    test('missing fields default to zero', () {
      final progress = GameProgress.fromMap(const {});

      expect(progress.game, isEmpty);
      expect(progress.clearedLevels, 0);
      expect(progress.stars, 0);
      expect(progress.totalStars, 0);
    });
  });

  group('MiniGameAllowance.fromMap', () {
    test('parses an unlimited level game and always allows play', () {
      final allowance = MiniGameAllowance.fromMap(const {
        'unlimited': true,
        'maxDailyPlays': -1,
        'remainingPlays': -1,
        'playsToday': 12,
        'canPlay': true,
      });

      expect(allowance.unlimited, isTrue);
      expect(allowance.canPlay, isTrue);
      expect(allowance.isKnown, isTrue);
      expect(allowance.playsToday, 12);
    });

    test('the -1 sentinel alone means unlimited even without the flag', () {
      final allowance = MiniGameAllowance.fromMap(const {
        'maxDailyPlays': -1,
        'remainingPlays': -1,
        'playsToday': 4,
      });

      expect(allowance.unlimited, isTrue);
      expect(allowance.canPlay, isTrue);
      expect(allowance.playsToday, 4);
    });

    test('parses the capped spin wheel as capped', () {
      final allowance = MiniGameAllowance.fromMap(const {
        'unlimited': false,
        'maxDailyPlays': 1,
        'remainingPlays': 0,
        'playsToday': 1,
        'canPlay': false,
      });

      expect(allowance.unlimited, isFalse);
      expect(allowance.canPlay, isFalse);
      expect(allowance.isKnown, isTrue);
      expect(allowance.playsToday, 1);
    });

    test('legacy capped responses without the new fields still parse', () {
      final allowance = MiniGameAllowance.fromMap(const {
        'maxDailyPlays': 3,
        'remainingPlays': 1,
        'canPlay': true,
      });

      expect(allowance.unlimited, isFalse);
      expect(allowance.canPlay, isTrue);
      expect(allowance.playsToday, 2);
    });

    test('empty means the server has not spoken for this game yet', () {
      expect(MiniGameAllowance.empty.isKnown, isFalse);
      expect(MiniGameAllowance.empty.unlimited, isFalse);
      expect(MiniGameAllowance.empty.canPlay, isFalse);
    });
  });

  group('MiniGamePlay.refusalNote', () {
    MiniGamePlay refused(String reason) => MiniGamePlay(
          ok: false,
          reason: reason,
          coinsAwarded: 0,
          xpAwarded: 0,
          coins: 0,
          xp: 0,
          allowance: null,
        );

    test('unknown_game uses the web wording for a reward still being set up', () {
      expect(
        refused('unknown_game').refusalNote,
        'مكافأة العملات لسه بتتجهز على السيرفر، ونتيجتك ونجومك محفوظين.',
      );
    });

    test('daily_limit keeps its wording for the one-shot games', () {
      expect(refused('daily_limit').refusalNote, 'خلصت محاولات النهارده من اللعبة دي.');
    });

    test('a paid play parsed from the server carries its unlimited allowance', () {
      final play = MiniGamePlay.fromMap(const {
        'ok': true,
        'reason': null,
        'coins_awarded': 90,
        'xp_awarded': 144,
        'coins': 500,
        'xp': 900,
        'allowance': {
          'unlimited': true,
          'maxDailyPlays': -1,
          'remainingPlays': -1,
          'playsToday': 5,
          'canPlay': true,
        },
      });

      expect(play.ok, isTrue);
      expect(play.refusalNote, isNull);
      expect(play.allowance?.unlimited, isTrue);
      expect(play.allowance?.playsToday, 5);
    });
  });
}
