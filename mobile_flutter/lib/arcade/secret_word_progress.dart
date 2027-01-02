// Where a member stands in the thirty stages of «كلمة السر», and the rules that
// say which stage opens next.
//
// The web keeps this on the server: every cleared stage is a row, the ladder
// opens one stage past the highest cleared, and the stars a stage paid are the
// server's to decide. The app plays the same ladder with the same rules, so a
// member who clears stage four on the site finds stage five open here.
//
// The device keeps its own copy, keyed by the signed-in account, so the ladder
// opens straight away and a stage cleared with no connection is not lost. The
// server is the record; the copy here is what lets the screen draw before the
// network answers.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'secret_word_stages.dart';

/// How many stages the ladder has. The stages file is the count's source.
int get secretWordStageCount => secretWordStages.length;

/// The stage a member opens next: one past the highest they cleared.
int secretWordNextStage(int highestCleared) {
  final next = (highestCleared < 0 ? 0 : highestCleared) + 1;
  return next > secretWordStageCount ? secretWordStageCount : next;
}

/// Whether [stage] is open to a member whose highest cleared stage is
/// [highestCleared]. The first stage is always open, and clearing one opens the
/// one after it, never two.
bool secretWordStageUnlocked(int stage, int highestCleared) {
  if (stage < 1 || stage > secretWordStageCount) return false;
  return stage <= (highestCleared < 0 ? 0 : highestCleared) + 1;
}

/// The stars a cleared stage pays: three for a clean solve, two with one
/// penalty, one with more. A penalty is a hint used or a wrong password try,
/// which is the web's rule and the database's.
int secretWordStarsForPenalties(int penalties) {
  if (penalties <= 0) return 3;
  if (penalties == 1) return 2;
  return 1;
}

/// A member's place in the ladder.
class SecretWordProgress {
  const SecretWordProgress({
    this.cleared = const {},
    this.stagesSinceAd = 0,
    this.openStage = 1,
    this.stagesChecksum = secretWordStagesChecksum,
  });

  /// The stars each cleared stage paid, by stage number.
  final Map<int, int> cleared;

  /// The stage the member was last on. Kept so a resume opens where they were
  /// rather than at the start of the ladder.
  final int openStage;

  /// The checksum of the stage data this copy was written against. The board is
  /// the web's data, and it can be re-laid between two runs of the app, so a copy
  /// that names a different board than the one in the build is stale.
  final String stagesChecksum;

  /// Stages cleared since the last ad played. The screen uses it to know when
  /// an ad is due; the count itself is the server's on the web.
  final int stagesSinceAd;

  static const SecretWordProgress empty = SecretWordProgress();

  int get highestCleared {
    if (cleared.isEmpty) return 0;
    return cleared.keys.reduce((a, b) => a > b ? a : b);
  }

  int get nextStage => secretWordNextStage(highestCleared);

  /// Whether this copy was written against the stage data this build carries.
  bool get isCurrentBoard => stagesChecksum == secretWordStagesChecksum;

  /// The copy to play from. The cleared stages are the member's place and are
  /// kept whatever the board looks like, because the ladder does not change and
  /// the server is the record of it. What a changed board does invalidate is the
  /// board itself: a stage that was open is opened again from its first frame,
  /// so nothing is resumed onto letters that no longer exist. Nothing here pays
  /// or clears anything: a clear is only ever recorded by finishing a stage.
  SecretWordProgress reconciled() {
    if (isCurrentBoard) {
      return SecretWordProgress(
        cleared: cleared,
        stagesSinceAd: stagesSinceAd,
        openStage: openStage.clamp(1, secretWordStageCount),
        stagesChecksum: stagesChecksum,
      );
    }
    return SecretWordProgress(
      cleared: cleared,
      stagesSinceAd: stagesSinceAd,
      openStage: nextStage,
      stagesChecksum: secretWordStagesChecksum,
    );
  }

  bool get complete => highestCleared >= secretWordStageCount;

  bool isCleared(int stage) => cleared.containsKey(stage);

  bool isUnlocked(int stage) => secretWordStageUnlocked(stage, highestCleared);

  int starsFor(int stage) => cleared[stage] ?? 0;

  int get totalStars => cleared.values.fold(0, (sum, stars) => sum + stars);

  /// The ladder after [stage] is cleared with [stars]. A stage pays once: a
  /// replay keeps the better of the two counts and never lowers it.
  SecretWordProgress record(int stage, int stars) {
    final wasCleared = cleared.containsKey(stage);
    final kept = wasCleared && cleared[stage]! > stars ? cleared[stage]! : stars;
    final next = Map<int, int>.from(cleared)..[stage] = kept;
    final newHighest = next.keys.reduce((a, b) => a > b ? a : b);
    return SecretWordProgress(
      cleared: next,
      stagesSinceAd: wasCleared ? stagesSinceAd : stagesSinceAd + 1,
      openStage: secretWordNextStage(newHighest),
      stagesChecksum: secretWordStagesChecksum,
    );
  }

  /// The ad cursor moved to the end of the ladder as it stands now.
  SecretWordProgress withAdAcknowledged() =>
      SecretWordProgress(cleared: cleared, stagesSinceAd: 0);

  /// The further of two copies of the same member's ladder. A stale
  /// copy — a server read taken before a queued clear flushed, a
  /// device copy loaded after a stage was just cleared — must never
  /// move the ladder backwards: cleared stages union, each stage
  /// keeps its best stars, and the cursors only advance.
  SecretWordProgress mergedWith(SecretWordProgress other) {
    final merged = Map<int, int>.from(cleared);
    other.cleared.forEach((stage, stars) {
      final kept = merged[stage];
      if (kept == null || stars > kept) merged[stage] = stars;
    });
    return SecretWordProgress(
      cleared: merged,
      stagesSinceAd:
          stagesSinceAd > other.stagesSinceAd ? stagesSinceAd : other.stagesSinceAd,
      openStage: openStage > other.openStage ? openStage : other.openStage,
      // A copy naming this build's board vouches for the merged one;
      // between two stale boards, keep this copy's name.
      stagesChecksum: isCurrentBoard
          ? stagesChecksum
          : other.isCurrentBoard
              ? other.stagesChecksum
              : stagesChecksum,
    );
  }

  Map<String, dynamic> toJson() => {
        'cleared': {
          for (final entry in cleared.entries) '${entry.key}': entry.value,
        },
        'stages_since_ad': stagesSinceAd,
        'open_stage': openStage,
        'stages_checksum': stagesChecksum,
      };

  static SecretWordProgress fromJson(Object? value) {
    if (value is! Map) return empty;
    final rows = value['cleared'];
    final cleared = <int, int>{};
    if (rows is Map) {
      rows.forEach((key, stars) {
        final stage = int.tryParse('$key');
        final count = stars is num ? stars.toInt() : int.tryParse('$stars');
        if (stage != null &&
            count != null &&
            stage >= 1 &&
            stage <= secretWordStageCount) {
          cleared[stage] = count.clamp(1, 3);
        }
      });
    }
    final since = value['stages_since_ad'];
    final stagesSinceAd = since is num ? since.toInt() : 0;
    final open = value['open_stage'];
    final openStage = open is num ? open.toInt() : 1;
    final checksum = value['stages_checksum'];
    return SecretWordProgress(
      cleared: cleared,
      stagesSinceAd: stagesSinceAd < 0 ? 0 : stagesSinceAd,
      openStage: openStage < 1 ? 1 : openStage,
      // A copy written before the checksum existed names no board at all, and a
      // board it cannot name is one this build cannot vouch for.
      stagesChecksum: checksum is String ? checksum : '',
    );
  }

  /// Reads the shape the server sends: the cleared rows, the highest of them
  /// and the ad cursor. Anything unreadable falls back to an empty ladder
  /// rather than to a wrong one.
  static SecretWordProgress fromServer(Object? value) {
    if (value is! Map) return empty;
    final rows = value['cleared'];
    final cleared = <int, int>{};
    if (rows is List) {
      for (final row in rows) {
        if (row is! Map) continue;
        final stage = row['stage'];
        final stars = row['stars'];
        final number = stage is num ? stage.toInt() : int.tryParse('$stage');
        final count = stars is num ? stars.toInt() : int.tryParse('$stars');
        if (number != null &&
            count != null &&
            number >= 1 &&
            number <= secretWordStageCount) {
          cleared[number] = count.clamp(1, 3);
        }
      }
    }
    final since = value['stages_since_ad'];
    final stagesSinceAd = since is num ? since.toInt() : 0;
    return SecretWordProgress(
      cleared: cleared,
      stagesSinceAd: stagesSinceAd < 0 ? 0 : stagesSinceAd,
      openStage: secretWordNextStage(cleared.isEmpty
          ? 0
          : cleared.keys.reduce((a, b) => a > b ? a : b)),
      stagesChecksum: secretWordStagesChecksum,
    );
  }
}

/// What the server did with one cleared stage: the ladder after it and
/// the one payout it made. Coins, XP and stars all come from this single
/// clear call, exactly as on the web — the app asks for no separate
/// mini-game claim and no separate star award for كلمة السر, so a clear
/// can never pay twice. Nothing here is computed on the device.
class SecretWordClearResult {
  const SecretWordClearResult({
    required this.ok,
    this.reason,
    this.progress,
    this.alreadyCleared = false,
    this.duplicate = false,
    this.queuedOffline = false,
    this.coinsAwarded = 0,
    this.xpAwarded = 0,
    this.starsAwarded = 0,
    this.totalStars = 0,
  });

  final bool ok;
  final String? reason;

  /// The server's ladder after the clear, or null when the clear is
  /// still queued on the device.
  final SecretWordProgress? progress;
  final bool alreadyCleared;

  /// A retry of the clear that already paid: the amounts are the
  /// original ones, read back under the same client_event_key.
  final bool duplicate;

  /// Saved on the device; the server pays when the connection returns.
  final bool queuedOffline;
  final int coinsAwarded;
  final int xpAwarded;
  final int starsAwarded;

  /// The star balance after the clear, as the server counts it.
  final int totalStars;

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  /// Reads the clear payload the session function returns: the clear
  /// outcome beside the ladder it left behind.
  factory SecretWordClearResult.fromPayload(Map<String, dynamic> payload) {
    final clear = payload['clear'];
    final row = clear is Map ? Map<String, dynamic>.from(clear) : payload;
    final progress = row['progress'] ?? payload['progress'];
    final progressMap =
        progress is Map ? Map<String, dynamic>.from(progress) : null;
    return SecretWordClearResult(
      ok: row['ok'] == true,
      reason: row['reason']?.toString(),
      progress: progressMap == null
          ? null
          : SecretWordProgress.fromServer(progressMap),
      alreadyCleared: row['already_cleared'] == true,
      duplicate: row['duplicate'] == true,
      coinsAwarded: _int(row['coins_awarded']),
      xpAwarded: _int(row['xp_awarded']),
      starsAwarded: _int(row['stars_awarded']),
      totalStars: _int(row['total_stars'] ?? progressMap?['total_stars']),
    );
  }
}

/// The device's copy of a member's place, one entry per account.
class SecretWordProgressStore {
  const SecretWordProgressStore();

  static String _key(String uid) => 'secret_word_progress_v1_$uid';

  Future<SecretWordProgress> load(String uid) async {
    if (uid.trim().isEmpty) return SecretWordProgress.empty;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(uid));
      if (raw == null || raw.trim().isEmpty) return SecretWordProgress.empty;
      return SecretWordProgress.fromJson(jsonDecode(raw));
    } catch (_) {
      // A copy that cannot be read is not worth stopping the game for: the
      // server's answer, when it comes, replaces it anyway.
      return SecretWordProgress.empty;
    }
  }

  Future<void> save(String uid, SecretWordProgress progress) async {
    if (uid.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(uid), jsonEncode(progress.toJson()));
    } catch (_) {
      // Same as above: the ladder is playable without the copy.
    }
  }
}
