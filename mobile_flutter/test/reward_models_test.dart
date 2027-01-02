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

  group('string-number-safe parsing', () {
    test('numbers carried as strings parse everywhere', () {
      final balance = RewardBalance.fromMap(const {
        'stars': '12',
        'coins': '340',
        'total_points': '1500',
      });
      expect(balance.stars, 12);
      expect(balance.coins, 340);
      expect(balance.points, 1500);

      final exchange = StarExchangeResult.fromMap(const {
        'coins_awarded': '20',
        'total_coins': '360',
        'stars_left': '11',
      });
      expect(exchange.coinsAwarded, 20);
      expect(exchange.totalCoins, 360);
      expect(exchange.starsLeft, 11);

      final gift = DailyGiftResult.fromMap(const {
        'claimed': true,
        'day_number': '3',
        'streak': '3',
        'points': '50',
        'coins': '10',
        'claim_date': '2027-01-02',
      });
      expect(gift.dayNumber, 3);
      expect(gift.points, 50);

      final wheel = LuckyWheelResult.fromMap(const {
        'claimed': true,
        'segment_index': '4',
        'prize_label': 'عملات',
        'coins_awarded': '25',
        'points_awarded': '0',
        'stars_awarded': '1',
      });
      expect(wheel.segmentIndex, 4);
      expect(wheel.coinsAwarded, 25);
      expect(wheel.starsAwarded, 1);

      final allowance = MiniGameAllowance.fromMap(const {
        'unlimited': true,
        'maxDailyPlays': '-1',
        'remainingPlays': '-1',
        'playsToday': '7',
      });
      expect(allowance.unlimited, isTrue);
      expect(allowance.playsToday, 7);

      final progress = GameProgress.fromMap(const {
        'game': 'word_hunter',
        'cleared_levels': '9',
        'stars': '20',
        'total_stars': '44',
      });
      expect(progress.clearedLevels, 9);
      expect(progress.totalStars, 44);

      final play = MiniGamePlay.fromMap(const {
        'ok': true,
        'coins_awarded': '90',
        'xp_awarded': '144',
        'coins': '500',
        'xp': '900',
      });
      expect(play.coinsAwarded, 90);
      expect(play.xp, 900);

      final item = StoreItem.fromMap(const {
        'id': 'bundle_500',
        'item_type': 'points_bundle',
        'name': 'Bundle',
        'name_ar': 'باقة',
        'price_points': '0',
        'price_coins': '0',
        'price_egp': '60.50',
        'min_plan': ' gold ',
        'image_url': '  ',
      });
      expect(item.priceEgp, 60.5);
      expect(item.minPlan, 'gold');
      expect(item.imageUrl, isNull);
      expect(item.pricedInCash, isTrue);

      final purchase = StorePurchase.fromMap(const {
        'success': true,
        'message': 'ok',
        'total_coins': '780',
        'total_points': '2000',
      });
      expect(purchase.coins, 780);
      expect(purchase.points, 2000);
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
      expect(refused('daily_limit').refusalNote, contains('اللعب مفتوح على طول'));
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
