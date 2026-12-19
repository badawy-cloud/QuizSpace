// Parity Pack 2 models: offers, public profile + follow, rewards depth
// and the daily quiz slot, as the session function returns them.
//
// Every parser is fail-soft in the house style: a missing or mistyped
// field reads as empty/null, never as the word "null" and never as an
// invented zero where the server did not answer. Nullable numbers mean
// "the server did not say" and the screens omit those lines.
import 'profile_models.dart';

int _int(dynamic value) =>
    value is num ? value.round() : int.tryParse('${value ?? ''}') ?? 0;

int? _intOrNull(dynamic value) => value == null
    ? null
    : (value is num ? value.round() : int.tryParse('$value'));

double? _doubleOrNull(dynamic value) => value == null
    ? null
    : (value is num ? value.toDouble() : double.tryParse('$value'));

String _text(dynamic value) => value is String ? value.trim() : '';

String? _textOrNull(dynamic value) {
  final text = _text(value);
  return text.isEmpty ? null : text;
}

List<Map<String, dynamic>> _maps(dynamic value) => value is List
    ? value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false)
    : const [];

/// One published offer. The list read never carries [couponCode]; only
/// the slug detail does, exactly as on the web.
class OfferModel {
  const OfferModel({
    required this.id,
    required this.slug,
    required this.title,
    required this.body,
    this.imageUrl,
    this.size = 'medium',
    this.hasCoupon = false,
    this.discountPercent,
    this.couponCode,
  });

  final String id;
  final String slug;

  /// Arabic first, English fallback — the web's pickOfferText('ar').
  final String title;
  final String body;
  final String? imageUrl;

  /// small | medium | large, as the admin sized it.
  final String size;
  final bool hasCoupon;
  final int? discountPercent;

  /// Only from the slug detail; null in the list by design.
  final String? couponCode;

  factory OfferModel.fromMap(Map<String, dynamic> map) {
    final titleAr = _text(map['title_ar']);
    final bodyAr = _text(map['body_ar']);
    return OfferModel(
      id: _text(map['id']),
      slug: _text(map['slug']),
      title: titleAr.isNotEmpty ? titleAr : _text(map['title_en']),
      body: bodyAr.isNotEmpty ? bodyAr : _text(map['body_en']),
      imageUrl: _textOrNull(map['image_url']),
      size: _text(map['size']).isEmpty ? 'medium' : _text(map['size']),
      hasCoupon:
          map['has_coupon'] == true || _text(map['coupon_code']).isNotEmpty,
      discountPercent: _intOrNull(map['discount_percent']),
      couponCode: _textOrNull(map['coupon_code']),
    );
  }
}

/// Another member's public profile, composed server-side. Counts and
/// stats are nullable: a hidden social section or a failed read omits
/// the number instead of printing a guessed zero.
class PublicProfile {
  const PublicProfile({
    required this.uid,
    required this.name,
    this.photoUrl = '',
    this.bio = '',
    this.location = '',
    this.customId = '',
    this.coverUrl = '',
    this.activeFrameId = '',
    this.badgeTier,
    this.badgeSymbol,
    this.isPremium = false,
    this.planName,
    this.xp = 0,
    this.createdAt,
    this.isSelf = false,
    this.isFollowing = false,
    this.socialVisible = true,
    this.followersCount,
    this.followingCount,
    this.quizzesCount,
    this.completionsCount,
    this.accuracy,
    this.points,
    this.coins,
    this.level,
    this.dailyStreak,
    this.vipTier,
    this.badges = const [],
    this.recentQuizzes = const [],
  });

  final String uid;
  final String name;
  final String photoUrl;
  final String bio;

  /// Display location only — the server strips the `||` markers the web
  /// encodes visibility in, so this is a place or empty.
  final String location;
  final String customId;
  final String coverUrl;
  final String activeFrameId;
  final String? badgeTier;
  final String? badgeSymbol;
  final bool isPremium;
  final String? planName;
  final int xp;
  final DateTime? createdAt;
  final bool isSelf;
  final bool isFollowing;

  /// False when the member hid their social stats (and this is not them):
  /// counts are null and the lists refuse.
  final bool socialVisible;
  final int? followersCount;
  final int? followingCount;
  final int? quizzesCount;
  final int? completionsCount;
  final int? accuracy;
  final int? points;
  final int? coins;
  final int? level;
  final int? dailyStreak;
  final String? vipTier;
  final List<RewardBadgeModel> badges;
  final List<QuizModel> recentQuizzes;

  PublicProfile copyWith({bool? isFollowing, int? followersCount}) =>
      PublicProfile(
        uid: uid,
        name: name,
        photoUrl: photoUrl,
        bio: bio,
        location: location,
        customId: customId,
        coverUrl: coverUrl,
        activeFrameId: activeFrameId,
        badgeTier: badgeTier,
        badgeSymbol: badgeSymbol,
        isPremium: isPremium,
        planName: planName,
        xp: xp,
        createdAt: createdAt,
        isSelf: isSelf,
        isFollowing: isFollowing ?? this.isFollowing,
        socialVisible: socialVisible,
        followersCount: followersCount ?? this.followersCount,
        followingCount: followingCount,
        quizzesCount: quizzesCount,
        completionsCount: completionsCount,
        accuracy: accuracy,
        points: points,
        coins: coins,
        level: level,
        dailyStreak: dailyStreak,
        vipTier: vipTier,
        badges: badges,
        recentQuizzes: recentQuizzes,
      );

  factory PublicProfile.fromPayload(Map<String, dynamic> payload) {
    final profile = payload['profile'] is Map
        ? Map<String, dynamic>.from(payload['profile'] as Map)
        : const <String, dynamic>{};
    final stats = payload['stats'] is Map
        ? Map<String, dynamic>.from(payload['stats'] as Map)
        : const <String, dynamic>{};
    return PublicProfile(
      uid: _text(profile['uid']),
      name: _text(profile['name']),
      photoUrl: _text(profile['photo_url']),
      bio: _text(profile['bio']),
      location: _text(profile['location']),
      customId: _text(profile['custom_id']),
      coverUrl: _text(profile['cover_url']),
      activeFrameId: _text(profile['active_frame_id']),
      badgeTier: _textOrNull(profile['badge_tier']),
      badgeSymbol: _textOrNull(profile['badge_symbol']),
      isPremium: profile['is_premium'] == true,
      planName: _textOrNull(profile['plan_name']),
      xp: _int(profile['xp']),
      createdAt: DateTime.tryParse(_text(profile['created_at'])),
      isSelf: payload['is_self'] == true,
      isFollowing: payload['is_following'] == true,
      socialVisible: payload['social_visible'] != false,
      followersCount: _intOrNull(payload['followers_count']),
      followingCount: _intOrNull(payload['following_count']),
      quizzesCount: _intOrNull(stats['quizzes']),
      completionsCount: _intOrNull(stats['completions']),
      accuracy: _intOrNull(stats['accuracy']),
      points: _intOrNull(stats['points']),
      coins: _intOrNull(stats['coins']),
      level: _intOrNull(stats['level']),
      dailyStreak: _intOrNull(stats['daily_streak']),
      vipTier: _textOrNull(stats['vip_tier']),
      badges: _maps(payload['badges'])
          .map(RewardBadgeModel.fromMap)
          .where((badge) => badge.id.isNotEmpty)
          .toList(growable: false),
      recentQuizzes: _maps(payload['recent_quizzes'])
          .map(QuizModel.fromMap)
          .where((quiz) => quiz.id.isNotEmpty)
          .toList(growable: false),
    );
  }
}

/// One row of a followers/following list.
class FollowUser {
  const FollowUser({
    required this.uid,
    required this.name,
    this.photoUrl = '',
    this.customId = '',
    this.activeFrameId = '',
    this.isSelf = false,
    this.isFollowing = false,
  });

  final String uid;
  final String name;
  final String photoUrl;
  final String customId;
  final String activeFrameId;
  final bool isSelf;

  /// Whether the signed-in member follows this person.
  final bool isFollowing;

  factory FollowUser.fromMap(Map<String, dynamic> map) => FollowUser(
        uid: _text(map['uid']),
        name: _text(map['name']),
        photoUrl: _text(map['photo_url']),
        customId: _text(map['custom_id']),
        activeFrameId: _text(map['active_frame_id']),
        isSelf: map['is_self'] == true,
        isFollowing: map['is_following'] == true,
      );
}

/// A reward badge from the catalogue; [earnedAt] set when the member
/// holds it.
class RewardBadgeModel {
  const RewardBadgeModel({
    required this.id,
    required this.name,
    this.description = '',
    this.icon = '',
    this.earnedAt,
  });

  final String id;
  final String name;
  final String description;
  final String icon;
  final DateTime? earnedAt;

  bool get earned => earnedAt != null;

  factory RewardBadgeModel.fromMap(Map<String, dynamic> map) {
    final nameAr = _text(map['name_ar']);
    final descriptionAr = _text(map['description_ar']);
    return RewardBadgeModel(
      id: _text(map['id']),
      name: nameAr.isNotEmpty ? nameAr : _text(map['name']),
      description:
          descriptionAr.isNotEmpty ? descriptionAr : _text(map['description']),
      icon: _text(map['icon']),
      earnedAt: DateTime.tryParse(_text(map['earned_at'])),
    );
  }
}

/// One points-ledger row: what moved, why, and when.
class RewardLedgerEntry {
  const RewardLedgerEntry({
    required this.id,
    required this.points,
    required this.coins,
    required this.eventType,
    this.createdAt,
  });

  final String id;
  final int points;
  final int coins;
  final String eventType;
  final DateTime? createdAt;

  /// The event in words a member reads; unknown types stay generic
  /// rather than leaking a raw key.
  String get label => switch (eventType) {
        'daily_gift' => 'صندوق اليوم',
        'daily_challenge' => 'تحدي يومي',
        'weekly_task' => 'مهمة أسبوعية',
        'quiz_completion' => 'إكمال اختبار',
        'daily_quiz' => 'التحدي اليومي',
        'lucky_wheel' => 'عجلة الحظ',
        'mini_game' || 'game_play' => 'لعبة في الأركيد',
        'game_stars' || 'secret_word_stars' => 'نجوم لعبة',
        'star_exchange' => 'تحويل نجوم',
        'store_purchase' || 'purchase' => 'شراء من المتجر',
        'daily_reward_box' => 'صندوق المكافأة اليومي',
        _ => 'حركة نقاط',
      };

  factory RewardLedgerEntry.fromMap(Map<String, dynamic> map) =>
      RewardLedgerEntry(
        id: _text(map['id']),
        points: _int(map['points']),
        coins: _int(map['coins']),
        eventType: _text(map['event_type']),
        createdAt: DateTime.tryParse(_text(map['created_at'])),
      );
}

class RewardLedgerPage {
  const RewardLedgerPage({required this.entries, required this.hasMore});

  final List<RewardLedgerEntry> entries;
  final bool hasMore;

  factory RewardLedgerPage.fromPayload(Map<String, dynamic> payload) =>
      RewardLedgerPage(
        entries: _maps(payload['entries'])
            .map(RewardLedgerEntry.fromMap)
            .toList(growable: false),
        hasMore: payload['has_more'] == true,
      );
}

/// One of today's challenges, with the server's own progress count.
class DailyChallenge {
  const DailyChallenge({
    required this.id,
    required this.name,
    this.description = '',
    this.eventType = '',
    this.target = 1,
    this.progress = 0,
    this.pointsReward = 0,
    this.coinsReward = 0,
    this.claimed = false,
  });

  final String id;
  final String name;
  final String description;
  final String eventType;
  final int target;
  final int progress;
  final int pointsReward;
  final int coinsReward;
  final bool claimed;

  bool get complete => progress >= target;
  bool get claimable => complete && !claimed;

  DailyChallenge copyWith({bool? claimed}) => DailyChallenge(
        id: id,
        name: name,
        description: description,
        eventType: eventType,
        target: target,
        progress: progress,
        pointsReward: pointsReward,
        coinsReward: coinsReward,
        claimed: claimed ?? this.claimed,
      );

  factory DailyChallenge.fromMap(Map<String, dynamic> map) {
    final nameAr = _text(map['name_ar']);
    final descriptionAr = _text(map['description_ar']);
    final target = _int(map['target']);
    return DailyChallenge(
      id: _text(map['id']),
      name: nameAr.isNotEmpty ? nameAr : _text(map['name']),
      description:
          descriptionAr.isNotEmpty ? descriptionAr : _text(map['description']),
      eventType: _text(map['event_type']),
      target: target < 1 ? 1 : target,
      progress: _int(map['progress']),
      pointsReward: _int(map['points_reward']),
      coinsReward: _int(map['coins_reward']),
      claimed: map['claimed'] == true,
    );
  }
}

/// One weekly task with its progress for the current UTC week.
class WeeklyTask {
  const WeeklyTask({
    required this.id,
    required this.name,
    this.description = '',
    this.target = 1,
    this.progress = 0,
    this.pointsReward = 0,
    this.coinsReward = 0,
    this.completedAt,
    this.claimedAt,
  });

  final String id;
  final String name;
  final String description;
  final int target;
  final int progress;
  final int pointsReward;
  final int coinsReward;
  final DateTime? completedAt;
  final DateTime? claimedAt;

  bool get claimed => claimedAt != null;
  bool get complete => progress >= target;
  bool get claimable => complete && !claimed;

  WeeklyTask copyWith({DateTime? claimedAt}) => WeeklyTask(
        id: id,
        name: name,
        description: description,
        target: target,
        progress: progress,
        pointsReward: pointsReward,
        coinsReward: coinsReward,
        completedAt: completedAt,
        claimedAt: claimedAt ?? this.claimedAt,
      );

  factory WeeklyTask.fromMap(Map<String, dynamic> map) {
    final nameAr = _text(map['name_ar']);
    final descriptionAr = _text(map['description_ar']);
    final target = _int(map['target']);
    return WeeklyTask(
      id: _text(map['id']),
      name: nameAr.isNotEmpty ? nameAr : _text(map['name']),
      description:
          descriptionAr.isNotEmpty ? descriptionAr : _text(map['description']),
      target: target < 1 ? 1 : target,
      progress: _int(map['progress']),
      pointsReward: _int(map['points_reward']),
      coinsReward: _int(map['coins_reward']),
      completedAt: DateTime.tryParse(_text(map['completed_at'])),
      claimedAt: DateTime.tryParse(_text(map['claimed_at'])),
    );
  }
}

/// What a claim did. [claimed] false carries the database's [reason]
/// (already_claimed / not_complete) — a state, not an error.
class ClaimResult {
  const ClaimResult({
    required this.claimed,
    this.reason,
    this.points = 0,
    this.coins = 0,
    this.totalPoints = 0,
  });

  final bool claimed;
  final String? reason;
  final int points;
  final int coins;
  final int totalPoints;

  factory ClaimResult.fromMap(Map<String, dynamic> map) => ClaimResult(
        claimed: map['claimed'] == true,
        reason: _textOrNull(map['reason']),
        points: _int(map['points']),
        coins: _int(map['coins']),
        totalPoints: _int(map['total_points']),
      );
}

/// One row of the weekly VIP board.
class VipWeeklyEntry {
  const VipWeeklyEntry({
    required this.rank,
    required this.userId,
    required this.name,
    this.photoUrl = '',
    this.vipTier = 'none',
    this.weeklyPoints = 0,
    this.isMe = false,
  });

  final int rank;
  final String userId;
  final String name;
  final String photoUrl;
  final String vipTier;
  final int weeklyPoints;
  final bool isMe;

  factory VipWeeklyEntry.fromMap(Map<String, dynamic> map) => VipWeeklyEntry(
        rank: _int(map['leaderboard_rank']),
        userId: _text(map['user_id']),
        name: _text(map['display_name']),
        photoUrl: _text(map['photo_url']),
        vipTier:
            _text(map['vip_tier']).isEmpty ? 'none' : _text(map['vip_tier']),
        weeklyPoints: _int(map['weekly_points']),
        isMe: map['is_me'] == true,
      );
}

/// The rewards summary: balances, level/VIP rails, badges, recent ledger
/// and today's challenges in one read.
class RewardsSummary {
  const RewardsSummary({
    this.points = 0,
    this.coins = 0,
    this.level = 1,
    this.dailyStreak = 0,
    this.vipTier = 'none',
    this.currentLevelName,
    this.nextLevelName,
    this.nextLevelMinPoints,
    this.currentVipName,
    this.nextVipName,
    this.nextVipMinPoints,
    this.badges = const [],
    this.recentEntries = const [],
    this.dailyChallenges = const [],
    this.giftClaimed = false,
    this.giftDayNumber,
  });

  final int points;
  final int coins;
  final int level;
  final int dailyStreak;
  final String vipTier;
  final String? currentLevelName;
  final String? nextLevelName;
  final int? nextLevelMinPoints;
  final String? currentVipName;
  final String? nextVipName;
  final int? nextVipMinPoints;
  final List<RewardBadgeModel> badges;
  final List<RewardLedgerEntry> recentEntries;
  final List<DailyChallenge> dailyChallenges;
  final bool giftClaimed;
  final int? giftDayNumber;

  static String? _nameOf(dynamic value) {
    if (value is! Map) return null;
    final map = Map<String, dynamic>.from(value);
    final nameAr = _text(map['name_ar']);
    return nameAr.isNotEmpty ? nameAr : _textOrNull(map['name']);
  }

  static int? _minPointsOf(dynamic value) {
    if (value is! Map) return null;
    return _intOrNull(Map<String, dynamic>.from(value)['min_points']);
  }

  factory RewardsSummary.fromPayload(Map<String, dynamic> payload) {
    final summary = payload['summary'] is Map
        ? Map<String, dynamic>.from(payload['summary'] as Map)
        : payload;
    final gift = summary['daily_gift'] is Map
        ? Map<String, dynamic>.from(summary['daily_gift'] as Map)
        : const <String, dynamic>{};
    return RewardsSummary(
      points: _int(summary['points']),
      coins: _int(summary['coins']),
      level: _int(summary['level']) < 1 ? 1 : _int(summary['level']),
      dailyStreak: _int(summary['daily_streak']),
      vipTier: _text(summary['vip_tier']).isEmpty
          ? 'none'
          : _text(summary['vip_tier']),
      currentLevelName: _nameOf(summary['current_level']),
      nextLevelName: _nameOf(summary['next_level']),
      nextLevelMinPoints: _minPointsOf(summary['next_level']),
      currentVipName: _nameOf(summary['current_vip']),
      nextVipName: _nameOf(summary['next_vip']),
      nextVipMinPoints: _minPointsOf(summary['next_vip']),
      badges: _maps(summary['badges'])
          .map(RewardBadgeModel.fromMap)
          .where((badge) => badge.id.isNotEmpty)
          .toList(growable: false),
      recentEntries: _maps(summary['recent_entries'])
          .map(RewardLedgerEntry.fromMap)
          .toList(growable: false),
      dailyChallenges: _maps(summary['daily_challenges'])
          .map(DailyChallenge.fromMap)
          .where((challenge) => challenge.id.isNotEmpty)
          .toList(growable: false),
      giftClaimed: gift['claimed'] == true,
      giftDayNumber: _intOrNull(gift['day_number']),
    );
  }
}

/// The daily reward box: status, the prize it paid, and when it reopens
/// (Cairo midnight, decided in the database).
class DailyBoxStatus {
  const DailyBoxStatus({
    this.claimedToday = false,
    this.streak = 0,
    this.planId,
    this.nextAvailableAt,
    this.prizeRarity,
    this.prizePoints,
    this.prizeCoins,
  });

  final bool claimedToday;
  final int streak;
  final String? planId;
  final DateTime? nextAvailableAt;
  final String? prizeRarity;
  final int? prizePoints;
  final int? prizeCoins;

  factory DailyBoxStatus.fromMap(Map<String, dynamic> map) {
    final prize = map['prize'] is Map
        ? Map<String, dynamic>.from(map['prize'] as Map)
        : const <String, dynamic>{};
    return DailyBoxStatus(
      claimedToday: map['claimed_today'] == true,
      streak: _int(map['streak']),
      planId: _textOrNull(map['plan_id']),
      nextAvailableAt: DateTime.tryParse(_text(map['next_available_at'])),
      prizeRarity: _textOrNull(prize['rarity']),
      prizePoints: _intOrNull(prize['points']),
      prizeCoins: _intOrNull(prize['coins']),
    );
  }
}

/// What opening the box paid. [claimed] false means today is spent.
class DailyBoxClaim {
  const DailyBoxClaim({
    required this.claimed,
    this.streak = 0,
    this.dayNumber,
    this.rarity,
    this.prizeLabel,
    this.prizePoints = 0,
    this.prizeCoins = 0,
    this.nextAvailableAt,
  });

  final bool claimed;
  final int streak;
  final int? dayNumber;
  final String? rarity;
  final String? prizeLabel;
  final int prizePoints;
  final int prizeCoins;
  final DateTime? nextAvailableAt;

  factory DailyBoxClaim.fromMap(Map<String, dynamic> map) {
    final prize = map['prize'] is Map
        ? Map<String, dynamic>.from(map['prize'] as Map)
        : const <String, dynamic>{};
    return DailyBoxClaim(
      claimed: map['claimed'] == true,
      streak: _int(map['streak']),
      dayNumber: _intOrNull(map['day_number']),
      rarity: _textOrNull(map['rarity']) ?? _textOrNull(prize['rarity']),
      prizeLabel:
          _textOrNull(prize['label']) ?? _textOrNull(prize['item_name']),
      prizePoints: _int(prize['points']),
      prizeCoins: _int(prize['coins']),
      nextAvailableAt: DateTime.tryParse(_text(map['next_available_at'])),
    );
  }
}

/// The box odds exactly as the database computes them from the draw
/// weights — the app never types a percentage of its own.
class DailyBoxOdds {
  const DailyBoxOdds({this.rarities = const [], this.prizes = const []});

  final List<({String rarity, double percent})> rarities;
  final List<({String id, String rarity, String type, double percent})> prizes;

  factory DailyBoxOdds.fromMap(Map<String, dynamic> map) => DailyBoxOdds(
        rarities: _maps(map['rarities'])
            .map((row) => (
                  rarity: _text(row['rarity']),
                  percent: _doubleOrNull(row['percent']) ?? 0,
                ))
            .where((row) => row.rarity.isNotEmpty)
            .toList(growable: false),
        prizes: _maps(map['prizes'])
            .map((row) => (
                  id: _text(row['id']),
                  rarity: _text(row['rarity']),
                  type: _text(row['type']),
                  percent: _doubleOrNull(row['percent']) ?? 0,
                ))
            .where((row) => row.id.isNotEmpty)
            .toList(growable: false),
      );
}

/// Arabic name for a box rarity, as the web prints it.
/// A box prize in words: the database id (`coins_50`, `membership_7d`)
/// is a key, not something a member should read raw.
String dailyBoxPrizeLabel(String id, String type) {
  final amount = int.tryParse(id.split('_').last);
  return switch (type) {
    'membership' => amount == null ? 'عضوية مجانية' : 'عضوية $amount أيام',
    'coins' => amount == null ? 'عملات' : '$amount عملة',
    'points' => amount == null ? 'نقاط' : '$amount نقطة',
    _ => 'جائزة صندوق',
  };
}

String dailyBoxRarityLabel(String? rarity) => switch (rarity) {
      'diamond' => 'ماسي',
      'gold' => 'ذهبي',
      'ordinary' => 'عادي',
      _ => 'صندوق اليوم',
    };

/// The member's daily-quiz slot. [empty] is a first-visit state (no slot
/// row yet), not a failure: the refresh claim creates it.
class DailyQuizSlot {
  const DailyQuizSlot({
    this.quizId,
    this.title,
    this.description,
    this.questionsCount = 0,
    this.refreshing = false,
    this.refreshIntervalSeconds = 86400,
    this.secondsUntilRefresh = 0,
    this.nextAvailableAt,
    this.answered = false,
    this.tier = 'free',
    this.empty = false,
  });

  final String? quizId;
  final String? title;
  final String? description;
  final int questionsCount;
  final bool refreshing;
  final int refreshIntervalSeconds;
  final int secondsUntilRefresh;
  final DateTime? nextAvailableAt;
  final bool answered;

  /// free | gold | diamond, derived server-side from membership.
  final String tier;
  final bool empty;

  bool get hasQuiz => quizId != null && quizId!.isNotEmpty && !answered;
  bool get coolingDown => answered && secondsUntilRefresh > 0;

  String get tierLabel => switch (tier) {
        'diamond' => 'الماسية',
        'gold' => 'الذهبية',
        _ => 'المجانية',
      };

  factory DailyQuizSlot.fromPayload(Map<String, dynamic> payload) {
    final slot = payload['slot'] is Map
        ? Map<String, dynamic>.from(payload['slot'] as Map)
        : null;
    final quiz = slot?['quiz'] is Map
        ? Map<String, dynamic>.from(slot!['quiz'] as Map)
        : null;
    final questions = quiz?['questions'];
    return DailyQuizSlot(
      quizId: _textOrNull(slot?['quiz_id']) ?? _textOrNull(quiz?['id']),
      title: _textOrNull(quiz?['title']),
      description: _textOrNull(quiz?['description']),
      questionsCount: questions is List ? questions.length : 0,
      refreshing: slot?['refreshing'] == true,
      refreshIntervalSeconds: _int(slot?['refresh_interval_seconds']) <= 0
          ? 86400
          : _int(slot?['refresh_interval_seconds']),
      secondsUntilRefresh: _int(slot?['seconds_until_refresh']),
      nextAvailableAt: DateTime.tryParse(_text(slot?['next_available_at'])),
      answered: slot?['answered'] == true,
      tier: _text(payload['tier']).isEmpty ? 'free' : _text(payload['tier']),
      empty: payload['empty'] == true || slot == null,
    );
  }
}
