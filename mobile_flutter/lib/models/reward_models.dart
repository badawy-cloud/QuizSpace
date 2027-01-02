// The star bank's numbers, mirroring src/lib/secretWordStars.ts on the web: one
// star is worth twenty coins, and the store trades whole stars.

/// String-number-safe parsers: PostgREST/edge payloads sometimes carry
/// numbers as strings ("120", "60.50"); a bare `as num?` cast throws on
/// those and takes the whole shelf/balance read down with it.
/// Finite double or null: NaN/Infinity (numeric or the strings "NaN" /
/// "Infinity" / "1e400") must never reach toInt()/floor(), which throw
/// on them and would take the whole balance/shelf read down.
/// Arabic-Indic (٠-٩) and Eastern Arabic (۰-۹) digits, the Arabic
/// decimal separator (٫) and thousands separators (٬, commas, spaces)
/// all read as the number they plainly are: a balance the server
/// formatted for an Arabic reader must not parse as zero.
String _normalizeNumerals(String text) {
  final buffer = StringBuffer();
  for (final rune in text.trim().runes) {
    if (rune >= 0x0660 && rune <= 0x0669) {
      buffer.writeCharCode(0x30 + rune - 0x0660);
    } else if (rune >= 0x06F0 && rune <= 0x06F9) {
      buffer.writeCharCode(0x30 + rune - 0x06F0);
    } else if (rune == 0x066B) {
      buffer.write('.');
    } else if (rune == 0x066C || rune == 0x2C || rune == 0x5F) {
      // Thousands separator: grouping only, never a decimal point.
      continue;
    } else if (rune == 0x20 || rune == 0xA0) {
      continue;
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

double? _finiteDouble(dynamic value) {
  final parsed = value is num
      ? value.toDouble()
      : value is String
          ? double.tryParse(_normalizeNumerals(value))
          : null;
  return (parsed == null || !parsed.isFinite) ? null : parsed;
}

int _intValue(dynamic value) => _finiteDouble(value)?.toInt() ?? 0;

int? _intOrNull(dynamic value) =>
    value == null ? null : _finiteDouble(value)?.toInt();

/// Balances, awards and prices are never negative: a malformed row
/// reading -50 coins or a -20-coin price must not render as a real
/// balance or a free item. (The allowance -1 sentinel is parsed raw.)
int _nonNegative(dynamic value) {
  final parsed = _intValue(value);
  return parsed < 0 ? 0 : parsed;
}

/// First usable alias wins: a present-but-blank, unparseable or
/// negative first key must not mask a real number under the second
/// key (a `points: -5` beside `total_points: 300` is a malformed
/// first read, not a zero balance). Only when every alias is absent
/// or unusable does the value stay unknown (null) — unless an alias
/// was present and merely negative, which reads as a clamped zero
/// rather than unknown.
int? _firstNonNegativeOrNull(List<dynamic> values) {
  var sawNegative = false;
  for (final value in values) {
    final parsed = _intOrNull(value);
    if (parsed == null) continue;
    if (parsed >= 0) return parsed;
    sawNegative = true;
  }
  return sawNegative ? 0 : null;
}

/// Same first-usable rule for counts that default to zero.
int _firstNonNegative(List<dynamic> values) =>
    _firstNonNegativeOrNull(values) ?? 0;

/// Prices round UP to whole coins/points: truncating 99.9 to 99 quotes
/// less than the server will deduct. A missing price is zero (that
/// currency simply does not price the item), but a present price that
/// is blank, unparseable, non-finite or negative is UNKNOWN, carried
/// as -1: reading it as zero would quote a priced item as free.
int _priceValue(dynamic value) {
  if (value == null) return 0;
  final parsed = _finiteDouble(value);
  if (parsed == null || parsed < 0) return -1;
  return parsed.ceil();
}

/// Pounds price, same contract: missing is 0, present-but-malformed
/// is NaN (unknown), which [StoreItem.free] already refuses to call
/// free. Converting NaN/negative to 0 here used to defeat that guard.
double _priceEgpValue(dynamic value) {
  if (value == null) return 0;
  final parsed = _finiteDouble(value);
  if (parsed == null || parsed < 0) return double.nan;
  return parsed;
}

/// Booleans the edge payload sometimes stringifies ("true") or sends
/// as 1: an owned frame reading un-owned invites a second purchase.
bool _boolValue(dynamic value) =>
    value == true ||
    value == 1 ||
    (value is String &&
        const {'true', '1'}.contains(value.trim().toLowerCase()));

String _textValue(dynamic value) =>
    value is String ? value : (value?.toString() ?? '');

String? _textOrNull(dynamic value) {
  final text = _textValue(value).trim();
  return text.isEmpty ? null : text;
}

/// Coins one star buys.
const int starCoinRate = 20;

/// Coins a star balance is worth.
int starsToCoins(int stars) {
  if (stars < 0) return 0;
  // Clamp before multiplying so a huge malformed balance cannot wrap
  // int64 into a negative coin figure.
  final capped =
      stars > (1 << 62) ~/ starCoinRate ? (1 << 62) ~/ starCoinRate : stars;
  return capped * starCoinRate;
}

/// The amounts the shelf offers, exactly like the web's StarsShelf: one star,
/// five stars, and the whole balance, without duplicates and never more than
/// the player holds.
List<int> starExchangeOptions(int totalStars) {
  final whole = totalStars < 0 ? 0 : totalStars;
  if (whole < 1) return const [];
  final options = <int>{1, 5, whole}
      .where((value) => value > 0 && value <= whole)
      .toList()
    ..sort();
  // Unmodifiable: a caller sorting/filtering its copy in place must
  // not be able to rewrite the options another widget is showing.
  return List<int>.unmodifiable(options);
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
        stars: _nonNegative(map['stars']),
        coins: _nonNegative(map['coins']),
        points: _firstNonNegativeOrNull([map['points'], map['total_points']]),
      );

  RewardBalance copyWith({int? stars, int? coins, int? points}) =>
      RewardBalance(
        // A locally-applied delta must never render a negative
        // balance; stars themselves stay uncapped, only floored at 0.
        stars: (stars ?? this.stars) < 0 ? 0 : (stars ?? this.stars),
        coins: (coins ?? this.coins) < 0 ? 0 : (coins ?? this.coins),
        points: points == null ? this.points : (points < 0 ? 0 : points),
      );
}

class StarExchangeResult {
  const StarExchangeResult(
      {required this.coinsAwarded,
      required this.totalCoins,
      required this.starsLeft});

  final int coinsAwarded;
  final int totalCoins;
  final int starsLeft;

  factory StarExchangeResult.fromMap(Map<String, dynamic> map) =>
      StarExchangeResult(
        coinsAwarded: _nonNegative(map['coins_awarded']),
        totalCoins: _nonNegative(map['total_coins']),
        starsLeft: _nonNegative(map['stars_left']),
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
        claimed: _boolValue(map['claimed']),
        dayNumber: _nonNegative(map['day_number']),
        streak: _nonNegative(map['streak']),
        points: _nonNegative(map['points']),
        coins: _nonNegative(map['coins']),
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

  factory LuckyWheelResult.fromMap(Map<String, dynamic> map) =>
      LuckyWheelResult(
        claimed: _boolValue(map['claimed']),
        alreadyClaimed: _boolValue(map['already_claimed']),
        // Raw, with -1 for missing/unparseable: clamping a negative
        // or absent index to 0 would land the wheel on slice 0 and
        // celebrate a prize the server never named. The wheel screen
        // already treats an out-of-range index as "amounts only".
        segmentIndex: _intOrNull(map['segment_index']) ?? -1,
        prizeLabel: _textOrNull(map['prize_label']),
        coinsAwarded: _nonNegative(map['coins_awarded']),
        pointsAwarded: _nonNegative(map['points_awarded']),
        starsAwarded: _nonNegative(map['stars_awarded']),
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
    var remaining = _intOrNull(map['remainingPlays']) ??
        _intOrNull(map['remaining_plays']) ??
        0;
    var max = _intOrNull(map['maxDailyPlays']) ??
        _intOrNull(map['max_daily_plays']) ??
        0;
    // The flag is the contract; the -1/-1 sentinel alone also means unlimited,
    // so a response that lost the flag still cannot read as a spent cap.
    final unlimited =
        _boolValue(map['unlimited']) || (max < 0 && remaining < 0);
    if (unlimited) {
      // Normalise to the sentinel: an unlimited game that also
      // carried a stale capped count must not render "0 left".
      remaining = -1;
      max = -1;
    }
    final playsToday =
        _firstNonNegativeOrNull([map['playsToday'], map['plays_today']]) ??
            (unlimited ? 0 : (max - remaining).clamp(0, 1 << 30));
    return MiniGameAllowance(
      remainingPlays: remaining,
      maxDailyPlays: max,
      canPlay: unlimited ||
          _boolValue(map['canPlay']) ||
          _boolValue(map['can_play']),
      unlimited: unlimited,
      playsToday: playsToday,
    );
  }

  static const empty =
      MiniGameAllowance(remainingPlays: 0, maxDailyPlays: 0, canPlay: false);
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
        game: _textValue(map['game']).trim(),
        clearedLevels:
            _firstNonNegative([map['cleared_levels'], map['clearedLevels']]),
        stars: _nonNegative(map['stars']),
        totalStars: _firstNonNegative([map['total_stars'], map['totalStars']]),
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
      ok: _boolValue(map['ok']),
      reason: _textOrNull(map['reason'])?.toLowerCase(),
      coinsAwarded: _nonNegative(map['coins_awarded']),
      xpAwarded: _nonNegative(map['xp_awarded']),
      coins: _nonNegative(map['coins']),
      xp: _nonNegative(map['xp']),
      allowance: allowance is Map
          ? MiniGameAllowance.fromMap(Map<String, dynamic>.from(allowance))
          : null,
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
  bool get pricedInPoints => priceCoins == 0 && pricePoints > 0;
  bool get pricedInCash =>
      priceCoins == 0 && pricePoints == 0 && priceEgp.isFinite && priceEgp > 0;
  // An unknown price (negative sentinel / NaN pounds) is never free:
  // free requires an explicit zero in every currency.
  bool get free => priceCoins == 0 && pricePoints == 0 && priceEgp == 0;

  factory StoreItem.fromMap(Map<String, dynamic> map) {
    // First non-blank alias wins, and ids/types/plans are trimmed
    // (and lower-cased where the catalogue compares them exactly):
    // a padded id buys nothing, and a blank Arabic name must not
    // mask the real name beside it.
    String firstText(List<dynamic> values) {
      for (final value in values) {
        final text = _textValue(value).trim();
        if (text.isNotEmpty) return text;
      }
      return '';
    }

    final minPlan = firstText([map['min_plan']]).toLowerCase();
    var pricePoints = _priceValue(map['price_points']);
    var priceCoins = _priceValue(map['price_coins']);
    var priceEgp = _priceEgpValue(map['price_egp']);
    // An unknown price only needs its sentinel when nothing else
    // prices the item (that is when it could read as free). Beside a
    // real positive price, a malformed secondary price is simply not
    // an offer in that currency.
    if (priceCoins > 0 || pricePoints > 0 || priceEgp > 0) {
      if (priceCoins < 0) priceCoins = 0;
      if (pricePoints < 0) pricePoints = 0;
      if (!priceEgp.isFinite) priceEgp = 0;
    }
    return StoreItem(
      id: _textValue(map['id']).trim(),
      type: firstText([map['item_type'], map['type']]).toLowerCase(),
      name: firstText([map['name']]),
      nameAr: firstText([map['name_ar'], map['name']]),
      description: firstText([map['description']]),
      descriptionAr: firstText([map['description_ar'], map['description']]),
      pricePoints: pricePoints,
      priceCoins: priceCoins,
      priceEgp: priceEgp,
      minPlan: minPlan.isEmpty ? 'free' : minPlan,
      featured: _boolValue(map['is_featured']),
      imageUrl: _textOrNull(map['image_url']),
      owned: _boolValue(map['owned']),
    );
  }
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
        ok: _boolValue(map['success']) || _boolValue(map['ok']),
        message: _textValue(map['message']).trim(),
        coins: _firstNonNegativeOrNull([map['coins'], map['total_coins']]),
        points: _firstNonNegativeOrNull([map['points'], map['total_points']]),
      );
}
