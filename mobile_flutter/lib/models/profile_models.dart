class QuizModel {
  const QuizModel({
    required this.id,
    required this.title,
    this.description = '',
    this.creatorName = '',
    this.creatorId = '',
    this.category = 'عام',
    this.totalPlays = 0,
    this.averageRating = 0,
    this.questionsCount = 0,
    this.timeLimit = 0,
    this.creatorPhotoUrl = '',
    this.creatorCustomId = '',
    this.coverUrl = '',
    this.tags = const [],
    this.ratingsCount = 0,
    this.createdAt,
  });

  final String id;
  final String title;
  final String description;
  final String creatorName;

  /// The account that published it, as the server names it. The card's edit and
  /// delete actions are gated on this against the signed-in account.
  final String creatorId;
  final String category;
  final int totalPlays;
  final double averageRating;

  /// Number of questions, when the server sends it (`question_count` — the
  /// stored generated column the web list reads — or the length of an
  /// embedded `questions` array).
  final int questionsCount;

  /// Time limit in minutes; 0 means the quiz is untimed.
  final int timeLimit;

  final String creatorPhotoUrl;

  /// The creator's @handle when the server sends it; the card's creator
  /// door opens the public profile by id either way.
  final String creatorCustomId;

  /// Classifier tags (`quizzes.tags`), empty until classified.
  final List<String> tags;

  /// How many ratings stand behind [averageRating].
  final int ratingsCount;

  /// The quiz's cover banner when the creator uploaded one; empty otherwise.
  final String coverUrl;

  /// When the quiz was created, when the server sends it. Discover sorts the
  /// newest chip by it, and a row without one keeps its server order.
  final DateTime? createdAt;

  factory QuizModel.fromMap(Map<String, dynamic> map) {
    return QuizModel(
      // Scalar text only: a map/list in a text column used to stringify
      // into a bogus id («{...}») or title instead of reading as absent.
      id: _asScalarText(map['id']),
      title: _asScalarText(map['title']).isEmpty
          ? 'اختبار بدون اسم'
          : _asScalarText(map['title']),
      description: _asScalarText(map['description']),
      creatorName:
          _asScalarText(map['creator_name'] ?? map['creatorName']),
      creatorId: _asScalarText(map['creator_id'] ?? map['creatorId']),
      category: _asScalarText(map['category']).isEmpty
          ? 'عام'
          : _asScalarText(map['category']),
      totalPlays: _asInt(map['total_plays'] ?? map['totalPlays']),
      // Ratings are a 0-5 scale; a NaN or a 999 from a malformed row
      // must not print as the quiz's rating.
      averageRating: _asDouble(map['avg_rating'] ?? map['averageRating'])
          .clamp(0, 5)
          .toDouble(),
      questionsCount: _asInt(
        // The column is `question_count` (singular). Reading only the
        // plural spellings left every card and the home «سؤال محفوظ»
        // total at zero whenever the server sent the count on its own.
        map['question_count'] ??
            map['questions_count'] ??
            map['questionsCount'] ??
            map['questionCount'] ??
            (map['questions'] is List ? (map['questions'] as List).length : 0),
      ),
      timeLimit: _asInt(map['time_limit'] ?? map['timeLimit']),
      creatorPhotoUrl:
          _asText(map['creator_photo_url'] ?? map['creatorPhotoUrl']),
      creatorCustomId:
          _asScalarText(map['creator_custom_id'] ?? map['creatorCustomId']),
      coverUrl: (map['cover_url'] ?? map['coverUrl'] ?? '').toString().trim(),
      // Only real string tags: a null entry used to become the literal
      // tag «null», and a nested map became «{...}».
      tags: map['tags'] is List
          ? (map['tags'] as List)
              .whereType<String>()
              .map((tag) => tag.trim())
              .where((tag) => tag.isNotEmpty)
              .toList(growable: false)
          : const [],
      ratingsCount: _asInt(map['ratings_count'] ?? map['ratingsCount']),
      createdAt: DateTime.tryParse(
          (map['created_at'] ?? map['createdAt'] ?? '').toString()),
    );
  }
}

class CompletionModel {
  const CompletionModel({
    required this.score,
    required this.totalQuestions,
    this.createdAt,
  });

  final int score;
  final int totalQuestions;
  final DateTime? createdAt;

  factory CompletionModel.fromMap(Map<String, dynamic> map) {
    return CompletionModel(
      score: _asInt(map['score']),
      totalQuestions: _asInt(map['total_questions'] ?? map['totalQuestions']),
      createdAt: DateTime.tryParse(
          (map['created_at'] ?? map['createdAt'] ?? '').toString()),
    );
  }
}

class ProfileModel {
  const ProfileModel({
    required this.id,
    required this.name,
    required this.customId,
    required this.bio,
    required this.location,
    required this.photoUrl,
    this.coverUrl = '',
    this.activeFrameId = '',
    this.activeQuizFrameId = '',
    this.gender = '',
    this.birthdate = '',
    this.onboarded = false,
    this.activeVerificationBadgeId = '',
    required this.isPremium,
    required this.isFounder,
    this.isAdmin = false,
    this.isSuspended = false,
    required this.xp,
    required this.createdQuizzes,
    required this.completions,
  });

  final String id;
  final String name;
  final String customId;
  final String bio;
  final String location;
  final String photoUrl;

  /// `users.cover_url`: the uploaded cover banner, or empty when the
  /// account has none (or the server that answered predates the column
  /// reaching the app) — the drawn ink-lattice cover stands in.
  final String coverUrl;

  /// `users.active_frame_id`: the web profile frame the account has equipped.
  final String activeFrameId;

  /// `users.active_quiz_frame_id`: the quiz-card frame worn on this
  /// account's quizzes, empty for the plain card.
  final String activeQuizFrameId;

  /// The web onboarding fields (`users.gender` / `birthdate` / `onboarded`).
  /// Gender is `male`/`female`/empty, birthdate `yyyy-mm-dd`/empty.
  final String gender;
  final String birthdate;
  final bool onboarded;

  /// `users.active_verification_badge_id`, empty when no mark is worn.
  final String activeVerificationBadgeId;

  /// Social-stats visibility, encoded by the web inside [location] as a
  /// `social:visible|hidden` chunk. Visible unless explicitly hidden.
  bool get socialVisible {
    for (final chunk in location.split('||')) {
      if (chunk.startsWith('social:')) {
        final value = chunk.substring('social:'.length).trim().toLowerCase();
        return !(value == 'hidden' || value == 'off' || value == 'private');
      }
    }
    return true;
  }

  /// The location as a person reads it: the web's marker chunks
  /// (social:/bg:/cover:/…) stripped, the rest joined.
  String get displayLocation {
    const markers = [
      'lanyard:',
      'social:',
      'bg:',
      'custombg:',
      'covertext:',
      'cover:',
      'github:',
      'country:',
    ];
    final clean = location
        .split('||')
        .map((chunk) => chunk.trim())
        .where((chunk) =>
            chunk.isNotEmpty &&
            !markers.any((marker) => chunk.toLowerCase().startsWith(marker)))
        .join(', ');
    return clean;
  }

  final bool isPremium;
  final bool isFounder;
  final bool isAdmin;

  /// `users.is_suspended`: the web blocks sign-in on it; the app shows
  /// the suspension screen from bootstrap's platform gate, and this copy
  /// rides along so the profile itself can say so too.
  final bool isSuspended;
  final int xp;
  final List<QuizModel> createdQuizzes;
  final List<CompletionModel> completions;

  ProfileModel copyWith({
    String? name,
    String? customId,
    String? bio,
    String? location,
    String? photoUrl,
    String? coverUrl,
    String? activeFrameId,
    String? activeQuizFrameId,
    String? gender,
    String? birthdate,
    bool? onboarded,
    String? activeVerificationBadgeId,
  }) {
    return ProfileModel(
      id: id,
      name: name ?? this.name,
      customId: customId ?? this.customId,
      bio: bio ?? this.bio,
      location: location ?? this.location,
      photoUrl: photoUrl ?? this.photoUrl,
      coverUrl: coverUrl ?? this.coverUrl,
      activeFrameId: activeFrameId ?? this.activeFrameId,
      activeQuizFrameId: activeQuizFrameId ?? this.activeQuizFrameId,
      gender: gender ?? this.gender,
      birthdate: birthdate ?? this.birthdate,
      onboarded: onboarded ?? this.onboarded,
      activeVerificationBadgeId:
          activeVerificationBadgeId ?? this.activeVerificationBadgeId,
      isPremium: isPremium,
      isFounder: isFounder,
      isAdmin: isAdmin,
      isSuspended: isSuspended,
      xp: xp,
      createdQuizzes: createdQuizzes,
      completions: completions,
    );
  }

  int get quizzesTaken => completions.length;

  int get accuracy {
    if (completions.isEmpty) return 0;
    final valid = completions.where((item) => item.totalQuestions > 0);
    if (valid.isEmpty) return 0;
    final ratio = valid
            .map((item) => item.score / item.totalQuestions)
            .reduce((a, b) => a + b) /
        valid.length;
    final percentage = (ratio * 100).round();
    return percentage < 0
        ? 0
        : percentage > 100
            ? 100
            : percentage;
  }

  factory ProfileModel.fromMaps({
    required String id,
    required Map<String, dynamic> user,
    required List<Map<String, dynamic>> quizzes,
    required List<Map<String, dynamic>> completions,
  }) {
    return ProfileModel(
      id: id,
      name: _asScalarText(user['name']),
      customId: _asScalarText(user['custom_id']),
      bio: _asScalarText(user['bio']),
      location: _asScalarText(user['location']),
      photoUrl: _asText(user['photo_url']),
      // An older server (or an older device cache) sends no cover at all:
      // missing, null and non-string values all read as "no cover", never
      // as the word "null" in an image URL.
      coverUrl: _asText(user['cover_url']),
      activeFrameId: _asText(user['active_frame_id']),
      activeQuizFrameId: _asText(user['active_quiz_frame_id']),
      gender: _asText(user['gender']).toLowerCase(),
      birthdate: _asText(user['birthdate']),
      onboarded: user['onboarded'] == true,
      activeVerificationBadgeId: _asText(user['active_verification_badge_id']),
      // Privilege flags grant only on an exact boolean true: a
      // stringified or numeric copy must never promote an account.
      // An expired membership must not lift the gate even when the
      // boolean was never flipped back: when the row carries an expiry
      // and it has passed (or cannot be read at all), premium is off.
      isPremium: user['is_premium'] == true && _premiumStillValid(user),
      isFounder: user['is_founder'] == true,
      isAdmin: user['is_admin'] == true,
      // Suspension is the mirror image: it restricts, so its truthy
      // encodings (1, "true" from a stringified row) still count —
      // reading them as "not suspended" would fail open.
      isSuspended: _asRestrictionFlag(user['is_suspended']),
      xp: _asInt(user['xp']),
      createdQuizzes: quizzes
          .map(QuizModel.fromMap)
          .where((item) => item.id.isNotEmpty)
          .toList(growable: false),
      completions:
          completions.map(CompletionModel.fromMap).toList(growable: false),
    );
  }
}

class TakerModel {
  const TakerModel({
    required this.name,
    required this.score,
    required this.totalQuestions,
    required this.attemptsCount,
    this.lastAttemptAt,
  });

  final String name;
  final int score;
  final int totalQuestions;
  final int attemptsCount;
  final DateTime? lastAttemptAt;

  factory TakerModel.fromMap(Map<String, dynamic> map) {
    return TakerModel(
      name: _asScalarText(map['taker_name'] ?? map['takerName']).isEmpty
          ? 'عضو بدون اسم'
          : _asScalarText(map['taker_name'] ?? map['takerName']),
      score: _asInt(map['best_score'] ?? map['score']),
      totalQuestions: _asInt(map['total_questions'] ?? map['totalQuestions']),
      attemptsCount: _asInt(map['attempts_count'] ?? map['attemptNumber'] ?? 1),
      lastAttemptAt: DateTime.tryParse(
          (map['last_attempt_at'] ?? map['created_at'] ?? '').toString()),
    );
  }
}

/// A text column as the server sent it: only a real string counts, so a
/// null, a number or a missing key from an older payload reads as empty
/// instead of stringifying into a broken URL or frame id.
String _asText(dynamic value) => value is String ? value.trim() : '';

/// A restricting flag (`is_suspended`) as the server or a device
/// cache may have encoded it: boolean true, a non-zero number, or the
/// strings "true"/"1"/"yes" all mean the restriction stands — the
/// string "1" used to read as «not suspended» and fail open.
/// Everything else — false, 0, "false", missing — means it does not.
bool _asRestrictionFlag(dynamic value) =>
    value == true ||
    (value is num && value.isFinite && value != 0) ||
    (value is String &&
        const {'true', '1', 'yes'}.contains(value.trim().toLowerCase()));

/// Whether a premium row's own expiry, when it carries one, is still
/// ahead. No expiry key (the common payload) means the boolean alone
/// decides. A present-but-unreadable expiry fails closed: a gate must
/// not lift on a date nobody can parse.
bool _premiumStillValid(Map<String, dynamic> user) {
  for (final key in const [
    'premium_expires_at',
    'membership_expires_at',
    'premium_until',
    'membership_until',
  ]) {
    final raw = user[key];
    if (raw == null) continue;
    final expiry = _asExpiry(raw);
    return expiry != null && expiry.isAfter(DateTime.now());
  }
  return true;
}

/// An expiry as an instant: an ISO string, or epoch seconds/millis as
/// a number or numeric string. Null when it is none of those.
DateTime? _asExpiry(dynamic value) {
  if (value is String) {
    final parsed = DateTime.tryParse(value.trim());
    if (parsed != null) return parsed;
    final numeric = double.tryParse(value.trim());
    return numeric == null ? null : _epochToDate(numeric);
  }
  if (value is num) return _epochToDate(value.toDouble());
  return null;
}

DateTime? _epochToDate(double value) {
  if (!value.isFinite || value <= 0) return null;
  // Below ~1e11 the value is epoch seconds; above it, milliseconds.
  final millis = value < 1e11 ? value * 1000 : value;
  return DateTime.fromMillisecondsSinceEpoch(millis.round());
}

/// A text column that may legitimately arrive as a number (a numeric
/// id or handle): strings pass trimmed, finite numbers print plainly,
/// and anything else (null, bool, map, list) reads as absent instead
/// of stringifying into «{...}» or «null».
String _asScalarText(dynamic value) {
  if (value is String) return value.trim();
  if (value is num && value.isFinite) {
    return value == value.roundToDouble()
        ? value.round().toString()
        : value.toString();
  }
  return '';
}

/// Which profile image an upload is for. The wire names are the edge
/// function's `kind` values.
enum ProfileImageKind {
  avatar('avatar'),
  cover('cover');

  const ProfileImageKind(this.wireName);

  final String wireName;
}

/// A signed upload slot for one profile image, as the session function
/// hands it out: the bytes go straight to storage at [signedUrl], and
/// [publicUrl] is what the profile then points at.
class ProfileImageUpload {
  const ProfileImageUpload({
    required this.kind,
    required this.path,
    required this.signedUrl,
    required this.publicUrl,
    required this.bucket,
    required this.maxBytes,
  });

  final ProfileImageKind kind;

  /// Storage path inside [bucket], under the caller's own prefix.
  final String path;
  final String signedUrl;
  final String publicUrl;
  final String bucket;
  final int maxBytes;

  factory ProfileImageUpload.fromMap(
    ProfileImageKind kind,
    Map<String, dynamic> map,
  ) {
    return ProfileImageUpload(
      kind: kind,
      path: _asText(map['path']),
      signedUrl: _asText(map['signed_url']),
      publicUrl: _asText(map['public_url']),
      bucket: _asText(map['bucket']),
      maxBytes: _asInt(map['max_bytes']),
    );
  }

  bool get isUsable => signedUrl.isNotEmpty && publicUrl.isNotEmpty;
}

double _asDouble(dynamic value) {
  final parsed =
      value is num ? value.toDouble() : double.tryParse('${value ?? ''}'.trim());
  // «NaN»/«Infinity» parse as doubles too; neither is a rating.
  if (parsed == null || !parsed.isFinite || parsed < 0) return 0;
  return parsed;
}

/// A count/stat column: never negative, never non-finite. `double.nan`
/// and the string «NaN» used to reach `.round()` and throw out of the
/// factory, taking the whole profile/quiz list down with one bad row;
/// a negative count printed as-is (or, for a time limit, read as a
/// negative duration). Absurd magnitudes cap instead of overflowing.
int _asInt(dynamic value) {
  final parsed = value is num
      ? value.toDouble()
      // A numeric column can arrive stringified with its decimal point
      // («120.0»); int.tryParse refuses that and the stat printed zero.
      : double.tryParse(value?.toString().trim() ?? '');
  if (parsed == null || !parsed.isFinite || parsed <= 0) return 0;
  return parsed > 1e12 ? 1000000000000 : parsed.round();
}

/// One row of the global leaderboard (public.get_leaderboard).
class LeaderboardUser {
  const LeaderboardUser({
    required this.userId,
    required this.name,
    this.customId = '',
    this.photoUrl = '',
    this.activeFrameId = '',
    this.coverUrl = '',
    this.xp = 0,
    this.accuracy = 0,
    this.quizzesSolved = 0,
    this.isPremium = false,
  });

  final String userId;
  final String name;
  final String customId;
  final String photoUrl;
  final String activeFrameId;
  final String coverUrl;
  final int xp;
  final int accuracy;
  final int quizzesSolved;
  final bool isPremium;

  // Same hardening as the profile counts: a NaN xp used to throw in
  // toInt, a stringified «120.0» read as zero, negatives printed.
  static int _int(dynamic v) => _asInt(v);

  factory LeaderboardUser.fromMap(Map<String, dynamic> map) => LeaderboardUser(
        userId: _asScalarText(
            map['user_id'] ?? map['userId'] ?? map['uid'] ?? map['id']),
        name: _asScalarText(map['name'] ?? map['display_name']),
        customId: _asScalarText(map['custom_id'] ?? map['customId']),
        photoUrl: _asText(map['photo_url'] ?? map['photoUrl']),
        activeFrameId: _asText(map['active_frame_id'] ?? map['activeFrameId']),
        coverUrl: _asText(map['cover_url'] ?? map['coverUrl']),
        xp: _int(map['xp']),
        accuracy: _int(map['accuracy']).clamp(0, 100),
        quizzesSolved: _int(map['quizzes_solved'] ?? map['quizzesSolved']),
        isPremium: map['is_premium'] == true || map['isPremium'] == true,
      );
}
