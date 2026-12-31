// Parity Depth-3B models: global search members, the platform gate,
// referral, motivation (streak / brain / happy hour), the season board,
// explore «لك» signals, the avatar/cover preset catalogs and the level
// roadmap. Plain typed data parsed defensively from the Edge payloads —
// a missing field reads as its honest empty, never as an invented value.

int _int(dynamic value) =>
    value is num ? value.round() : int.tryParse('${value ?? ''}') ?? 0;

String _text(dynamic value) => (value ?? '').toString().trim();

/// The site origin preset art and share links live on.
const String qsSiteOrigin = 'https://quiz-space.live';

/// A stored photo/cover value as an absolute URL the phone can fetch.
/// The web stores preset paths site-relative (`/clean-assets-…`); uploads
/// and Google photos already arrive absolute.
String qsAbsoluteAssetUrl(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '';
  if (value.startsWith('http://') || value.startsWith('https://')) {
    return value;
  }
  if (value.startsWith('/')) return '$qsSiteOrigin$value';
  return '$qsSiteOrigin/$value';
}

/// The platform gate bootstrap carries: maintenance (admins bypass, as on
/// the web), registrations, and the account's own suspension/admin flags.
class PlatformGate {
  const PlatformGate({
    this.maintenanceMode = false,
    this.allowRegistrations = true,
    this.isAdmin = false,
    this.isSuspended = false,
  });

  final bool maintenanceMode;
  final bool allowRegistrations;
  final bool isAdmin;
  final bool isSuspended;

  /// Maintenance blocks everyone but an admin — the web shell's rule
  /// (`platformMaintenanceActive && !isAdminUser`).
  bool get maintenanceBlocks => maintenanceMode && !isAdmin;

  /// Suspension blocks everyone but an admin, matching the social writer
  /// gate and the web's sign-in block (an admin account is never locked
  /// out of its own platform by its own flag).
  bool get suspensionBlocks => isSuspended && !isAdmin;

  PlatformGate copyWith({bool? isAdmin, bool? isSuspended}) => PlatformGate(
        maintenanceMode: maintenanceMode,
        allowRegistrations: allowRegistrations,
        isAdmin: isAdmin ?? this.isAdmin,
        isSuspended: isSuspended ?? this.isSuspended,
      );

  factory PlatformGate.fromMap(Map<String, dynamic> map) => PlatformGate(
        maintenanceMode: map['maintenance_mode'] == true,
        allowRegistrations: map['allow_registrations'] != false,
        isAdmin: map['is_admin'] == true,
        isSuspended: map['is_suspended'] == true,
      );
}

/// One member row in the global search sheet.
class MemberSearchHit {
  const MemberSearchHit({
    required this.uid,
    required this.name,
    this.photoUrl = '',
    this.customId = '',
    this.activeFrameId = '',
    this.isPremium = false,
    this.isSelf = false,
  });

  final String uid;
  final String name;
  final String photoUrl;
  final String customId;
  final String activeFrameId;
  final bool isPremium;
  final bool isSelf;

  factory MemberSearchHit.fromMap(Map<String, dynamic> map) => MemberSearchHit(
        uid: _text(map['uid']),
        name: _text(map['name']),
        photoUrl: qsAbsoluteAssetUrl(_text(map['photo_url'])),
        customId: _text(map['custom_id']),
        activeFrameId: _text(map['active_frame_id']),
        isPremium: map['is_premium'] == true,
        isSelf: map['is_self'] == true,
      );
}

/// The @handle check's verdict, with the server's reason.
class HandleCheck {
  const HandleCheck({
    required this.handle,
    required this.available,
    required this.reason,
  });

  final String handle;
  final bool available;

  /// `free`, `taken` or `invalid`.
  final String reason;

  factory HandleCheck.fromMap(Map<String, dynamic> map) => HandleCheck(
        handle: _text(map['handle']),
        available: map['available'] == true,
        reason: _text(map['reason']),
      );
}

/// The handle alphabet the web enforces, mirrored for instant feedback.
/// The server re-checks; this only saves a round trip.
bool qsHandleShapeValid(String raw) {
  final handle = raw.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
  return RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(handle);
}

String qsNormalizeHandle(String raw) =>
    raw.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();

/// Reserved platform words, mirroring the Edge/server list. A handle
/// already on the account is exempt (legacy values in use); only a new
/// or changed handle is judged.
bool qsHandleReserved(String raw) => const {
      'admin', 'administrator', 'support', 'quizspace', 'quiz_space',
      'cosmo', 'system', 'root', 'null', 'undefined', 'profile', 'explore',
      'settings', 'login', 'register', 'official', 'moderator', 'staff',
      'help',
    }.contains(qsNormalizeHandle(raw));

/// Referral state: my code/link, counts, and whether I already attached
/// whoever invited me. Points/cap are the server's stated contract.
class ReferralStatus {
  const ReferralStatus({
    required this.code,
    this.handle = '',
    this.referralsTotal = 0,
    this.referralsThisMonth = 0,
    this.monthlyCap = 5,
    this.pointsEach = 50,
    this.alreadyReferred = false,
    this.referredByName = '',
  });

  final String code;
  final String handle;
  final int referralsTotal;
  final int referralsThisMonth;
  final int monthlyCap;
  final int pointsEach;
  final bool alreadyReferred;
  final String referredByName;

  /// The link a friend opens; the code rides as `?ref=` so the web and
  /// the app's deep-link parser read the same door.
  String get inviteLink =>
      '$qsSiteOrigin/?ref=${Uri.encodeQueryComponent(code)}';

  factory ReferralStatus.fromMap(Map<String, dynamic> map) => ReferralStatus(
        code: _text(map['code']),
        handle: _text(map['handle']),
        referralsTotal: _int(map['referrals_total']),
        referralsThisMonth: _int(map['referrals_this_month']),
        monthlyCap:
            _int(map['monthly_cap']) <= 0 ? 5 : _int(map['monthly_cap']),
        pointsEach:
            _int(map['points_each']) <= 0 ? 50 : _int(map['points_each']),
        alreadyReferred: map['already_referred'] == true,
        referredByName: _text(map['referred_by_name']),
      );
}

class ReferralAttachResult {
  const ReferralAttachResult(
      {required this.points, required this.referrerPoints});

  final int points;
  final int referrerPoints;

  factory ReferralAttachResult.fromMap(Map<String, dynamic> map) =>
      ReferralAttachResult(
        points: _int(map['points']),
        referrerPoints: _int(map['referrer_points']),
      );
}

/// Learning streak status (user_streaks via the wrapper).
class StreakStatus {
  const StreakStatus({
    this.currentStreak = 0,
    this.longestStreak = 0,
    this.protectionDays = 0,
    this.checkedInToday = false,
  });

  final int currentStreak;
  final int longestStreak;
  final int protectionDays;
  final bool checkedInToday;

  factory StreakStatus.fromMap(Map<String, dynamic> map) => StreakStatus(
        currentStreak: _int(map['current_streak']),
        longestStreak: _int(map['longest_streak']),
        protectionDays: _int(map['protection_days']).clamp(0, 2),
        checkedInToday: map['checked_in_today'] == true,
      );
}

class StreakCheckInResult {
  const StreakCheckInResult({
    required this.streak,
    required this.points,
    required this.alreadyCheckedIn,
    this.usedProtection = false,
    this.earnedProtection = false,
  });

  final int streak;
  final int points;
  final bool alreadyCheckedIn;
  final bool usedProtection;
  final bool earnedProtection;

  factory StreakCheckInResult.fromMap(Map<String, dynamic> map) =>
      StreakCheckInResult(
        streak: _int(map['streak']),
        points: _int(map['points']),
        alreadyCheckedIn: map['already_checked_in'] == true,
        usedProtection: map['used_protection'] == true,
        earnedProtection: map['earned_protection'] == true,
      );
}

/// Today's brain challenge: one question, one attempt, 20 points.
class BrainChallenge {
  const BrainChallenge({
    this.question = '',
    this.attempted = false,
    this.attemptsRemaining = 1,
  });

  final String question;
  final bool attempted;
  final int attemptsRemaining;

  factory BrainChallenge.fromMap(Map<String, dynamic> map) => BrainChallenge(
        question: _text(map['question']),
        attempted: map['attempted'] == true,
        attemptsRemaining: _int(map['attempts_remaining']),
      );
}

class BrainSubmitResult {
  const BrainSubmitResult({
    required this.success,
    this.isCorrect = false,
    this.points = 0,
    this.reason = '',
  });

  final bool success;
  final bool isCorrect;
  final int points;

  /// `already_attempted`, `incorrect`, or empty on a correct answer.
  final String reason;

  factory BrainSubmitResult.fromMap(Map<String, dynamic> map) =>
      BrainSubmitResult(
        success: map['success'] == true,
        isCorrect: map['is_correct'] == true,
        points: _int(map['points']),
        reason: _text(map['reason']),
      );
}

/// The happy-hour window. [configured] says whether a happy_hour_config
/// row backs the window; the multiplier is reported by the server and is
/// not applied by any payout path today, so the UI says exactly that.
class HappyHour {
  const HappyHour({
    this.isHappyHour = false,
    this.multiplier = 2,
    this.startHour = 18,
    this.endHour = 20,
    this.configured = false,
  });

  final bool isHappyHour;
  final double multiplier;
  final int startHour;
  final int endHour;
  final bool configured;

  factory HappyHour.fromMap(Map<String, dynamic> map) => HappyHour(
        isHappyHour: map['is_happy_hour'] == true,
        multiplier: map['multiplier'] is num
            ? (map['multiplier'] as num).toDouble()
            : double.tryParse('${map['multiplier'] ?? ''}') ?? 2,
        startHour: _int(map['start_hour']),
        endHour: _int(map['end_hour']),
        configured: map['configured'] == true,
      );
}

/// Everything the motivation section reads in one payload.
class MotivationStatus {
  const MotivationStatus({
    required this.streak,
    required this.brain,
    required this.happyHour,
    this.referralsUsed = 0,
    this.referralsTotal = 0,
  });

  final StreakStatus streak;
  final BrainChallenge brain;
  final HappyHour happyHour;
  final int referralsUsed;
  final int referralsTotal;

  factory MotivationStatus.fromMap(Map<String, dynamic> map) {
    Map<String, dynamic> section(String key) {
      final value = map[key];
      return value is Map
          ? Map<String, dynamic>.from(value)
          : <String, dynamic>{};
    }

    return MotivationStatus(
      streak: StreakStatus.fromMap(section('streak')),
      brain: BrainChallenge.fromMap(section('brain_challenge')),
      happyHour: HappyHour.fromMap(section('happy_hour')),
      referralsUsed: _int(map['referrals_used']),
      referralsTotal: _int(map['referrals_total']),
    );
  }
}

/// One row of the season leaderboard.
class SeasonEntry {
  const SeasonEntry({
    required this.rank,
    required this.userId,
    required this.name,
    this.photoUrl = '',
    this.customId = '',
    this.activeFrameId = '',
    this.totalScore = 0,
    this.quizzesCompleted = 0,
    this.isSelf = false,
  });

  final int rank;
  final String userId;
  final String name;
  final String photoUrl;
  final String customId;
  final String activeFrameId;
  final int totalScore;
  final int quizzesCompleted;
  final bool isSelf;

  factory SeasonEntry.fromMap(Map<String, dynamic> map) => SeasonEntry(
        rank: _int(map['rank']),
        userId: _text(map['user_id']),
        name: _text(map['name']),
        photoUrl: qsAbsoluteAssetUrl(_text(map['photo_url'])),
        customId: _text(map['custom_id']),
        activeFrameId: _text(map['active_frame_id']),
        totalScore: _int(map['total_score']),
        quizzesCompleted: _int(map['quizzes_completed']),
        isSelf: map['is_self'] == true,
      );
}

/// The active season and its board; [seasonId] empty means no season is
/// running, which the UI states plainly.
class SeasonBoard {
  const SeasonBoard({
    this.seasonId = '',
    this.name = '',
    this.endsAt,
    this.membersCount = 0,
    this.maxParticipants,
    this.entries = const [],
    this.enrolled = false,
    this.myRank,
    this.myScore,
  });

  final String seasonId;
  final String name;
  final DateTime? endsAt;
  final int membersCount;
  final int? maxParticipants;
  final List<SeasonEntry> entries;
  final bool enrolled;
  final int? myRank;
  final int? myScore;

  bool get hasSeason => seasonId.isNotEmpty;

  factory SeasonBoard.fromMap(Map<String, dynamic> map) {
    final season = map['season'];
    final seasonMap =
        season is Map ? Map<String, dynamic>.from(season) : <String, dynamic>{};
    final rawEntries = map['entries'];
    return SeasonBoard(
      seasonId: _text(seasonMap['id']),
      name: _text(seasonMap['name_ar']).isNotEmpty
          ? _text(seasonMap['name_ar'])
          : _text(seasonMap['name']),
      endsAt: DateTime.tryParse(_text(seasonMap['ends_at'])),
      membersCount: _int(seasonMap['members_count']),
      maxParticipants: seasonMap['max_participants'] == null
          ? null
          : _int(seasonMap['max_participants']),
      entries: rawEntries is List
          ? rawEntries
              .whereType<Map>()
              .map((row) => SeasonEntry.fromMap(Map<String, dynamic>.from(row)))
              .where((entry) => entry.userId.isNotEmpty)
              .toList(growable: false)
          : const [],
      enrolled: map['enrolled'] == true,
      myRank: map['my_rank'] == null ? null : _int(map['my_rank']),
      myScore: map['my_score'] == null ? null : _int(map['my_score']),
    );
  }
}

/// Explore «لك» signals: the three id sets the web's forYouFeed scores
/// from (completions, bookmarks, followed creators).
class ExploreSignals {
  const ExploreSignals({
    this.completedQuizIds = const {},
    this.bookmarkedQuizIds = const {},
    this.followedCreatorIds = const {},
  });

  final Set<String> completedQuizIds;
  final Set<String> bookmarkedQuizIds;
  final Set<String> followedCreatorIds;

  bool get isEmpty =>
      completedQuizIds.isEmpty &&
      bookmarkedQuizIds.isEmpty &&
      followedCreatorIds.isEmpty;

  factory ExploreSignals.fromMap(Map<String, dynamic> map) {
    Set<String> ids(String key) {
      final value = map[key];
      return value is List
          ? value
              .map((item) => item.toString().trim())
              .where((i) => i.isNotEmpty)
              .toSet()
          : const {};
    }

    return ExploreSignals(
      completedQuizIds: ids('completed_quiz_ids'),
      bookmarkedQuizIds: ids('bookmarked_quiz_ids'),
      followedCreatorIds: ids('followed_creator_ids'),
    );
  }
}

/// One avatar preset from the web catalog (AVATAR_PRESETS in
/// src/constants/profileAssets.ts). [path] is site-relative; the Edge
/// allowlist carries the same paths and stores the absolute URL.
class AvatarPreset {
  const AvatarPreset({
    required this.id,
    required this.labelAr,
    required this.path,
    required this.isGirl,
  });

  final String id;
  final String labelAr;
  final String path;
  final bool isGirl;

  String get url => '$qsSiteOrigin/$path';
  bool get isSvg => path.endsWith('.svg');
}

const List<AvatarPreset> qsAvatarPresets = [
  AvatarPreset(
      id: 'boy-robotics',
      labelAr: 'مختبر الروبوتات',
      path: 'clean-assets-replacement/avatar-robotics-student.webp',
      isGirl: false),
  AvatarPreset(
      id: 'girl-pottery',
      labelAr: 'الفخار',
      path: 'clean-assets-replacement/girl-pottery-transparent.webp',
      isGirl: true),
  AvatarPreset(
      id: 'boy-music-student',
      labelAr: 'منتج موسيقي',
      path: 'clean-assets-replacement/avatar-music-student.webp',
      isGirl: false),
  AvatarPreset(
      id: 'girl-dance',
      labelAr: 'الرقص',
      path: 'clean-assets-replacement/girl-dance-transparent.webp',
      isGirl: true),
  AvatarPreset(
      id: 'boy-photography',
      labelAr: 'التصوير',
      path: 'clean-assets-replacement/boy-photography-transparent.webp',
      isGirl: false),
  AvatarPreset(
      id: 'girl-cycling',
      labelAr: 'ركوب الدراجة',
      path: 'clean-assets-replacement/girl-cycling-transparent.webp',
      isGirl: true),
  AvatarPreset(
      id: 'girl-robotics-v2',
      labelAr: 'مستكشفة الروبوتات',
      path: 'clean-assets-replacement/avatar-girl-robotics-v2.webp',
      isGirl: true),
  AvatarPreset(
      id: 'boy-football-science-v2',
      labelAr: 'كرة وعلوم',
      path: 'clean-assets-replacement/avatar-boy-football-analyst-v2.webp',
      isGirl: false),
  AvatarPreset(
      id: 'girl-design-v2',
      labelAr: 'مصممة رقمية',
      path: 'clean-assets-replacement/avatar-girl-design-artist-v2.webp',
      isGirl: true),
  AvatarPreset(
      id: 'boy-music-walker-v2',
      labelAr: 'موسيقى ومشوار',
      path: 'clean-assets-replacement/avatar-boy-music-walker-v2.webp',
      isGirl: false),
  AvatarPreset(
      id: 'girl-astronomy-v2',
      labelAr: 'فلك ومراصد',
      path: 'clean-assets-replacement/avatar-girl-astronomy-v2.webp',
      isGirl: true),
  AvatarPreset(
      id: 'boy-chess-strategist-v3',
      labelAr: 'استراتيجي الشطرنج',
      path: 'clean-assets-replacement/avatar-boy-chess-strategist-v3.webp',
      isGirl: false),
  AvatarPreset(
      id: 'girl-basketball-science-v3',
      labelAr: 'كرة سلة وعلوم',
      path: 'clean-assets-replacement/avatar-girl-basketball-scientist-v3.webp',
      isGirl: true),
  AvatarPreset(
      id: 'boy-photo-journalist-v3',
      labelAr: 'مصور المدرسة',
      path: 'clean-assets-replacement/avatar-boy-photo-journalist-v3.webp',
      isGirl: false),
  AvatarPreset(
      id: 'girl-cyclist-coder-v3',
      labelAr: 'مستكشفة البرمجة',
      path: 'clean-assets-replacement/avatar-girl-cyclist-coder-v3.webp',
      isGirl: true),
  AvatarPreset(
      id: 'svg-boy-astronaut',
      labelAr: 'رائد فضاء',
      path: 'clean-assets-replacement/svg-avatars/svg-boy-astronaut.svg',
      isGirl: false),
  AvatarPreset(
      id: 'svg-boy-king',
      labelAr: 'الملك الذهبي',
      path: 'clean-assets-replacement/svg-avatars/svg-boy-king.svg',
      isGirl: false),
  AvatarPreset(
      id: 'svg-boy-ninja',
      labelAr: 'النينجا الشبح',
      path: 'clean-assets-replacement/svg-avatars/svg-boy-ninja.svg',
      isGirl: false),
  AvatarPreset(
      id: 'svg-boy-wizard',
      labelAr: 'الساحر',
      path: 'clean-assets-replacement/svg-avatars/svg-boy-wizard.svg',
      isGirl: false),
  AvatarPreset(
      id: 'svg-boy-robot',
      labelAr: 'الروبوت السيبراني',
      path: 'clean-assets-replacement/svg-avatars/svg-boy-robot.svg',
      isGirl: false),
  AvatarPreset(
      id: 'svg-girl-queen',
      labelAr: 'ملكة الورد',
      path: 'clean-assets-replacement/svg-avatars/svg-girl-queen.svg',
      isGirl: true),
  AvatarPreset(
      id: 'svg-girl-star',
      labelAr: 'النجمة الساطعة',
      path: 'clean-assets-replacement/svg-avatars/svg-girl-star.svg',
      isGirl: true),
  AvatarPreset(
      id: 'svg-girl-butterfly',
      labelAr: 'روح الطبيعة',
      path: 'clean-assets-replacement/svg-avatars/svg-girl-butterfly.svg',
      isGirl: true),
];

/// One cover preset from public/covers/ on the site. The web profile page
/// names profile-cover-1..6 in its contract guard and the folder carries
/// the themed set beside them; there is no web picker UI for them today,
/// so the app gallery is the first surface — the assets are the site's.
class CoverPreset {
  const CoverPreset(
      {required this.id, required this.labelAr, required this.path});

  final String id;
  final String labelAr;
  final String path;

  String get url => '$qsSiteOrigin/$path';
}

const List<CoverPreset> qsCoverPresets = [
  CoverPreset(
      id: 'profile-cover-1',
      labelAr: 'غلاف ١',
      path: 'covers/profile-cover-1.webp'),
  CoverPreset(
      id: 'profile-cover-2',
      labelAr: 'غلاف ٢',
      path: 'covers/profile-cover-2.webp'),
  CoverPreset(
      id: 'profile-cover-3',
      labelAr: 'غلاف ٣',
      path: 'covers/profile-cover-3.webp'),
  CoverPreset(
      id: 'profile-cover-4',
      labelAr: 'غلاف ٤',
      path: 'covers/profile-cover-4.webp'),
  CoverPreset(
      id: 'profile-cover-5',
      labelAr: 'غلاف ٥',
      path: 'covers/profile-cover-5.webp'),
  CoverPreset(
      id: 'profile-cover-6',
      labelAr: 'غلاف ٦',
      path: 'covers/profile-cover-6.webp'),
  CoverPreset(
      id: 'profile-cover-education',
      labelAr: 'تعليم',
      path: 'covers/profile-cover-education.webp'),
  CoverPreset(
      id: 'profile-cover-coding',
      labelAr: 'برمجة',
      path: 'covers/profile-cover-coding.webp'),
  CoverPreset(
      id: 'profile-cover-nature',
      labelAr: 'طبيعة',
      path: 'covers/profile-cover-nature.webp'),
  CoverPreset(
      id: 'profile-cover-sport',
      labelAr: 'رياضة',
      path: 'covers/profile-cover-sport.webp'),
  CoverPreset(
      id: 'profile-cover-music',
      labelAr: 'موسيقى',
      path: 'covers/profile-cover-music.webp'),
  CoverPreset(
      id: 'profile-cover-gaming',
      labelAr: 'ألعاب',
      path: 'covers/profile-cover-gaming.webp'),
  CoverPreset(
      id: 'profile-cover-girl',
      labelAr: 'طالبة',
      path: 'covers/profile-cover-girl.webp'),
  CoverPreset(
      id: 'profile-cover-youth',
      labelAr: 'شباب',
      path: 'covers/profile-cover-youth.webp'),
];

/// The level roadmap's math: the web's levelingSystem thresholds (level 1
/// at 0 XP, level 2 at 100, then the same quadratic steps to level 100 at
/// 1,000,000 XP) and its ten divisions. Unlock titles are the web's
/// per-division names; per-level perk text is not ported because the
/// database grants none of it — the roadmap shows levels and XP only.
class LevelRoadmap {
  const LevelRoadmap._();

  static final List<int> thresholds = _buildThresholds();

  static List<int> _buildThresholds() {
    final xp = List<int>.filled(101, 0);
    xp[1] = 0;
    xp[2] = 100;
    for (var level = 3; level <= 100; level++) {
      if (level <= 10) {
        xp[level] = xp[level - 1] + level * 50;
      } else if (level <= 30) {
        xp[level] = xp[level - 1] + level * 120 + 100;
      } else if (level <= 60) {
        xp[level] = xp[level - 1] + level * 350 + 800;
      } else if (level <= 90) {
        xp[level] = xp[level - 1] + level * 800 + 3000;
      } else {
        xp[level] = xp[level - 1] + level * 1600 + 4000;
      }
    }
    xp[100] = 1000000;
    return xp;
  }

  static int levelForXp(int xp) {
    var level = 1;
    for (var candidate = 2; candidate <= 100; candidate++) {
      if (xp >= thresholds[candidate]) level = candidate;
    }
    return level;
  }

  /// Division titles, the web's DIVISIONS titleAr list.
  static const List<String> divisionTitles = [
    'مستكشف صاعد',
    'باحث نشط',
    'بطل التحديات',
    'عالم كوني',
    'فيلسوف الاختبارات',
    'سيد الأكاديمية',
    'القائد الأسطوري',
    'حارس الحكمة',
    'حاكم المجرة',
    'أسطورة الفضاء الأعظم',
  ];

  static int divisionForLevel(int level) => ((level - 1) ~/ 10).clamp(0, 9);

  static String divisionTitle(int level) =>
      divisionTitles[divisionForLevel(level)];
}
