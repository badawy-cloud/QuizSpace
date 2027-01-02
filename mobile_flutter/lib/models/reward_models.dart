// The star bank's numbers, mirroring src/lib/secretWordStars.ts on the web: one
// star is worth twenty coins, and the store trades whole stars.

/// String-number-safe parsers: PostgREST/edge payloads sometimes carry
/// numbers as strings ("120", "60.50"); a bare `as num?` cast throws on
/// those and takes the whole shelf/balance read down with it.
int _intValue(dynamic value) => value is num
    ? value.toInt()
    : double.tryParse('${value ?? ''}'.trim())?.toInt() ?? 0;

int? _intOrNull(dynamic value) => value == null
    ? null
    : value is num
        ? value.toInt()
        : double.tryParse('$value'.trim())?.toInt();

double _doubleValue(dynamic value) => value is num
    ? value.toDouble()
    : double.tryParse('${value ?? ''}'.trim()) ?? 0;

String _textValue(dynamic value) =>
    value is String ? value : (value?.toString() ?? '');

String? _textOrNull(dynamic value) {
  final text = _textValue(value).trim();
  return text.isEmpty ? null : text;
}

/// Coins one star buys.
const int starCoinRate = 20;

/// Coins a star balance is worth.
int starsToCoins(int stars) => (stars < 0 ? 0 : stars) * starCoinRate;

/// The amounts the shelf offers, exactly like the web's StarsShelf: one star,
/// five stars, and the whole balance, without duplicates and never more than
/// the player holds.
List<int> starExchangeOptions(int totalStars) {
  final whole = totalStars < 0 ? 0 : totalStars;
  if (whole < 1) return const [];
  final options = <int>{1, 5, whole}.where((value) => value > 0 && value <= whole).toList()..sort();
  return options;
}

class RewardBalance {
  const RewardBalance({required this.stars, required this.coins, this.points});

  final int stars;
  final int coins;

  /// Reward points, when the server sends them. The balance read today
  /// (`mobile_reward_balance`) returns stars and coins only, so this stays
  /// null — unknown, never a guessed zero — until a purchase answer or a
  /// richer balance payload names the real number.
  final int? points;

  factory RewardBalance.fromMap(Map<String, dynamic> map) => RewardBalance(
        stars: _intValue(map['stars']),
        coins: _intValue(map['coins']),
        points: _intOrNull(map['points']) ?? _intOrNull(map['total_points']),
      );

  RewardBalance copyWith({int? stars, int? coins, int? points}) => RewardBalance(
        stars: stars ?? this.stars,
        coins: coins ?? this.coins,
        points: points ?? this.points,
      );
}

class StarExchangeResult {
  const StarExchangeResult({required this.coinsAwarded, required this.totalCoins, required this.starsLeft});

  final int coinsAwarded;
  final int totalCoins;
  final int starsLeft;

  factory StarExchangeResult.fromMap(Map<String, dynamic> map) => StarExchangeResult(
        coinsAwarded: _intValue(map['coins_awarded']),
        totalCoins: _intValue(map['total_coins']),
        starsLeft: _intValue(map['stars_left']),
      );
}

/// What the daily mystery box paid. [claimed] false means the day was already
/// taken; the server never pays twice for one UTC day.
class DailyGiftResult {
  const DailyGiftResult({
    required this.claimed,
    required this.dayNumber,
    required this.streak,
    required this.points,
    required this.coins,
    this.claimDate,
  });

  final bool claimed;
  final int dayNumber;
  final int streak;
  final int points;
  final int coins;
  final String? claimDate;

  factory DailyGiftResult.fromMap(Map<String, dynamic> map) => DailyGiftResult(
        claimed: map['claimed'] == true,
        dayNumber: _intValue(map['day_number']),
        streak: _intValue(map['streak']),
        points: _intValue(map['points']),
        coins: _intValue(map['coins']),
        claimDate: _textOrNull(map['claim_date']),
      );
}

/// What the daily wheel paid. [alreadyClaimed] means the day's spin is spent;
/// the prize numbers are the server's, never the app's.
class LuckyWheelResult {
  const LuckyWheelResult({
    required this.claimed,
    required this.alreadyClaimed,
    required this.segmentIndex,
    required this.prizeLabel,
    required this.coinsAwarded,
    required this.pointsAwarded,
    required this.starsAwarded,
    this.claimDate,
  });

  final bool claimed;
  final bool alreadyClaimed;
  final int segmentIndex;
  final String? prizeLabel;
  final int coinsAwarded;
  final int pointsAwarded;
  final int starsAwarded;
  final String? claimDate;

  factory LuckyWheelResult.fromMap(Map<String, dynamic> map) => LuckyWheelResult(
        claimed: map['claimed'] == true,
        alreadyClaimed: map['already_claimed'] == true,
        segmentIndex: _intValue(map['segment_index']),
        prizeLabel: _textOrNull(map['prize_label']),
        coinsAwarded: _intValue(map['coins_awarded']),
        pointsAwarded: _intValue(map['points_awarded']),
        starsAwarded: _intValue(map['stars_awarded']),
        claimDate: _textOrNull(map['claim_date']),
      );
}


/// Today's allowance for one arcade game, as the database counts it.
///
/// Level games (secret word, word hunter, memory, missing letters, sequence)
/// play and pay all day with no daily cap: the server says so with
/// [unlimited] true, [canPlay] always true, and -1 in [maxDailyPlays] and
/// [remainingPlays] — an explicit "no limit" sentinel, never a count of
/// attempts left to show the player. [playsToday] carries the real count.
/// Only the one-shot spin wheel still counts down from a cap. Responses from
/// before the unlimited rule (a plain cap, no flag) still parse as capped.
class MiniGameAllowance {
  const MiniGameAllowance({
    required this.remainingPlays,
    required this.maxDailyPlays,
    required this.canPlay,
    this.unlimited = false,
    this.playsToday = 0,
  });

  final int remainingPlays;
  final int maxDailyPlays;
  final bool canPlay;
  final bool unlimited;
  final int playsToday;

  /// False only for [empty]: the server has not said anything about this game
  /// yet, so no allowance line may be shown for it.
  bool get isKnown => unlimited || maxDailyPlays > 0;

  factory MiniGameAllowance.fromMap(Map<String, dynamic> map) {
    final remaining = _intValue(map['remainingPlays']);
    final max = _intValue(map['maxDailyPlays']);
    // The flag is the contract; the -1/-1 sentinel alone also means unlimited,
    // so a response that lost the flag still cannot read as a spent cap.
    final unlimited = map['unlimited'] == true || (max < 0 && remaining < 0);
    final playsToday = _intOrNull(map['playsToday']) ??
        (unlimited ? 0 : (max - remaining).clamp(0, 1 << 30));
    return MiniGameAllowance(
      remainingPlays: remaining,
      maxDailyPlays: max,
      canPlay: unlimited || map['canPlay'] == true,
      unlimited: unlimited,
      playsToday: playsToday < 0 ? 0 : playsToday,
    );
  }

  static const empty = MiniGameAllowance(remainingPlays: 0, maxDailyPlays: 0, canPlay: false);
}

/// Where the player left off in one game, as the server reads it back from the
/// star ledger: the highest level cleared, the stars those levels paid, and
/// the whole star bank. The same rows the web plays into.
class GameProgress {
  const GameProgress({
    this.game = '',
    required this.clearedLevels,
    required this.stars,
    required this.totalStars,
  });

  final String game;
  final int clearedLevels;
  final int stars;
  final int totalStars;

  factory GameProgress.fromMap(Map<String, dynamic> map) => GameProgress(
        game: _textValue(map['game']),
        clearedLevels: _intValue(map['cleared_levels'] ?? map['clearedLevels']),
        stars: _intValue(map['stars']),
        totalStars: _intValue(map['total_stars'] ?? map['totalStars']),
      );
}

/// What the database did with a finished run: what it paid and what the balance
/// is now. Nothing here is computed by the app.
class MiniGamePlay {
  const MiniGamePlay({
    required this.ok,
    required this.reason,
    required this.coinsAwarded,
    required this.xpAwarded,
    required this.coins,
    required this.xp,
    required this.allowance,
  });

  final bool ok;
  final String? reason;
  final int coinsAwarded;
  final int xpAwarded;
  final int coins;
  final int xp;
  final MiniGameAllowance? allowance;

  factory MiniGamePlay.fromMap(Map<String, dynamic> map) {
    final allowance = map['allowance'];
    return MiniGamePlay(
      ok: map['ok'] == true,
      reason: _textOrNull(map['reason']),
      coinsAwarded: _intValue(map['coins_awarded']),
      xpAwarded: _intValue(map['xp_awarded']),
      coins: _intValue(map['coins']),
      xp: _intValue(map['xp']),
      allowance: allowance is Map ? MiniGameAllowance.fromMap(Map<String, dynamic>.from(allowance)) : null,
    );
  }

  /// One short Arabic line for a run the database did not pay, or null when it did.
  String? get refusalNote {
    switch (reason) {
      case 'daily_limit':
        // Level games are unlimited by ruling: never attempts copy.
        return 'المكافأة ماتسجلتش المرة دي، بس اللعب مفتوح على طول وتقدر تحاول تاني.';
      case 'no_session':
        return 'المكافأة محتاجة جولة تبدأ والنت شغال عشان السيرفر يسجل بدايتها. العب تاني والنت موجود وهتتحسب.';
      case 'already_claimed_ever':
        return 'دي اتعملت خلاص، مرة واحدة بس لكل حساب.';
      case 'unknown_game':
        // The database has not learned this game yet (migration not applied).
        // Same wording as the web; the run and its stars are already saved.
        return 'مكافأة العملات لسه بتتجهز على السيرفر، ونتيجتك ونجومك محفوظين.';
      case 'unavailable':
        return 'تعذّر تسجيل الجولة الآن، ولم يُضف شيء لحسابك.';
      case 'queued_offline':
        return 'نتيجتك محفوظة على الجهاز، وهتتزامن وتتحسب مكافأتها أول ما الإنترنت يرجع.';
      default:
        return null;
    }
  }
}

/// One row of the store's shelf, as the site publishes it.
///
/// The prices are the site's: an item is bought with coins, with points, or not
/// at all inside the app, because the third price is Egyptian pounds and that
/// one needs a transfer and a review on the site.
class StoreItem {
  const StoreItem({
    required this.id,
    required this.type,
    required this.name,
    required this.nameAr,
    required this.description,
    required this.descriptionAr,
    required this.pricePoints,
    required this.priceCoins,
    required this.priceEgp,
    required this.minPlan,
    required this.featured,
    required this.imageUrl,
    required this.owned,
  });

  final String id;

  /// frame, points_bundle or cosmetic, as the site stores it.
  final String type;
  final String name;
  final String nameAr;
  final String description;
  final String descriptionAr;
  final int pricePoints;
  final int priceCoins;
  final double priceEgp;
  final String minPlan;
  final bool featured;
  final String? imageUrl;
  final bool owned;

  bool get pricedInCoins => priceCoins > 0;
  bool get pricedInPoints => priceCoins <= 0 && pricePoints > 0;
  bool get pricedInCash => priceCoins <= 0 && pricePoints <= 0 && priceEgp > 0;
  bool get free => priceCoins <= 0 && pricePoints <= 0 && priceEgp <= 0;

  factory StoreItem.fromMap(Map<String, dynamic> map) => StoreItem(
        id: _textValue(map['id']),
        type: _textValue(map['item_type']).trim(),
        name: _textValue(map['name']),
        nameAr: _textValue(map['name_ar'] ?? map['name']),
        description: _textValue(map['description']),
        descriptionAr: _textValue(map['description_ar'] ?? map['description']),
        pricePoints: _intValue(map['price_points']),
        priceCoins: _intValue(map['price_coins']),
        priceEgp: _doubleValue(map['price_egp']),
        minPlan: _textValue(map['min_plan']).trim().isEmpty
            ? 'free'
            : _textValue(map['min_plan']).trim(),
        featured: map['is_featured'] == true,
        imageUrl: _textOrNull(map['image_url']),
        owned: map['owned'] == true,
      );
}

/// What the server said about a purchase, and what the member holds after it.
class StorePurchase {
  const StorePurchase({
    required this.ok,
    required this.message,
    required this.coins,
    required this.points,
  });

  final bool ok;
  final String message;
  final int? coins;
  final int? points;

  factory StorePurchase.fromMap(Map<String, dynamic> map) => StorePurchase(
        ok: map['success'] == true || map['ok'] == true,
        message: _textValue(map['message']),
        coins: _intOrNull(map['coins']) ?? _intOrNull(map['total_coins']),
        points: _intOrNull(map['points']) ?? _intOrNull(map['total_points']),
      );
}
