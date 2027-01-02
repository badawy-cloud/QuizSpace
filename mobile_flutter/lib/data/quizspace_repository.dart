import 'dart:async';
import '../arcade/secret_word_progress.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/admin_models.dart';
import '../models/billing_models.dart';
import '../models/classroom_models.dart';
import '../models/community_models.dart';
import '../models/inbox_models.dart';
import '../models/parity_depth_models.dart';
import '../models/parity_depth3_models.dart';
import '../models/parity_depth3b_models.dart';
import '../models/parity_models.dart';
import '../models/reward_models.dart';
import '../models/study_subjects_models.dart';
import '../models/cosmo_history_models.dart';
import '../models/profile_models.dart';
import '../models/quiz_models.dart';
import '../security/app_integrity.dart';
import '../security/pinned_http.dart';
import '../services/account_security_api.dart';
import '../services/connectivity_service.dart';
import '../services/background_sync_scheduler.dart';
import '../services/offline_queue.dart';
import '../services/quiz_offline_pack.dart';
import '../services/onboarding_store.dart';
import '../services/profile_store.dart';
import '../services/creator_draft_store.dart';

class AdminOverview {
  const AdminOverview(
      {required this.users, required this.quizzes, required this.completions});

  final int users;
  final int quizzes;
  final int completions;

  factory AdminOverview.fromMap(Map<String, dynamic> map) {
    int parse(dynamic value) => value is num
        ? value.round()
        : int.tryParse(value?.toString() ?? '') ?? 0;
    return AdminOverview(
        users: parse(map['users']),
        quizzes: parse(map['quizzes']),
        completions: parse(map['completions']));
  }
}

class NotificationPreferences {
  const NotificationPreferences(
      {this.emailAlerts = true,
      this.rankUpdates = true,
      this.weeklyReports = false,
      this.pushEnabled = true});

  final bool emailAlerts;
  final bool rankUpdates;
  final bool weeklyReports;
  final bool pushEnabled;

  factory NotificationPreferences.fromMap(Map<String, dynamic> map) =>
      NotificationPreferences(
        emailAlerts: map['email_alerts'] != false,
        rankUpdates: map['rank_updates'] != false,
        weeklyReports: map['weekly_reports'] == true,
        pushEnabled: map['push_enabled'] != false,
      );
}

class MobileSessionException implements Exception {
  const MobileSessionException(this.message,
      {this.transient = false, this.code});

  final String message;

  /// True when the failure is the server/transport stumbling (5xx, a
  /// truncated reply) rather than a judgement on the request: an
  /// idempotent claim may queue and replay instead of losing its reward.
  final bool transient;

  /// The server's stable refusal code (`study_subject_limit`, …) when
  /// it sent one. [message] stays Arabic for the member; the code lets
  /// a screen that knows the exact caps word the refusal precisely
  /// (the upgrade message) instead of showing the generic line.
  final String? code;

  @override
  String toString() => message;
}

/// The request never got a server answer because the connection is down.
/// [ambiguous] is true when the request may still have landed (a
/// timeout): idempotent writes may queue and retry — a quiz attempt
/// with its attempt key, capped stars, a stage-gated clear, and now a
/// mini-game play under its client_event_key, which the server
/// arbitrates so one run can never pay twice.
class OfflineNetworkException extends MobileSessionException {
  const OfflineNetworkException(super.message, {this.ambiguous = false});

  final bool ambiguous;
}

/// HTTP statuses that say "not now", never "this event is wrong":
/// an expired/refused session (401/403), a request timeout (408),
/// rate limiting (429) and every 5xx are the road or the server
/// stumbling, so a queued event retries uncounted instead of burning
/// its drop ceiling while the member can do nothing about it. Only a
/// stable validation refusal (the other 4xx, with the server's own
/// refusal code) counts toward the ceiling.
@visibleForTesting
bool isTransientSyncStatusCode(int statusCode) =>
    statusCode == 401 ||
    statusCode == 403 ||
    statusCode == 408 ||
    statusCode == 429 ||
    statusCode >= 500;

/// How one failed flush send classifies. Transport-shaped failures —
/// offline, handshake, a truncated/unparseable reply, a hung call
/// timing out, and any FirebaseAuth failure while fetching the token
/// (the session may simply need its next refresh) — are uncounted
/// [OfflineFlushOutcome.retryLater]. A judged server refusal counts;
/// so does an unknown error, which is a poison event, not a closed
/// road, and must eventually drop.
@visibleForTesting
OfflineFlushOutcome syncFlushOutcomeForError(Object error) {
  if (error is OfflineNetworkException) {
    return OfflineFlushOutcome.retryLater;
  }
  if (error is MobileSessionException) {
    return error.transient
        ? OfflineFlushOutcome.retryLater
        : OfflineFlushOutcome.retryLaterCounted;
  }
  if (error is HandshakeException ||
      error is FormatException ||
      error is TimeoutException ||
      error is SocketException ||
      error is HttpException ||
      error is firebase.FirebaseAuthException) {
    return OfflineFlushOutcome.retryLater;
  }
  return OfflineFlushOutcome.retryLaterCounted;
}

/// The stable refusal code an admin action failed with. The session
/// layer keeps the member-facing [MobileSessionException.message]
/// Arabic and puts the server's code (`admin_required`, …) in
/// [MobileSessionException.code], so reading the message alone never
/// recognises a demotion — the parity layer already reads the code
/// first, and admin actions must too.
@visibleForTesting
String adminErrorCode(MobileSessionException error) =>
    error.code ?? error.message;

/// Whether [code] is the server saying this account is not an admin:
/// the signal that closes every open admin screen at once.
@visibleForTesting
bool isAdminRefusalCode(String code) =>
    code == 'admin_required' || code == 'forbidden';

/// Whether a server role answer stamped for [answerUid] may be
/// recorded for whoever holds the phone now. Once auth is ready the
/// answer must name the signed-in account exactly: an empty stamp, a
/// signed-out phone, or a different account all drop it, so a late
/// answer for the previous account cannot resurrect its admin access
/// after sign-out or a switch. Before Firebase is ready (cold start,
/// tests) there is no session to compare against and the answer
/// stands, as it always did.
@visibleForTesting
bool roleAnswerApplies({
  required String answerUid,
  required String? currentUid,
  required bool authReady,
}) {
  if (!authReady) return true;
  return answerUid.isNotEmpty &&
      currentUid != null &&
      currentUid.isNotEmpty &&
      answerUid == currentUid;
}

/// The confirmed admin flag in [state] as it applies to the signed-in
/// account, or null when no server answer for this account has
/// landed. Fail-closed once auth is ready: signed out, an unstamped
/// state, or another account's state all read as unknown, never as
/// the previous holder's role.
@visibleForTesting
bool? confirmedAdminFor({
  required ({String uid, bool isAdmin, bool confirmed})? state,
  required String? currentUid,
  required bool authReady,
}) {
  if (state == null || !state.confirmed) return null;
  if (!roleAnswerApplies(
      answerUid: state.uid, currentUid: currentUid, authReady: authReady)) {
    return null;
  }
  return state.isAdmin;
}

/// Whether a short-TTL read copy stamped for [ownerUid] may answer
/// now. An empty stamp never matches — not even a signed-out phone,
/// whose uid is also empty — so a copy read while nobody (or a
/// previous account) was signed in cannot serve the next holder.
@visibleForTesting
bool readCacheApplies({
  required String ownerUid,
  required String? currentUid,
  required DateTime at,
  required DateTime now,
  required Duration ttl,
}) =>
    ownerUid.isNotEmpty &&
    currentUid != null &&
    ownerUid == currentUid &&
    now.difference(at) < ttl;

/// Whether a profile payload's user row may describe [appUid]. A row
/// that names a different account (a mismatched bootstrap answer, a
/// device cache whose envelope was swapped) must not lend its
/// admin/premium/suspension flags to this account; a row that names
/// nobody is the older server shape and stands.
@visibleForTesting
bool profileRowMatchesAccount(String appUid, Map<String, dynamic> user) {
  final rowUid = (user['uid'] ?? user['id'] ?? '').toString().trim();
  return rowUid.isEmpty || rowUid == appUid.trim();
}

/// The leaderboard board size the client will ask for. The screen
/// tops out at 200 rows; clamping here keeps a stray caller from
/// over-fetching the whole board (or, with a negative limit, from
/// crashing the client-side `take` after the round trip).
@visibleForTesting
int clampLeaderboardLimit(int limit) => limit.clamp(1, 200);

enum MobileAuthNoticeKind { success, error }

/// The server's Arabic sentence when it sent one, else [fallback]: a raw
/// English refusal code (`purchase_failed`) must never reach the member.
String arabicErrorOrFallback(Object error, String fallback) {
  if (error is MobileSessionException) {
    final message = error.message.trim();
    if (message.isNotEmpty && RegExp(r'[\u0600-\u06FF]').hasMatch(message)) {
      return message;
    }
  }
  return fallback;
}

/// A fresh idempotency key for one quiz attempt.
///
/// The submit RPC is idempotent on this key, so a retry of the same attempt (a
/// save that timed out on the phone but landed on the server) returns the
/// completion that is already stored instead of writing a second one and paying
/// the points twice. Random rather than time-based, so two attempts started in
/// the same millisecond cannot collide.
String newQuizAttemptKey() {
  final random = math.Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return 'att-${bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}';
}

class MobileAuthNotice {
  const MobileAuthNotice(
      {required this.email, required this.message, required this.kind});

  final String email;
  final String message;
  final MobileAuthNoticeKind kind;
}

/// One run's identity, minted when the run starts and carried by the
/// screen until it settles. The session belongs to this run alone: a
/// second run of the same game (or another account signing in) can
/// never steal it, and the owner captured here is who the reward
/// queues for if the account changes before the settle lands.
class GameRunTicket {
  const GameRunTicket({
    required this.game,
    required this.ownerUid,
    required this.sessionId,
  });

  final String game;

  /// Who started the run; null when nobody was signed in.
  final String? ownerUid;

  /// The server play session for this run, or null when the run
  /// started offline / signed out. A null session refuses the coins
  /// claim honestly (no_session); play itself stays open.
  final Future<String?> sessionId;
}

/// What one finished run's two payout legs did. Each leg carries its
/// own result or its own error, so a refused claim never hides the
/// stars and a stars failure never hides the coins.
class GameRunSettlement {
  const GameRunSettlement({
    this.play,
    this.playError,
    this.award,
    this.awardError,
  });

  final MiniGamePlay? play;
  final Object? playError;

  /// Null when the run earned no stars and no stars leg was sent.
  final Map<String, dynamic>? award;
  final Object? awardError;
}

class QuizSpaceRepository {
  /// One in-flight verification-pack fetch per quiz, shared by entry
  /// preload and the first answer tap so answers load exactly once.
  final Map<String, Future<void>> _packFetches = {};
  QuizSpaceRepository(
      {required this.supabaseUrl, required this.supabaseAnonKey}) {
    _registerOfflineHandlers();
    // A flush must stop if its owner signs out or another account
    // signs in mid-pass: the handlers below send with the current
    // account's token, never the event owner's.
    OfflineQueue.instance.ownerStillActive = (uid) => _currentUid == uid;
    // One listener for the process, delegating to the newest
    // repository: every instance used to add its own listener to the
    // singleton and none was ever removed, so each repository the
    // app built (shell, background pass, tests) force-flushed again
    // on every reconnect for the rest of the process.
    _activeRepository = this;
    if (!_connectivityListenerRegistered) {
      _connectivityListenerRegistered = true;
      ConnectivityService.instance.online
          .addListener(_onConnectivityChangedStatic);
      ConnectivityService.instance.trafficOnlineTick
          .addListener(_onTrafficOnlineStatic);
    }
  }

  /// Newest notification this account has actually seen on screen,
  /// captured when the inbox loads. A queued mark-all carries it as
  /// its cutoff, so a late background flush cannot mark read a
  /// notification that arrived after the member tapped «الكل» and
  /// was never seen. The server may ignore the cutoff fields today;
  /// carrying them is harmless and lets it honour them later.
  ({String uid, String id, String createdAt})? _newestSeenNotification;

  /// Same cutoff per DM contact, captured when the conversation
  /// loads.
  final Map<String, ({String uid, String id, String createdAt})>
      _newestSeenDmByContact = {};

  static QuizSpaceRepository? _activeRepository;
  static bool _connectivityListenerRegistered = false;

  static void _onConnectivityChangedStatic() =>
      _activeRepository?._onConnectivityChanged();

  static void _onTrafficOnlineStatic() => _activeRepository?._onTrafficOnline();

  void _onConnectivityChanged() {
    if (!ConnectivityService.instance.isOnline) return;
    // Whatever changed while the road was closed (a plan bought on
    // the web, an offer ending) must not be answered by a TTL copy
    // from before the outage.
    _clearReadCaches();
    final uid = _currentUid;
    if (uid == null || uid.isEmpty) return;
    // A probe-only "online" (the site answered, the API has not) must
    // not force-flush: when the API is the half that is down, the
    // probe flipping back every few seconds used to re-send the
    // whole outbox into the same wall and defeat every backoff
    // clock. Due events still go; the rest wait for real traffic to
    // prove the API road open ([_onTrafficOnline]) or their timer.
    unawaited(OfflineQueue.instance.flush(uid,
        force: ConnectivityService.instance.trafficConfirmedOnline));
  }

  /// Real API traffic just landed after a failure: now a force-flush
  /// is earned, even if the probe had already flipped the banner
  /// online (no value change, so [_onConnectivityChanged] never ran
  /// for this transition).
  void _onTrafficOnline() {
    _clearReadCaches();
    final uid = _currentUid;
    if (uid != null && uid.isNotEmpty) {
      unawaited(OfflineQueue.instance.flush(uid, force: true));
    }
  }

  /// The outbox drains through the same raw calls the screens use, minus
  /// the queueing wrapper, so a flush can never re-queue itself.
  void _registerOfflineHandlers() {
    final queue = OfflineQueue.instance;
    queue.registerHandler('mini_game_play', (event) async {
      try {
        await _claimMiniGamePlayNow(
          game: (event.payload['game'] ?? '').toString(),
          score: (event.payload['score'] as num?)?.toInt() ?? 0,
          clientEventKey:
              (event.payload['client_event_key'] ?? event.id).toString(),
          sessionId: event.payload['session_id']?.toString(),
          expectedUid: event.ownerUid,
        );
        // Paid, refused, or already judged under this key: finished.
        return OfflineFlushOutcome.done;
      } catch (error) {
        // Transient/transport failures retry uncounted; only a
        // stable server refusal counts toward the drop ceiling
        // (see [syncFlushOutcomeForError]).
        return syncFlushOutcomeForError(error);
      }
    });
    queue.registerHandler('game_stars', (event) async {
      try {
        await _awardGameStarsNow(
          game: (event.payload['game'] ?? '').toString(),
          level: (event.payload['level'] as num?)?.toInt() ?? 0,
          stars: (event.payload['stars'] as num?)?.toInt() ?? 0,
          clientEventKey:
              (event.payload['client_event_key'] ?? event.id).toString(),
          expectedUid: event.ownerUid,
        );
        return OfflineFlushOutcome.done;
      } catch (error) {
        // Transient/transport failures retry uncounted; only a
        // stable server refusal counts toward the drop ceiling
        // (see [syncFlushOutcomeForError]).
        return syncFlushOutcomeForError(error);
      }
    });
    queue.registerHandler('secret_word_clear', (event) async {
      try {
        await _clearSecretWordStageNow(
          stage: (event.payload['stage'] as num?)?.toInt() ?? 0,
          score: (event.payload['score'] as num?)?.toInt() ?? 0,
          hintsUsed: (event.payload['hints_used'] as num?)?.toInt() ?? 0,
          wrongAttempts:
              (event.payload['wrong_attempts'] as num?)?.toInt() ?? 0,
          clientEventKey:
              (event.payload['client_event_key'] ?? event.id).toString(),
          expectedUid: event.ownerUid,
        );
        return OfflineFlushOutcome.done;
      } catch (error) {
        // Transient/transport failures retry uncounted; only a
        // stable server refusal counts toward the drop ceiling
        // (see [syncFlushOutcomeForError]).
        return syncFlushOutcomeForError(error);
      }
    });
    queue.registerHandler('quiz_attempt', (event) async {
      try {
        final rawAnswers = event.payload['answers'];
        final rawEssays = event.payload['essay_answers'];
        await _submitQuizAttemptNow(
          quizId: (event.payload['quiz_id'] ?? '').toString(),
          answers: [
            if (rawAnswers is List)
              for (final answer in rawAnswers) answer?.toString(),
          ],
          clientAttemptKey:
              (event.payload['client_attempt_key'] ?? '').toString(),
          // The rating/feedback given with the attempt ride the queue
          // too; dropping them here silently lost the quiz's rating
          // for every attempt solved offline.
          rating: (event.payload['rating'] as num?)?.toInt(),
          feedback: (event.payload['feedback'] ?? '').toString(),
          expectedUid: event.ownerUid,
          essayAnswers: {
            if (rawEssays is Map)
              for (final entry in rawEssays.entries)
                if (int.tryParse(entry.key.toString()) != null)
                  int.parse(entry.key.toString()): entry.value.toString(),
          },
        );
        return OfflineFlushOutcome.done;
      } catch (error) {
        // Transient/transport failures retry uncounted; only a
        // stable server refusal counts toward the drop ceiling
        // (see [syncFlushOutcomeForError]).
        return syncFlushOutcomeForError(error);
      }
    });

    // Account housekeeping: every write below is naturally
    // idempotent (mark read twice, delete a bookmark twice, upsert
    // the same preferences twice all land in the same state), so a
    // background replay after a lost response is safe by construction.
    Future<OfflineFlushOutcome> housekeeping(
        Future<void> Function() write) async {
      try {
        await write();
        return OfflineFlushOutcome.done;
      } catch (error) {
        // Transient/transport failures retry uncounted; only a
        // stable server refusal counts toward the drop ceiling
        // (see [syncFlushOutcomeForError]).
        return syncFlushOutcomeForError(error);
      }
    }

    queue.registerHandler(
        'notification_read',
        (event) => housekeeping(() => _markNotificationReadNow(
            (event.payload['notification_id'] ?? '').toString(),
            expectedUid: event.ownerUid)));
    queue.registerHandler(
        'notification_read_all',
        (event) => housekeeping(() => _markAllNotificationsReadNow(
              readUpToId: event.payload['read_up_to_id']?.toString(),
              readUpToCreatedAt:
                  event.payload['read_up_to_created_at']?.toString(),
              expectedUid: event.ownerUid,
            )));
    queue.registerHandler(
        'notification_dismiss',
        (event) => housekeeping(() => _dismissNotificationNow(
            (event.payload['notification_id'] ?? '').toString(),
            expectedUid: event.ownerUid)));
    queue.registerHandler(
        'dm_mark_read',
        (event) => housekeeping(() => _markDmReadNow(
              (event.payload['contact_id'] ?? '').toString(),
              readUpToId: event.payload['read_up_to_id']?.toString(),
              readUpToCreatedAt:
                  event.payload['read_up_to_created_at']?.toString(),
              expectedUid: event.ownerUid,
            )));
    queue.registerHandler(
        'bookmark_add',
        (event) => housekeeping(() => _addBookmarkNow(
            (event.payload['quiz_id'] ?? '').toString(),
            expectedUid: event.ownerUid)));
    queue.registerHandler(
        'bookmark_remove',
        (event) => housekeeping(() => _removeBookmarkNow(
            (event.payload['quiz_id'] ?? '').toString(),
            expectedUid: event.ownerUid)));
    queue.registerHandler('notification_prefs', (event) {
      final prefs = event.payload['preferences'];
      return housekeeping(() => _saveNotificationPreferencesNow(
            NotificationPreferences.fromMap(
                prefs is Map ? Map<String, dynamic>.from(prefs) : const {}),
            expectedUid: event.ownerUid,
          ));
    });
  }

  /// Queues one intent for the signed-in account. False when nobody is
  /// signed in, so callers surface the original failure instead of
  /// pretending the result is saved.
  Future<bool> _enqueueOffline(String type, Map<String, dynamic> payload,
      {String? id, String? ownerUid, bool flushNow = true}) async {
    // The event belongs to whoever earned it, captured when the claim
    // began — not whoever happens to be signed in when it queues.
    final uid =
        (ownerUid != null && ownerUid.isNotEmpty) ? ownerUid : _currentUid;
    if (uid == null || uid.isEmpty) return false;
    final queued = await OfflineQueue.instance
        .enqueue(type: type, ownerUid: uid, payload: payload, id: id);
    if (queued == null) return false;
    // If the app closes before the connection returns, Android's
    // expedited work is what still lands this when it does.
    BackgroundSyncScheduler.scheduleExpedited();
    // Queued while the road is open (a send that just failed, not a
    // dead connection): try now instead of waiting for a reconnect
    // that is never coming because we never went offline. A
    // write-ahead intent passes flushNow false: its own direct send
    // is about to run, and a flush racing it would present the same
    // key twice for no gain — the settle flushes once at the end if
    // a leg is still queued.
    if (flushNow &&
        ConnectivityService.instance.isOnline &&
        _currentUid == uid) {
      unawaited(OfflineQueue.instance.flush(uid, force: true));
    }
    return true;
  }

  /// A claim whose account changed mid-settle must never send under the
  /// new account's token: it queues under its earner instead.
  bool _accountChanged(String? uid) =>
      uid != null && uid.isNotEmpty && _currentUid != uid;

  void _guardExpectedUid(String? expectedUid) {
    if (_accountChanged(expectedUid)) {
      throw const OfflineNetworkException(
          'تبدّل الحساب أثناء التسجيل، فالمكافأة هتتزامن لصاحبها.');
    }
  }

  /// Drops a write-ahead intent the server has now judged (paid or
  /// refused), so it never replays. Best effort: if the removal
  /// itself fails, the replay presents the same idempotency key and
  /// reads the original outcome back instead of paying twice.
  /// [enqueuedBeforeMs] spares a newer intent queued under the same
  /// dedupe key while this send was in flight.
  Future<void> _removeQueuedIntent(
      String? ownerUid, String dedupeKey, int enqueuedBeforeMs) async {
    if (ownerUid == null || ownerUid.isEmpty) return;
    try {
      await OfflineQueue.instance.removeByDedupeKey(ownerUid, dedupeKey,
          enqueuedBeforeMs: enqueuedBeforeMs);
    } catch (_) {
      // See above: the key makes a stray replay safe.
    }
  }

  /// Queue-or-send for idempotent housekeeping, write-ahead like
  /// the game legs: the intent is durable in the outbox before any
  /// network send, so killing the app mid-send (or a transient 5xx)
  /// cannot lose it, and a judged outcome removes it so it never
  /// replays. Resolves once the intent is durable — sent, or queued
  /// for the background flush — so screens update optimistically
  /// without losing the write. The owner is captured up front: if
  /// the account changes while queueing, the intent stays queued
  /// for its owner and never sends under the new account's token.
  Future<void> _sendOrQueue(
      String type, Map<String, dynamic> payload, Future<void> Function() send,
      {String? dedupeKey}) async {
    final uid = _currentUid;
    final intent = {
      ...payload,
      if (dedupeKey != null) 'dedupe_key': dedupeKey,
    };
    var queued = dedupeKey != null &&
        await _enqueueOffline(type, intent, ownerUid: uid, flushNow: false);
    final queuedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (ConnectivityService.instance.isOffline || _accountChanged(uid)) {
      if (!queued && dedupeKey == null) {
        // No dedupe key means no write-ahead copy to remove after
        // a judged send, so this shape queues only once the road
        // is known closed (the old behaviour).
        queued = await _enqueueOffline(type, intent, ownerUid: uid);
      }
      if (queued) return;
      if (_accountChanged(uid)) {
        throw const OfflineNetworkException(
            'تبدّل الحساب أثناء الحفظ، فالتعديل هيتزامن لصاحبه.');
      }
      // Could not queue and the road is closed: fall through to the
      // send, which surfaces the real failure instead of a promise.
    }
    try {
      await send();
    } on MobileSessionException catch (error) {
      if (error is OfflineNetworkException || error.transient) {
        // Offline, ambiguous, or a transient stumble (5xx, 401/403,
        // 408/429, truncated reply): the write-ahead intent stays
        // and lands in the background instead of being lost.
        if (!queued) {
          queued = await _enqueueOffline(type, intent,
              ownerUid: uid, flushNow: false);
        }
        if (queued) return;
      } else if (queued && dedupeKey != null) {
        // A judged refusal removes the intent: replaying a verdict
        // only burns the drop ceiling.
        await _removeQueuedIntent(uid, dedupeKey, queuedAtMs);
      }
      rethrow;
    }
    // The server accepted the intent: drop the write-ahead copy so
    // it never replays over a newer choice. Only copies queued up
    // to this send are stale — a newer intent queued while it was
    // in flight is the member's latest word and survives. If a
    // stale copy is already sending, it cannot be recalled, so this
    // intent queues behind it and lands last instead.
    if (dedupeKey != null && uid != null && uid.isNotEmpty) {
      final conflict = await OfflineQueue.instance
          .removeByDedupeKey(uid, dedupeKey, enqueuedBeforeMs: queuedAtMs);
      if (conflict) await _enqueueOffline(type, intent, ownerUid: uid);
    }
  }

  final String supabaseUrl;
  final String supabaseAnonKey;

  Stream<firebase.User?> get authChanges =>
      firebase.FirebaseAuth.instance.authStateChanges();

  /// Null before Firebase is ready (cold start, tests) instead of
  /// throwing: callers asking "who is signed in" must not crash the
  /// screen that asked.
  firebase.User? get currentUser {
    try {
      return firebase.FirebaseAuth.instance.currentUser;
    } catch (_) {
      return null;
    }
  }

  /// The signed-in uid, or null before Firebase is ready (cold start, tests).
  String? get _currentUid {
    try {
      return currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// Whether Firebase Auth exists yet. Once it does, a null
  /// [_currentUid] means signed out — a real state role answers must
  /// fail closed on — while before it (cold start, tests) there is no
  /// session to compare a role answer against at all.
  bool get _authReady {
    try {
      firebase.FirebaseAuth.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool _googleInitialized = false;
  MobileAuthNotice? _pendingAuthNotice;

  // --- Read dedupe + short TTL caches (performance) ---
  //
  // Identical reads that overlap in time share one request: the shell and
  // home both asking for the profile, or billing and the store both asking
  // for the catalog, used to pay for the same answer twice. Only actions
  // on [_readActions] dedupe — writes, payments and claims are never on
  // the list, so two submits always reach the server twice. The entry is
  // dropped the moment the request settles, success or failure, so this
  // never serves a stale answer; the TTL caches below are the only place
  // staleness is allowed, and only where it is named.
  final Map<String, Future<dynamic>> _inFlightReads =
      <String, Future<dynamic>>{};

  /// Shares one in-flight [run] between identical concurrent readers.
  /// The entry is removed as soon as the future settles — before any
  /// awaiter resumes, since this listener registered first — so the
  /// next caller always reads fresh, and a failure is never replayed.
  Future<T> _dedupeRead<T>(String key, Future<T> Function() run) {
    final existing = _inFlightReads[key];
    if (existing != null) return existing as Future<T>;
    final Future<T> future;
    try {
      future = run();
    } catch (_) {
      rethrow;
    }
    _inFlightReads[key] = future;
    unawaited(future.then<void>((_) {
      if (identical(_inFlightReads[key], future)) _inFlightReads.remove(key);
    }, onError: (_) {
      if (identical(_inFlightReads[key], future)) _inFlightReads.remove(key);
    }));
    return future;
  }

  /// Stable key for one read: account + action + quiz + params with map
  /// keys sorted, so the same params in a different literal order still
  /// meet. Null when the params cannot be encoded — then no dedupe.
  String? _readKey(String action, String? quizId, Map<String, dynamic>? extra) {
    try {
      return '${currentUser?.uid ?? ''}|$action|${quizId ?? ''}|'
          '${jsonEncode(_canonicalParams(extra))}';
    } catch (_) {
      return null;
    }
  }

  static dynamic _canonicalParams(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return <String, dynamic>{
        for (final key in keys) key: _canonicalParams(value[key]),
      };
    }
    if (value is List) {
      return value.map(_canonicalParams).toList(growable: false);
    }
    return value;
  }

  /// Session actions that only read. Anything not named here — every
  /// write, claim, payment, toggle, upload-slot and heartbeat — always
  /// goes to the network, even when an identical call is in flight.
  /// `notification_preferences` is read only without its `write` flag
  /// (checked in [_invokeMobileSession]); `check_answer` and
  /// `coupon_validate` stay off the list on purpose: a verdict is asked
  /// fresh every time, never shared.
  static const Set<String> _readActions = <String>{
    'bootstrap',
    'admin_overview',
    'admin_quiz_key_problems',
    'admin_quiz_audit',
    'admin_queues',
    'admin_essay_queue',
    'admin_essay_detail',
    'admin_payments_queue',
    'admin_store_orders_queue',
    'admin_receipt',
    'admin_reports_queue',
    'admin_platform_settings',
    'notification_preferences',
    'bookmarks_list',
    'notifications_list',
    'notifications_unread',
    'offers_list',
    'offer_detail',
    'public_profile',
    'followers_list',
    'following_list',
    'rewards_summary',
    'reward_ledger',
    'weekly_tasks',
    'vip_weekly_leaderboard',
    'daily_box_status',
    'daily_box_odds',
    'daily_quiz_slot',
    'billing_catalog',
    'membership_status',
    'billing_my_requests',
    'store_my_orders',
    'classrooms_list',
    'classroom_workspace',
    'classroom_messages_list',
    'classroom_quizzes',
    'classroom_assignments',
    'classroom_files',
    'classroom_attendance',
    'classroom_lessons',
    'classroom_challenges',
    'season_active',
    'classroom_grades',
    'classroom_calendar',
    'classroom_analytics',
    'community_feed',
    'community_post_insights',
    'user_blocks_list',
    'dm_threads',
    'dm_messages',
    'dm_unread_count',
    'reward_balance',
    'secret_word_progress',
    'game_progress',
    'mini_game_allowance',
    'store_items',
    'platform_gate',
    'member_search',
    'handle_check',
    'guide_progress',
    'referral_status',
    'motivation_status',
    'season_leaderboard',
    'explore_signals',
    'public_quizzes',
    'quiz_detail',
    'quiz_edit_draft',
    'quiz_review',
    'quiz_takers',
    'question_ratings_mine',
    'error_bank_list',
    'smart_review',
    'verification_badges',
    'cosmo_history',
    'cosmo_conversations',
    'cosmo_search',
    'cosmo_memory_settings_get',
    'cosmo_memory_items',
    'mock_exam_subjects',
    'duel_state',
    'analytics_depth',
    'teacher_quizzes',
    'teacher_quiz_progress',
    'study_hub_get',
  };

  /// How long the catalog / offers / categories reads may answer from
  /// memory. Plans, destinations and offer cards change rarely and a
  /// five-minute-old copy is fine; the advertised coupon is never part
  /// of a cached copy (see [loadBillingCatalog]).
  static const Duration _catalogTtl = Duration(minutes: 5);

  ({String uid, DateTime at, BillingCatalog catalog})? _billingCatalogCache;
  ({String uid, DateTime at, List<OfferModel> offers})? _offersCache;
  ({String uid, DateTime at, List<QuizModel> quizzes})? _categoryQuizzesCache;

  bool _cacheFresh(DateTime at, String uid) => readCacheApplies(
      ownerUid: uid,
      currentUid: _currentUid,
      at: at,
      now: DateTime.now(),
      ttl: _catalogTtl);

  /// Drops every TTL copy. Called on sign-out and after the writes that
  /// can change what a cached read would say (a billing submit or trial
  /// can flip membership at once; a quiz create/edit/delete changes the
  /// categories browse list).
  void _clearReadCaches() {
    _billingCatalogCache = null;
    _offersCache = null;
    _categoryQuizzesCache = null;
  }

  MobileAuthNotice? takePendingAuthNotice() {
    final notice = _pendingAuthNotice;
    _pendingAuthNotice = null;
    return notice;
  }

  Future<AdminOverview> loadAdminOverview() async {
    final payload = await _invokeAdmin('admin_overview',
        failure: 'تعذر تحميل لوحة الإدارة دلوقتي. جرّب تاني.');
    final overview = _asMap(payload['overview']);
    if (overview == null) {
      throw const MobileSessionException('الصلاحية الإدارية مطلوبة.');
    }
    return AdminOverview.fromMap(overview);
  }

  /// The verdict on one committed answer, with the reveal that travels with
  /// it: the right option's position, its text and the explanation for the
  /// question just answered (Youssef, Dec 22 02:40 — a wrong answer has to show
  /// the right one the moment it is marked, without a second load).
  ///
  /// Online the server decides (check_quiz_answer, served from the paper's
  /// cached answer sheet). Offline — or when the check cannot reach the
  /// server — the entered quiz's own pack answers locally, so solving never
  /// waits on a connection. See QuizOfflinePack for the scoped trade-off
  /// Youssef asked for.
  Future<QuizAnswerCheck?> checkAnswer({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async {
    // All answers arrive once, at quiz entry, in the verification pack;
    // every tap is then judged locally and instantly (Youssef, Dec 28:
    // «يجيب كل الاجابات مره واحده علشان مش كل شويه يتحقق و يتأخر»).
    // The server still re-grades the stored attempt authoritatively.
    var local = await _localVerdict(quizId, questionIndex, selectedIndex);
    if (local != null) return local;
    if (!ConnectivityService.instance.isOffline &&
        !quizId.trim().startsWith('daily-')) {
      // Pack not here yet (entry preload still running or it failed):
      // wait for that single fetch, retrying it once, before any
      // per-question server check.
      await _prefetchQuizOfflinePack(quizId.trim());
      local = await _localVerdict(quizId, questionIndex, selectedIndex);
      if (local != null) return local;
    }
    try {
      return await _checkAnswerNow(
        quizId: quizId,
        questionIndex: questionIndex,
        selectedIndex: selectedIndex,
      );
    } on OfflineNetworkException {
      final local = await _localVerdict(quizId, questionIndex, selectedIndex);
      if (local != null) return local;
      rethrow;
    }
  }

  Future<QuizAnswerCheck?> _localVerdict(
      String quizId, int questionIndex, int selectedIndex) async {
    // Daily quizzes are server-only: never judge one from a pack,
    // even if a pack somehow landed on the device.
    if (quizId.trim().toLowerCase().startsWith('daily-')) return null;
    final uid = _currentUid;
    if (uid == null || uid.isEmpty) return null;
    final pack = await QuizOfflinePackStore.instance.load(quizId.trim(), uid);
    if (pack == null) return null;
    final verdict = pack.verdict(questionIndex, selectedIndex);
    if (verdict == null) return null;
    final rows = pack.questions;
    final question = questionIndex >= 0 && questionIndex < rows.length
        ? rows[questionIndex]
        : null;
    final key =
        question == null ? null : QuizOfflinePack.correctIndexOf(question);
    final options = question?['options'];
    return QuizAnswerCheck(
      correct: verdict,
      correctIndex: key,
      correctAnswer: key != null && options is List && key < options.length
          ? options[key].toString()
          : '',
      explanation: (question?['explanation'] ?? '').toString().trim(),
    );
  }

  Future<QuizAnswerCheck?> _checkAnswerNow({
    required String quizId,
    required int questionIndex,
    required int selectedIndex,
  }) async {
    final payload = await _invokeMobileSession(
      action: 'check_answer',
      extra: {
        'quiz_id': quizId.trim(),
        'question_index': questionIndex,
        'selected_index': selectedIndex,
      },
    );
    final check = _asMap(payload['check']);
    // No verdict at all is not a verdict: the screen says it could not check
    // and offers a retry rather than guessing right or wrong.
    if (check == null || check['correct'] is! bool) return null;
    return QuizAnswerCheck.fromMap(check);
  }

  /// Warms the server's answer sheet for a paper the member has just opened,
  /// the site's `prime_quiz_answers` call: the whole key set is read once and
  /// kept on the server, so the first tap is already a cache hit and the next
  /// member to open the same paper finds it ready. The reply carries only the
  /// question count, never an answer, and a warm-up that fails changes nothing
  /// the member can see.
  Future<int?> primeAnswers(String quizId) async {
    final id = quizId.trim();
    if (id.isEmpty) return null;
    try {
      final payload =
          await _invokeMobileSession(action: 'prime_answers', quizId: id);
      final count = payload['question_count'];
      if (count is int) return count;
      return int.tryParse('${count ?? ''}');
    } catch (_) {
      return null;
    }
  }

  /// Objective questions in the bank whose answer key the server could not
  /// resolve. The app shows these as a worklist, because a keyless question is
  /// a human fix, not something the client should guess at.
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
      {int limit = 50}) async {
    final payload = await _invokeAdmin('admin_quiz_key_problems',
        extra: {'limit': limit},
        failure: 'تعذر تحميل الأسئلة الناقصة دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['problems']);
  }

  /// One quiz with the server's own verdict on every question's key.
  Future<Map<String, dynamic>> loadAdminQuizAudit(String quizId) async {
    final payload = await _invokeAdmin('admin_quiz_audit',
        extra: {'quiz_id': quizId.trim()},
        failure: 'تعذر قراءة أسئلة الاختبار دلوقتي. جرّب تاني.');
    final audit = _asMap(payload['audit']);
    if (audit == null) {
      throw const MobileSessionException('تعذر قراءة أسئلة الاختبار.');
    }
    return audit;
  }

  /// Saves an edit through the server function, which re-derives the keys.
  Future<Map<String, dynamic>> adminUpdateQuiz(
      String quizId, Map<String, dynamic> patch) async {
    final payload = await _invokeAdmin('admin_quiz_edit',
        extra: {'quiz_id': quizId.trim(), 'patch': patch},
        failure: 'تعذر حفظ التعديل دلوقتي. جرّب تاني.');
    final quiz = _asMap(payload['quiz']);
    if (quiz == null) throw const MobileSessionException('تعذر حفظ التعديل.');
    return quiz;
  }

  // --- Admin on the phone: queues, approvals, reports, broadcast ---
  //
  // Every action is re-verified as admin on the server from the
  // Firebase token; this client only renders what comes back. Typed
  // error codes are translated here once, like the parity packs.

  Future<Map<String, dynamic>> _invokeAdmin(
    String action, {
    Map<String, dynamic>? extra,
    required String failure,
  }) async {
    // Captured before the request, like the platform gate stamp: an
    // answer that lands after an account switch describes the account
    // that asked, and noteAdminAccess drops it for the new holder.
    final uid = _currentUid ?? '';
    try {
      final payload = await _invokeMobileSession(action: action, extra: extra);
      // The server accepted an admin action: that is a confirmed role
      // answer, and open admin screens may stay.
      noteAdminAccess(uid, true);
      return payload;
    } on MobileSessionException catch (error) {
      // The refusal code rides in error.code, not the Arabic message
      // (see [adminErrorCode]): reading the message alone meant a
      // demotion never closed the open admin screens.
      final code = adminErrorCode(error);
      if (isAdminRefusalCode(code)) {
        // Demoted (or never an admin): every open admin screen closes
        // on this signal instead of keeping its loaded rows actionable.
        noteAdminAccess(uid, false);
      }
      throw MobileSessionException(
          switch (code) {
            'admin_required' ||
            'forbidden' =>
              'الصلاحية الإدارية مطلوبة. الحساب ده مش مشرف على المنصة.',
            'not_available' =>
              'القسم ده لسه بيتفعّل على السيرفر. جرّب تاني بعد شوية، أو كمّل من الموقع.',
            'validation' => 'البيانات اللي اتبعتت مش صحيحة. راجعها وجرّب تاني.',
            'not_found' =>
              'اللي بتدوّر عليه مش موجود، يمكن اتحذف أو اتراجع خلاص.',
            'already_reviewed' =>
              'ده اتراجع قبل كده، فمش هيتعالج مرتين. حدّث القائمة وشوف اللي باقي.',
            'trial_cannot_replace_paid' =>
              'العضو ده عنده اشتراك مدفوع شغال، والتجربة مش هتحل محله. ارفض الطلب.',
            'trial_already_used' =>
              'العضو ده استخدم تجربة مجانية قبل كده. ارفض الطلب.',
            'receipt_too_large' =>
              'صورة الإيصال كبيرة زيادة على العرض في التطبيق. شوفها من الموقع.',
            'rate_limited' => 'طلبات كتير في وقت قصير. استنى شوية وجرّب تاني.',
            'conflict' => failure,
            // A bare snake_case token is a server code, not a sentence for
            // the member; an Arabic sentence the server wrote passes as-is.
            _ => RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(error.message.trim())
                ? failure
                : error.message,
          },
          transient: error.transient,
          code: error.code);
    }
  }

  /// The four waiting counters for the overview entry cards.
  Future<AdminQueueCounts> loadAdminQueues() async {
    final payload = await _invokeAdmin('admin_queues',
        failure: 'تعذر تحميل عدّادات قوائم الانتظار دلوقتي.');
    return AdminQueueCounts.fromMap(_asMap(payload['queues']) ?? const {});
  }

  Future<List<AdminEssayAttempt>> loadAdminEssayQueue({int limit = 30}) async {
    final payload = await _invokeAdmin('admin_essay_queue',
        extra: {'limit': limit},
        failure: 'تعذر تحميل قائمة التصحيح المقالي دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['attempts'])
        .map(AdminEssayAttempt.fromMap)
        .where((attempt) => attempt.completionId.isNotEmpty)
        .toList(growable: false);
  }

  Future<AdminEssayDetail> loadAdminEssayDetail(
      String completionId, bool isGuest) async {
    final payload = await _invokeAdmin('admin_essay_detail',
        extra: {'completion_id': completionId.trim(), 'is_guest': isGuest},
        failure: 'تعذر فتح المحاولة دي دلوقتي. جرّب تاني.');
    final attempt = _asMap(payload['attempt']);
    if (attempt == null) {
      throw const MobileSessionException(
          'المحاولة دي مش موجودة، يمكن اتراجعت خلاص.');
    }
    return AdminEssayDetail.fromMap(attempt);
  }

  /// Awards the final total through the grade RPC wrapper; the server
  /// refuses a second grading of the same attempt.
  Future<void> gradeAdminEssay({
    required String completionId,
    required bool isGuest,
    required int awardedScore,
    String feedback = '',
  }) async {
    await _invokeAdmin('admin_essay_grade',
        extra: {
          'completion_id': completionId.trim(),
          'is_guest': isGuest,
          'awarded_score': awardedScore,
          'feedback': feedback.trim(),
        },
        failure: 'تعذر رصد الدرجة دلوقتي. جرّب تاني.');
  }

  Future<List<AdminPaymentRequest>> loadAdminPaymentsQueue(
      {int limit = 30}) async {
    final payload = await _invokeAdmin('admin_payments_queue',
        extra: {'limit': limit},
        failure: 'تعذر تحميل طلبات الدفع المعلّقة دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['requests'])
        .map(AdminPaymentRequest.fromMap)
        .where((request) => request.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> approveAdminPayment(String requestId) async {
    await _invokeAdmin('admin_payment_approve',
        extra: {'request_id': requestId.trim()},
        failure: 'تعذر قبول الطلب دلوقتي. جرّب تاني.');
  }

  Future<void> rejectAdminPayment(String requestId, String reason) async {
    await _invokeAdmin('admin_payment_reject',
        extra: {'request_id': requestId.trim(), 'reason': reason.trim()},
        failure: 'تعذر رفض الطلب دلوقتي. جرّب تاني.');
  }

  Future<List<AdminStoreOrder>> loadAdminStoreOrdersQueue(
      {int limit = 30}) async {
    final payload = await _invokeAdmin('admin_store_orders_queue',
        extra: {'limit': limit},
        failure: 'تعذر تحميل طلبات المتجر المعلّقة دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['orders'])
        .map(AdminStoreOrder.fromMap)
        .where((order) => order.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Returns points added on approval, when the server reports them.
  Future<int?> reviewAdminStoreOrder({
    required String orderId,
    required bool approve,
    String note = '',
  }) async {
    final payload = await _invokeAdmin('admin_store_order_review',
        extra: {
          'order_id': orderId.trim(),
          'status': approve ? 'approved' : 'rejected',
          'note': note.trim(),
        },
        failure: 'تعذر مراجعة طلب المتجر دلوقتي. جرّب تاني.');
    final points = payload['points_added'];
    return points is num ? points.round() : null;
  }

  /// One receipt (data URL or https URL), fetched only on open.
  /// [kind] is 'premium' or 'store'.
  Future<String> loadAdminReceipt(String kind, String id) async {
    final payload = await _invokeAdmin('admin_receipt',
        extra: {'kind': kind, 'id': id.trim()},
        failure: 'تعذر تحميل صورة الإيصال دلوقتي. جرّب تاني.');
    final receipt = (payload['receipt'] ?? '').toString().trim();
    if (receipt.isEmpty) {
      throw const MobileSessionException('مفيش صورة إيصال مرفقة بالطلب ده.');
    }
    return receipt;
  }

  Future<List<AdminContentReport>> loadAdminReportsQueue(
      {int limit = 30}) async {
    final payload = await _invokeAdmin('admin_reports_queue',
        extra: {'limit': limit},
        failure: 'تعذر تحميل بلاغات المحتوى دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['reports'])
        .map(AdminContentReport.fromMap)
        .where((report) => report.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Closes a report, optionally deleting the reported post/message
  /// in the same server transaction. Returns whether content was
  /// actually deleted.
  Future<bool> resolveAdminReport({
    required String reportId,
    required bool reviewed,
    required bool deleteTarget,
    String note = '',
  }) async {
    final payload = await _invokeAdmin('admin_report_resolve',
        extra: {
          'report_id': reportId.trim(),
          'resolution': reviewed ? 'reviewed' : 'dismissed',
          'delete_target': deleteTarget,
          'note': note.trim(),
        },
        failure: 'تعذر حسم البلاغ دلوقتي. جرّب تاني.');
    return payload['target_deleted'] == true;
  }

  /// Broadcasts to every member except the sender — the web RPC's
  /// exact contract, no narrower target exists. Returns recipients.
  Future<int> broadcastAdminNotification({
    required String title,
    required String body,
  }) async {
    final payload = await _invokeAdmin('admin_broadcast',
        extra: {'title': title.trim(), 'body': body.trim()},
        failure: 'تعذر إرسال الإشعار العام دلوقتي. جرّب تاني.');
    final recipients = payload['recipients'];
    return recipients is num ? recipients.round() : 0;
  }

  Future<AdminPlatformSettings> loadAdminPlatformSettings() async {
    final payload = await _invokeAdmin('admin_platform_settings',
        failure: 'تعذر تحميل إعدادات المنصة دلوقتي. جرّب تاني.');
    return AdminPlatformSettings.fromMap(
        _asMap(payload['settings']) ?? const {});
  }

  /// Flips maintenance mode only; the registration gate is preserved
  /// server-side exactly as the web left it.
  Future<AdminPlatformSettings> setAdminMaintenance(bool enabled) async {
    final payload = await _invokeAdmin('admin_maintenance_set',
        extra: {'maintenance_mode': enabled},
        failure: 'تعذر تبديل وضع الصيانة دلوقتي. جرّب تاني.');
    return AdminPlatformSettings.fromMap(
        _asMap(payload['settings']) ?? const {});
  }

  Future<NotificationPreferences> loadNotificationPreferences() async {
    final payload =
        await _invokeMobileSession(action: 'notification_preferences');
    final preferences = _asMap(payload['preferences']);
    return NotificationPreferences.fromMap(preferences ?? const {});
  }

  /// Saved quizzes and their ids, newest first — the web's `bookmarks`
  /// table through the session function, scoped to this account there.
  Future<BookmarksResult> loadBookmarks() async {
    final payload = await _invokeMobileSession(action: 'bookmarks_list');
    return BookmarksResult.fromPayload(payload);
  }

  Future<void> addBookmark(String quizId) => _sendOrQueue(
        'bookmark_add',
        {'quiz_id': quizId.trim()},
        () => _addBookmarkNow(quizId),
        dedupeKey: 'bookmark_${quizId.trim()}',
      );

  Future<void> _addBookmarkNow(String quizId, {String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    await _invokeMobileSession(
        action: 'bookmark_add', extra: {'quiz_id': quizId.trim()});
  }

  Future<void> removeBookmark(String quizId) => _sendOrQueue(
        'bookmark_remove',
        {'quiz_id': quizId.trim()},
        () => _removeBookmarkNow(quizId),
        dedupeKey: 'bookmark_${quizId.trim()}',
      );

  Future<void> _removeBookmarkNow(String quizId, {String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    await _invokeMobileSession(
        action: 'bookmark_remove', extra: {'quiz_id': quizId.trim()});
  }

  /// The inbox: newest rows plus the unread total the badge shows. The
  /// server keeps admin-only rows away from non-admins, as the web does.
  Future<NotificationsResult> loadNotifications(
      {int limit = 50, int offset = 0}) async {
    final uid = _currentUid;
    final payload = await _invokeMobileSession(
        action: 'notifications_list',
        extra: {'limit': limit, 'offset': offset});
    final result = NotificationsResult.fromPayload(payload);
    // Remember the newest row actually shown, for the mark-all
    // cutoff. Only the first page describes "newest seen"; a later
    // page must not move the cutoff backwards, and a load that
    // landed after an account switch describes the old account.
    if (offset == 0 && uid != null && uid.isNotEmpty && _currentUid == uid) {
      AppNotification? newest;
      for (final item in result.items) {
        if (newest == null ||
            (item.createdAt != null &&
                (newest.createdAt == null ||
                    item.createdAt!.isAfter(newest.createdAt!)))) {
          newest = item;
        }
      }
      if (newest != null) {
        _newestSeenNotification = (
          uid: uid,
          id: newest.id,
          createdAt: newest.createdAt?.toUtc().toIso8601String() ?? '',
        );
      }
    }
    return result;
  }

  /// Just the unread total, for the drawer and header badge.
  Future<int> loadUnreadNotificationCount() async {
    final payload = await _invokeMobileSession(action: 'notifications_unread');
    final raw = payload['unread_count'];
    final count = raw is num ? raw.round() : int.tryParse('${raw ?? ''}') ?? 0;
    return count < 0 ? 0 : count;
  }

  Future<void> markNotificationRead(String notificationId) => _sendOrQueue(
        'notification_read',
        {'notification_id': notificationId.trim()},
        () => _markNotificationReadNow(notificationId),
        dedupeKey: 'notification_read_${notificationId.trim()}',
      );

  Future<void> _markNotificationReadNow(String notificationId,
      {String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    await _invokeMobileSession(
        action: 'notification_mark_read',
        extra: {'notification_id': notificationId.trim()});
  }

  Future<void> markAllNotificationsRead() {
    // Capture the cutoff at tap time, not flush time: everything
    // the member had seen, nothing that arrives afterwards.
    final seen = _newestSeenNotification;
    final cutoff = (seen != null && seen.uid == _currentUid)
        ? <String, dynamic>{
            'read_up_to_id': seen.id,
            if (seen.createdAt.isNotEmpty)
              'read_up_to_created_at': seen.createdAt,
          }
        : <String, dynamic>{
            // Nothing loaded yet: the tap itself is the cutoff.
            'read_up_to_created_at': DateTime.now().toUtc().toIso8601String(),
          };
    return _sendOrQueue(
      'notification_read_all',
      cutoff,
      () => _markAllNotificationsReadNow(
        readUpToId: cutoff['read_up_to_id']?.toString(),
        readUpToCreatedAt: cutoff['read_up_to_created_at']?.toString(),
      ),
      dedupeKey: 'notification_read_all',
    );
  }

  Future<void> _markAllNotificationsReadNow(
      {String? readUpToId,
      String? readUpToCreatedAt,
      String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    await _invokeMobileSession(action: 'notifications_mark_all', extra: {
      if (readUpToId != null && readUpToId.isNotEmpty)
        'read_up_to_id': readUpToId,
      if (readUpToCreatedAt != null && readUpToCreatedAt.isNotEmpty)
        'read_up_to_created_at': readUpToCreatedAt,
    });
  }

  /// A real delete on the server (the web's dismiss_own_notification
  /// guarantee, own-row scoped), not a read flag that comes back on reload.
  Future<void> dismissNotification(String notificationId) => _sendOrQueue(
        'notification_dismiss',
        {'notification_id': notificationId.trim()},
        () => _dismissNotificationNow(notificationId),
        dedupeKey: 'notification_dismiss_${notificationId.trim()}',
      );

  Future<void> _dismissNotificationNow(String notificationId,
      {String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    await _invokeMobileSession(
        action: 'notification_dismiss',
        extra: {'notification_id': notificationId.trim()});
  }

  // --- Parity Pack 2: offers, public profile, rewards depth, daily quiz ---
  //
  // The session function answers these with typed error codes; they are
  // translated to Arabic here, once, so no screen ever prints a code.
  // `not_available` means the retention migration is not applied on the
  // server yet — sections hide, destinations say so honestly.

  Future<Map<String, dynamic>> _invokeParity(
    String action, {
    Map<String, dynamic>? extra,
    required String failure,
  }) async {
    try {
      return await _invokeMobileSession(action: action, extra: extra);
    } on OfflineNetworkException {
      // No server answer at all: callers that queue (the «مذاكرتي»
      // completion ticks) must see the offline type, not a refusal.
      rethrow;
    } on MobileSessionException catch (error) {
      throw MobileSessionException(
          switch (error.code ?? error.message) {
            'not_available' =>
              'القسم ده لسه بيتفعّل على السيرفر. جرّب تاني بعد شوية.',
            'validation' => 'البيانات اللي اتبعتت مش صحيحة. راجعها وجرّب تاني.',
            'not_found' => 'اللي بتدوّر عليه مش موجود، يمكن اتحذف أو اتغيّر.',
            'forbidden' => 'العضو ده مخفي القسم ده عن الزوار.',
            'conflict' => failure,
            'rate_limited' => 'طلبات كتير في وقت قصير. استنى دقيقة وجرّب تاني.',
            'plan_unavailable' =>
              'الباقة دي مش متاحة دلوقتي. حدّث الصفحة وشوف الباقات المتاحة.',
            'coupon_not_found' ||
            'coupon_inactive' ||
            'coupon_expired' ||
            'coupon_used_up' ||
            'coupon_not_for_plan' ||
            'coupon_already_used' =>
              couponReasonLabel(error.code ?? error.message),
            'too_many_pending' =>
              'عندك طلبات لسه قيد المراجعة. استنى نتيجتها الأول وبعدين ابعت طلب جديد.',
            'trial_unavailable' =>
              'العرض التجريبي مش متاح لحسابك دلوقتي: يا عندك اشتراك مدفوع شغال، يا استخدمت تجربة قبل كده، يا العرض وقف.',
            'payment_unavailable' =>
              'وجهات التحويل لسه مش مفعّلة في التطبيق. كمّل الطلب على الموقع دلوقتي.',
            'receipt_required' =>
              'لازم ترفق صورة إيصال التحويل (أو رقم العملية في المتجر) عشان الطلب يتراجع.',
            'receipt_too_large' =>
              'صورة الإيصال كبيرة زيادة. اختر صورة أصغر أو قصّها وجرّب تاني.',
            'classroom_not_found' =>
              'الفصل ده مش موجود، يمكن اتحذف. راجع الكود وجرّب تاني.',
            'classroom_forbidden' =>
              'مش مسموح لك تعمل كده في الفصل ده. دي صلاحية المعلم أو الأعضاء بس.',
            'classroom_code_invalid' =>
              'كود الفصل مش صحيح. راجعه من المعلم وجرّب تاني.',
            'classroom_limit' =>
              'وصلت لحد الفصول المسموح لحسابك. احذف فصل قديم أو استنى لبكرة.',
            'classroom_messages_closed' =>
              'المعلم قافل رسائل الطلاب في الفصل ده دلوقتي.',
            'classroom_media_closed' =>
              'المعلم قافل مشاركة الملفات على الطلاب في الفصل ده دلوقتي.',
            'already_claimed' => 'المكافأة دي اتستلمت قبل كده.',
            'challenge_incomplete' =>
              'التحدي لسه ماكتملش. كمّلوا حل اختبارات الفصل الأول.',
            'season_inactive' => 'الموسم ده مش شغال دلوقتي.',
            'season_requirement' =>
              'لسه ماكملتش عدد الاختبارات المطلوب لمكافأة الموسم.',
            'blocked' =>
              'مش هينفع تكمل مع العضو ده لأن فيه حظر بينكم. شيل الحظر من قائمة المحظورين لو عايز ترجع تتواصل.',
            'suspended' =>
              'حسابك موقوف مؤقتًا من النشر والرسائل. تواصل مع الدعم لو شايف إن ده غلط.',
            'edit_window_expired' =>
              'عدّت دقيقتين على النشر، فالتعديل والحذف اتقفلوا زي الموقع بالظبط.',
            'already_reported' =>
              'بلغت عن ده قبل كده، والبلاغ وصل للإدارة ولسه قيد المراجعة.',
            'conversation_not_found' =>
              'المحادثة دي مش موجودة، يمكن اتحذفت. حدّث القائمة وجرّب تاني.',
            'mock_pool_empty' =>
              'لسه مفيش أسئلة عامة كفاية في المادة دي عشان نعمل امتحان. جرّب مادة تانية.',
            'mock_already_scored' =>
              'الامتحان ده اتسلّم واتصحح قبل كده. ابدأ امتحانًا جديدًا.',
            'mock_expired' =>
              'وقت الامتحان ده خلص من زمان. ابدأ امتحانًا جديدًا.',
            'duel_not_found' =>
              'كود التحدي مش صحيح. راجعه من صاحبك وجرّب تاني.',
            'duel_unavailable' =>
              'التحدي ده مش متاح دلوقتي: يا حد دخل قبلك، يا وقته خلص. اطلب كودًا جديدًا.',
            'duel_limit' => 'وصلت لحد التحديات اليومي (٣ في اليوم). جرّب بكرة.',
            'duel_self_join' =>
              'ده التحدي بتاعك أنت. ابعت الكود لصاحبك عشان يدخل قصادك.',
            'duel_not_participant' => 'أنت مش طرف في التحدي ده.',
            'duel_not_active' =>
              'التحدي ده مش شغال دلوقتي، يمكن خلص أو وقته انتهى.',
            'duel_sequence' =>
              'الإجابة دي اتسجلت أو جه دور سؤال تاني. حدّث التحدي وكمل.',
            'teacher_forbidden' =>
              'تقدم الطلاب بيظهر لصاحب الاختبار أو معلم الفصل بس.',
            'handle_taken' => 'المعرف ده محجوز لعضو تاني. جرّب معرفًا مختلفًا.',
            'handle_invalid' =>
              'المعرف لازم يكون من ٣ لـ ٢٤ حرفًا إنجليزيًا صغيرًا أو رقمًا أو _.',
            'referral_self' =>
              'مش هينفع تحيل نفسك. ابعت كودك لصاحبك هو اللي يدخّله.',
            'referral_already' =>
              'سجّلت قبل كده مين دعاك، والإحالة بتتسجل مرة واحدة بس.',
            'referral_cap' =>
              'العضو ده وصل لحد الإحالات الشهر ده (٥). جرّب أول الشهر الجاي.',
            'referral_not_found' =>
              'الكود ده مش معروف. راجعه من صاحبك وجرّب تاني.',
            'season_full' => 'الموسم اكتمل عدد أعضائه. استنى الموسم الجاي.',
            // «مذاكرتي» plan caps: the screen re-words these with the exact
            // numbers from the hub payload (studyHubErrorMessage); this is
            // the honest line when it cannot.
            'study_subject_limit' =>
              'وصلت لحد مواد الشهر في باقتك. رقّي باقتك عشان تضيف مواد أكتر، أو أرشف مادة خلصتها.',
            'study_material_limit' =>
              'وصلت لحد المحاضرات والسكاشن داخل المادة في باقتك. رقّي باقتك أو امسح عنصر قديم.',
            'study_explanation_limit' =>
              'وصلت لحد الشروحات المحفوظة داخل المادة في باقتك. رقّي باقتك أو امسح شرح قديم.',
            'study_subject_over_plan' =>
              'المادة دي برّه حد باقتك الحالية، فهي للقراءة بس دلوقتي. رقّي باقتك عشان ترجع تضيف فيها.',
            'study_quiz_limit' =>
              'وصلت لحد الاختبارات المرتبطة في باقتك. رقّي باقتك أو فك ارتباط اختبار قديم.',
            _ => error.message,
          },
          transient: error.transient,
          code: error.code);
    }
  }

  /// Published offers, in the admin's order. The list never carries a
  /// coupon code; [loadOffer] by slug does — which is why this list may
  /// answer from a five-minute memory copy while the detail never does.
  /// Pull-to-refresh passes [forceRefresh] so a deliberate refresh is
  /// always live.
  Future<List<OfferModel>> loadOffers({bool forceRefresh = false}) async {
    final cached = _offersCache;
    if (!forceRefresh && cached != null && _cacheFresh(cached.at, cached.uid)) {
      return cached.offers;
    }
    // Whose read this is, captured before the await: stamping the cache
    // with whoever is signed in afterwards poisons the next account.
    final ownerUid = currentUser?.uid ?? '';
    final payload = await _invokeParity('offers_list',
        failure: 'تعذر تحميل العروض دلوقتي. جرّب تاني.');
    final offers = _asListOfMaps(payload['offers'])
        .map(OfferModel.fromMap)
        .where((offer) => offer.slug.isNotEmpty)
        .toList(growable: false);
    if (ownerUid.isNotEmpty && (currentUser?.uid ?? '') == ownerUid) {
      _offersCache = (uid: ownerUid, at: DateTime.now(), offers: offers);
    }
    return offers;
  }

  /// One offer by its shareable slug, coupon code included when the
  /// linked coupon is active.
  Future<OfferModel> loadOffer(String slug) async {
    final payload = await _invokeParity('offer_detail',
        extra: {'slug': slug.trim()},
        failure: 'تعذر تحميل العرض دلوقتي. جرّب تاني.');
    final offer = _asMap(payload['offer']);
    if (offer == null) {
      throw const MobileSessionException(
          'العرض ده مش موجود، يمكن خلص أو اتحذف.');
    }
    return OfferModel.fromMap(offer);
  }

  /// Another member's public profile by uid or @handle, composed
  /// server-side with stats, badges, recent quizzes and follow state.
  Future<PublicProfile> loadPublicProfile(String userId) async {
    final payload = await _invokeParity('public_profile',
        extra: {'user_id': userId.trim()},
        failure: 'تعذر تحميل ملف العضو دلوقتي. جرّب تاني.');
    final profile = PublicProfile.fromPayload(payload);
    if (profile.uid.isEmpty) {
      throw const MobileSessionException('ملف العضو ده مش موجود.');
    }
    return profile;
  }

  /// Follow or unfollow; returns the server's new state and count.
  Future<({bool isFollowing, int followersCount})> toggleFollow(
      String userId) async {
    final payload = await _invokeParity('follow_toggle',
        extra: {'user_id': userId.trim()},
        failure: 'تعذر تحديث المتابعة دلوقتي. جرّب تاني.');
    final count = payload['followers_count'];
    return (
      isFollowing: payload['is_following'] == true,
      followersCount: count is num ? count.round() : 0,
    );
  }

  Future<List<FollowUser>> loadFollowers(String userId) =>
      _loadFollowList('followers_list', userId);

  Future<List<FollowUser>> loadFollowing(String userId) =>
      _loadFollowList('following_list', userId);

  Future<List<FollowUser>> _loadFollowList(String action, String userId) async {
    final payload = await _invokeParity(action,
        extra: {'user_id': userId.trim(), 'limit': 60},
        failure: 'تعذر تحميل القائمة دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['users'])
        .map(FollowUser.fromMap)
        .where((user) => user.uid.isNotEmpty)
        .toList(growable: false);
  }

  /// Balances, level/VIP rails, badges, recent ledger and today's
  /// challenges in one read; sections fail soft server-side.
  Future<RewardsSummary> loadRewardsSummary() async {
    final payload = await _invokeParity('rewards_summary',
        failure: 'تعذر تحميل ملخص المكافآت دلوقتي. جرّب تاني.');
    return RewardsSummary.fromPayload(payload);
  }

  Future<RewardLedgerPage> loadRewardLedger(
      {int offset = 0, int limit = 20}) async {
    final payload = await _invokeParity('reward_ledger',
        extra: {'offset': offset, 'limit': limit},
        failure: 'تعذر تحميل سجل النقاط دلوقتي. جرّب تاني.');
    return RewardLedgerPage.fromPayload(payload);
  }

  /// Claims a finished daily challenge. Already-claimed and not-complete
  /// come back as states in the result, not errors.
  Future<ClaimResult> claimDailyChallenge(String challengeId) async {
    final payload = await _invokeParity('daily_challenges_claim',
        extra: {'challenge_id': challengeId.trim()},
        failure: 'تعذر استلام مكافأة التحدي دلوقتي. جرّب تاني.');
    return ClaimResult.fromMap(_asMap(payload['claim']) ?? const {});
  }

  Future<List<WeeklyTask>> loadWeeklyTasks() async {
    final payload = await _invokeParity('weekly_tasks',
        failure: 'تعذر تحميل مهام الأسبوع دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['tasks'])
        .map(WeeklyTask.fromMap)
        .where((task) => task.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<ClaimResult> claimWeeklyTask(String taskId) async {
    final payload = await _invokeParity('weekly_task_claim',
        extra: {'task_id': taskId.trim()},
        failure: 'تعذر استلام مكافأة المهمة دلوقتي. جرّب تاني.');
    return ClaimResult.fromMap(_asMap(payload['claim']) ?? const {});
  }

  Future<List<VipWeeklyEntry>> loadVipWeeklyLeaderboard() async {
    final payload = await _invokeParity('vip_weekly_leaderboard',
        failure: 'تعذر تحميل لوحة الأسبوع دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['entries'])
        .map(VipWeeklyEntry.fromMap)
        .where((entry) => entry.userId.isNotEmpty)
        .toList(growable: false);
  }

  Future<DailyBoxStatus> loadDailyBoxStatus() async {
    final payload = await _invokeParity('daily_box_status',
        failure: 'تعذر تحميل حالة صندوق اليوم دلوقتي. جرّب تاني.');
    return DailyBoxStatus.fromMap(_asMap(payload['status']) ?? const {});
  }

  Future<DailyBoxOdds> loadDailyBoxOdds() async {
    final payload = await _invokeParity('daily_box_odds',
        failure: 'تعذر تحميل احتمالات الصندوق دلوقتي. جرّب تاني.');
    return DailyBoxOdds.fromMap(_asMap(payload['odds']) ?? const {});
  }

  /// Opens today's box. The draw is the database's; a second open the
  /// same Cairo day returns claimed false.
  Future<DailyBoxClaim> claimDailyBox() async {
    final payload = await _invokeParity('daily_box_claim',
        extra: {'client_request_id': newQuizAttemptKey()},
        failure: 'تعذر فتح صندوق اليوم دلوقتي. جرّب تاني.');
    return DailyBoxClaim.fromMap(_asMap(payload['claim']) ?? const {});
  }

  /// The member's daily-quiz slot: open quiz, answered cooldown, or
  /// empty on a first visit. Tier is derived server-side.
  Future<DailyQuizSlot> loadDailyQuizSlot() async {
    final payload = await _invokeParity('daily_quiz_slot',
        failure: 'تعذر تحميل التحدي اليومي دلوقتي. جرّب تاني.');
    return DailyQuizSlot.fromPayload(payload);
  }

  /// Claim + finalize in one server call. A refused claim returns the
  /// slot as it stands (answered or already open), not an error.
  Future<DailyQuizSlot> refreshDailyQuiz() async {
    final payload = await _invokeParity('daily_quiz_refresh',
        extra: {'lang': 'ar'},
        failure: 'تعذر تجهيز التحدي اليومي دلوقتي. جرّب تاني.');
    return DailyQuizSlot.fromPayload(payload);
  }

  /// Submits the daily quiz by answer indices. The solve screen reaches
  /// the same server submit through submit_attempt; this is the direct
  /// door. Idempotent in the database: a repeat returns the stored
  /// completion with no new points.
  Future<Map<String, dynamic>> submitDailyQuiz({
    required String quizId,
    required List<int?> answers,
  }) async {
    final payload = await _invokeParity('daily_quiz_submit',
        extra: {
          'quiz_id': quizId.trim(),
          'answers': answers,
          'client_request_id': newQuizAttemptKey(),
        },
        failure: 'تعذر حفظ نتيجة التحدي اليومي دلوقتي. جرّب تاني.');
    final result = _asMap(payload['result']);
    if (result == null) {
      throw const MobileSessionException(
          'تعذر حفظ نتيجة التحدي اليومي دلوقتي. جرّب تاني.');
    }
    return result;
  }

  // --- Parity Pack 1: billing, coupons, store cash orders ---
  //
  // Prices, destinations and discounts are the server's; these methods
  // send ids and codes only. A receipt travels as the base64 data-URL
  // the admin UI already renders, compressed on the phone first.

  /// Plans, destinations, trials, membership and the advertised coupon
  /// in one read. Sections fail soft server-side.
  ///
  /// The plans/destinations half may answer from a five-minute memory
  /// copy, but the advertised coupon is never cached: the stored copy
  /// carries no coupon, so a cached answer simply has none to show.
  /// Whoever needs the coupon itself (the home strip) passes
  /// [forceRefresh] and always reads it live from the server; the same
  /// flag is what pull-to-refresh and the after-submit reload use.
  Future<BillingCatalog> loadBillingCatalog({bool forceRefresh = false}) async {
    final cached = _billingCatalogCache;
    if (!forceRefresh && cached != null && _cacheFresh(cached.at, cached.uid)) {
      return cached.catalog;
    }
    final ownerUid = currentUser?.uid ?? '';
    final payload = await _invokeParity('billing_catalog',
        failure: 'تعذر تحميل الاشتراكات دلوقتي. جرّب تاني.');
    final catalog = BillingCatalog.fromPayload(payload);
    if (ownerUid.isNotEmpty && (currentUser?.uid ?? '') == ownerUid) {
      _billingCatalogCache = (
        uid: ownerUid,
        at: DateTime.now(),
        catalog: catalog.withoutActiveCoupon,
      );
    }
    return catalog;
  }

  Future<MembershipStatus?> loadMembershipStatus() async {
    final payload = await _invokeParity('membership_status',
        failure: 'تعذر تحميل حالة اشتراكك دلوقتي. جرّب تاني.');
    final membership = _asMap(payload['membership']);
    return membership == null ? null : MembershipStatus.fromMap(membership);
  }

  /// Discount preview for one plan. An invalid code is a verdict with an
  /// Arabic reason, not a thrown error.
  Future<CouponVerdict> validateCoupon({
    required String code,
    required String planId,
  }) async {
    final payload = await _invokeParity('coupon_validate',
        extra: {'code': code.trim(), 'plan_id': planId.trim()},
        failure: 'تعذر التحقق من الكوبون دلوقتي. جرّب تاني.');
    return CouponVerdict.fromMap(payload);
  }

  /// Manual payment request, or instant activation when the coupon is
  /// 100%. [clientRequestId] is the caller's idempotency key: a retry of
  /// the same submit returns the stored request instead of a second one.
  Future<BillingSubmitResult> submitBillingRequest({
    required String planId,
    required String paymentMethod,
    String? couponCode,
    String? receiptBase64,
    required String clientRequestId,
  }) async {
    final payload = await _invokeParity('billing_submit_request',
        extra: {
          'plan_id': planId.trim(),
          'payment_method': paymentMethod,
          if (couponCode != null && couponCode.trim().isNotEmpty)
            'coupon_code': couponCode.trim(),
          if (receiptBase64 != null && receiptBase64.isNotEmpty)
            'receipt_base64': receiptBase64,
          'client_request_id': clientRequestId,
        },
        failure: 'تعذر إرسال طلب الاشتراك دلوقتي. جرّب تاني.');
    // A 100% coupon activates at once; the next catalog read must not
    // answer with the membership from before the submit.
    _billingCatalogCache = null;
    return BillingSubmitResult.fromMap(payload);
  }

  Future<BillingSubmitResult> requestTrial({
    required int durationDays,
    required String clientRequestId,
  }) async {
    final payload = await _invokeParity('billing_request_trial',
        extra: {
          'duration_days': durationDays,
          'client_request_id': clientRequestId,
        },
        failure: 'تعذر إرسال طلب التجربة دلوقتي. جرّب تاني.');
    _billingCatalogCache = null;
    return BillingSubmitResult.fromMap(payload);
  }

  Future<List<BillingRequest>> loadMyBillingRequests(
      {int limit = 20, int offset = 0}) async {
    final payload = await _invokeParity('billing_my_requests',
        extra: {'limit': limit, 'offset': offset},
        failure: 'تعذر تحميل طلباتك دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['requests'])
        .map(BillingRequest.fromMap)
        .where((request) => request.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Points-bundle cash order: reference and/or receipt, reviewed by the
  /// admin exactly like a web order. Amount and points are the server's.
  Future<StoreCashOrder> createStoreCashOrder({
    required String itemId,
    required String paymentMethod,
    String? paymentReference,
    String? receiptBase64,
    required String clientRequestId,
  }) async {
    final payload = await _invokeParity('store_cash_order',
        extra: {
          'item_id': itemId.trim(),
          'payment_method': paymentMethod,
          if (paymentReference != null && paymentReference.trim().isNotEmpty)
            'payment_reference': paymentReference.trim(),
          if (receiptBase64 != null && receiptBase64.isNotEmpty)
            'receipt_base64': receiptBase64,
          'client_request_id': clientRequestId,
        },
        failure: 'تعذر إرسال طلب الشراء دلوقتي. جرّب تاني.');
    // String-number-safe: a numeric string from the edge/PostgREST
    // must not read as zero (the sheet compares amountEgp to the
    // quoted price and would warn about a difference that is not).
    double amountOf(dynamic value) => value is num
        ? value.toDouble()
        : double.tryParse('${value ?? ''}'.trim()) ?? 0;
    final status = '${payload['status'] ?? ''}'.trim();
    return StoreCashOrder(
      id: '${payload['order_id'] ?? ''}'.trim(),
      itemId: itemId.trim(),
      amountPoints: amountOf(payload['reward_points']).floor(),
      amountEgp: amountOf(payload['amount_egp']),
      paymentMethod: paymentMethod,
      status: status.isEmpty ? 'pending' : status,
    );
  }

  Future<List<StoreCashOrder>> loadMyStoreOrders(
      {int limit = 20, int offset = 0}) async {
    final payload = await _invokeParity('store_my_orders',
        extra: {'limit': limit, 'offset': offset},
        failure: 'تعذر تحميل طلبات المتجر دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['orders'])
        .map(StoreCashOrder.fromMap)
        .where((order) => order.id.isNotEmpty)
        .toList(growable: false);
  }

  // --- Parity Pack 3: classrooms core ---
  //
  // Membership and roles are checked server-side on every action; the
  // app sends ids and the encrypted message body only. Message
  // plaintext never reaches this layer — the discussion screen seals
  // and opens it on the device (classroom_crypto.dart).

  /// «فصولي»: the classrooms the member created or joined, with their
  /// role and member count in each.
  Future<List<ClassroomSummary>> loadClassrooms() async {
    final payload = await _invokeParity('classrooms_list',
        failure: 'تعذر تحميل فصولك دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['classrooms'])
        .map(ClassroomSummary.fromMap)
        .where((classroom) => classroom.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Creates a classroom by name — the web's only create field. The
  /// join code is generated server-side.
  Future<ClassroomSummary> createClassroom(String name) async {
    final payload = await _invokeParity('classroom_create',
        extra: {'name': name.trim()},
        failure: 'تعذر إنشاء الفصل دلوقتي. جرّب تاني.');
    final classroom = _asMap(payload['classroom']);
    if (classroom == null) {
      throw const MobileSessionException('تعذر إنشاء الفصل دلوقتي. جرّب تاني.');
    }
    return ClassroomSummary.fromMap(classroom);
  }

  /// Joins by the shared code (typed, pasted or from a `#/join/<code>`
  /// link). Joining a classroom you are already in returns it as-is.
  Future<ClassroomSummary> joinClassroom(String code) async {
    final payload = await _invokeParity('classroom_join',
        extra: {'code': code.trim().toUpperCase()},
        failure: 'تعذر الانضمام للفصل دلوقتي. راجع الكود وجرّب تاني.');
    final classroom = _asMap(payload['classroom']);
    if (classroom == null) {
      throw const MobileSessionException(
          'تعذر الانضمام للفصل دلوقتي. راجع الكود وجرّب تاني.');
    }
    return ClassroomSummary.fromMap(classroom);
  }

  /// Leaves a joined classroom. The creator cannot leave — deleting
  /// the classroom is their door, and the server says so.
  Future<void> leaveClassroom(String classId) async {
    await _invokeParity('classroom_leave',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر مغادرة الفصل دلوقتي. جرّب تاني.');
  }

  /// Deletes a classroom and its records. Creator only, server-side.
  Future<void> deleteClassroom(String classId) async {
    await _invokeParity('classroom_delete',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر حذف الفصل دلوقتي. جرّب تاني.');
  }

  /// The workspace one-shot: classroom, members, announcements, counts.
  Future<ClassroomWorkspace> loadClassroomWorkspace(String classId) async {
    final payload = await _invokeParity('classroom_workspace',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل الفصل دلوقتي. جرّب تاني.');
    final workspace = ClassroomWorkspace.fromPayload(payload);
    if (workspace.classroom.id.isEmpty) {
      throw const MobileSessionException('الفصل ده مش موجود، يمكن اتحذف.');
    }
    return workspace;
  }

  /// The newest discussion page, or the page older than [before]
  /// (an ISO timestamp cursor). Bodies stay encrypted in transit.
  Future<ClassroomMessagePage> loadClassroomMessages(String classId,
      {String? before, int limit = 60}) async {
    final payload = await _invokeParity('classroom_messages_list',
        extra: {
          'class_id': classId.trim(),
          'limit': limit,
          if (before != null && before.isNotEmpty) 'before': before,
        },
        failure: 'تعذر تحميل رسائل الفصل دلوقتي. جرّب تاني.');
    return ClassroomMessagePage(
      messages: _asListOfMaps(payload['messages'])
          .map(ClassroomMessage.fromMap)
          .where((message) => message.id.isNotEmpty)
          .toList(growable: false),
      hasMore: payload['has_more'] == true,
    );
  }

  /// Sends one sealed message. [encryptedText] is the web wire format;
  /// the server validates its shape and the member's right to post.
  Future<ClassroomMessage> sendClassroomMessage(
      String classId, String encryptedText) async {
    final payload = await _invokeParity('classroom_message_send',
        extra: {'class_id': classId.trim(), 'encrypted_text': encryptedText},
        failure: 'تعذر إرسال الرسالة. تحقق من الاتصال وجرّب تاني.');
    final message = _asMap(payload['message']);
    if (message == null) {
      throw const MobileSessionException(
          'تعذر إرسال الرسالة. تحقق من الاتصال وجرّب تاني.');
    }
    return ClassroomMessage.fromMap(message);
  }

  /// Presence heartbeat while inside a classroom. Best-effort: a
  /// failure only means the dot goes stale, so callers swallow it.
  Future<void> touchClassroomPresence(String classId) async {
    await _invokeParity('classroom_presence',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحديث حضورك في الفصل.');
  }

  /// Publishes an announcement. Creator only, server-side.
  Future<ClassroomAnnouncement> createClassroomAnnouncement(
    String classId, {
    required String content,
    required String priority,
  }) async {
    final payload = await _invokeParity('classroom_announcement_create',
        extra: {
          'class_id': classId.trim(),
          'content': content.trim(),
          'priority': priority,
        },
        failure: 'تعذر نشر الإعلان دلوقتي. جرّب تاني.');
    final announcement = _asMap(payload['announcement']);
    if (announcement == null) {
      throw const MobileSessionException('تعذر نشر الإعلان دلوقتي. جرّب تاني.');
    }
    return ClassroomAnnouncement.fromMap(announcement);
  }

  /// Adds one reaction (👍 ❤️ 💡 — the web's set) and returns the
  /// server's reconciled counts.
  Future<Map<String, int>> reactToAnnouncement(
      String announcementId, String emoji) async {
    final payload = await _invokeParity('classroom_announcement_react',
        extra: {'announcement_id': announcementId.trim(), 'emoji': emoji},
        failure: 'تعذر تسجيل تفاعلك دلوقتي. جرّب تاني.');
    final reactions = _asMap(payload['reactions']) ?? const {};
    return {
      for (final entry in reactions.entries)
        entry.key: entry.value is num
            ? (entry.value as num).round()
            : int.tryParse('${entry.value}') ?? 0,
    };
  }

  /// Removes a member from the classroom. Creator only, server-side.
  Future<void> removeClassroomMember(String classId, String studentId) async {
    await _invokeParity('classroom_member_remove',
        extra: {'class_id': classId.trim(), 'student_id': studentId.trim()},
        failure: 'تعذر إزالة العضو دلوقتي. جرّب تاني.');
  }

  /// The two student-permission toggles. Creator only, server-side;
  /// returns the classroom as stored.
  Future<ClassroomSummary> updateClassroomSettings(
    String classId, {
    bool? allowStudentMessages,
    bool? allowStudentMedia,
  }) async {
    final payload = await _invokeParity('classroom_settings',
        extra: {
          'class_id': classId.trim(),
          if (allowStudentMessages != null)
            'allow_student_messages': allowStudentMessages,
          if (allowStudentMedia != null)
            'allow_student_media': allowStudentMedia,
        },
        failure: 'تعذر حفظ إعدادات الفصل دلوقتي. جرّب تاني.');
    final classroom = _asMap(payload['classroom']);
    if (classroom == null) {
      throw const MobileSessionException(
          'تعذر حفظ إعدادات الفصل دلوقتي. جرّب تاني.');
    }
    return ClassroomSummary.fromMap(classroom);
  }

  // --- Parity Pack 3 (workspace tabs): quizzes, assignments,
  // challenges + season, files, attendance, grades, calendar,
  // analytics, lessons. Membership and role are checked server-side
  // on every action; each tab loads its own data fail-soft.

  /// Class quizzes with my best attempt; for the teacher also the
  /// per-student progress report and own assignable quizzes.
  Future<ClassroomQuizzesData> loadClassroomQuizzes(String classId) async {
    final payload = await _invokeParity('classroom_quizzes',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل اختبارات الفصل دلوقتي. جرّب تاني.');
    return ClassroomQuizzesData.fromPayload(payload);
  }

  /// Assigns one of my own quizzes to my class. Creator of both,
  /// server-side.
  Future<void> assignQuizToClassroom(String classId, String quizId) async {
    await _invokeParity('classroom_quiz_assign',
        extra: {'class_id': classId.trim(), 'quiz_id': quizId.trim()},
        failure: 'تعذر تعيين الاختبار للفصل دلوقتي. جرّب تاني.');
  }

  /// Assignments and the submissions I may see (teacher: all,
  /// student: mine).
  Future<ClassroomAssignmentsData> loadClassroomAssignments(
      String classId) async {
    final payload = await _invokeParity('classroom_assignments',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل تكليفات الفصل دلوقتي. جرّب تاني.');
    return ClassroomAssignmentsData.fromPayload(payload);
  }

  /// Publishes an assignment. Creator only, server-side; an empty due
  /// date means the web's default of a week out.
  Future<ClassroomAssignment> createClassroomAssignment(
    String classId, {
    required String title,
    required String description,
    DateTime? dueDate,
    required int maxPoints,
  }) async {
    final payload = await _invokeParity('classroom_assignment_create',
        extra: {
          'class_id': classId.trim(),
          'title': title.trim(),
          'description': description.trim(),
          if (dueDate != null)
            'due_date':
                '${dueDate.year.toString().padLeft(4, '0')}-${dueDate.month.toString().padLeft(2, '0')}-${dueDate.day.toString().padLeft(2, '0')}',
          'max_points': maxPoints,
        },
        failure: 'تعذر نشر التكليف دلوقتي. جرّب تاني.');
    final assignment = _asMap(payload['assignment']);
    if (assignment == null) {
      throw const MobileSessionException('تعذر نشر التكليف دلوقتي. جرّب تاني.');
    }
    return ClassroomAssignment.fromMap(assignment);
  }

  /// Hands in (or replaces) my answer. Grade/feedback survive a
  /// resubmit, like the web.
  Future<ClassroomSubmission> submitClassroomAssignment(
      String assignmentId, String content) async {
    final payload = await _invokeParity('classroom_submission_upsert',
        extra: {'assignment_id': assignmentId.trim(), 'content': content},
        failure: 'تعذر تسليم الحل دلوقتي. جرّب تاني.');
    final submission = _asMap(payload['submission']);
    if (submission == null) {
      throw const MobileSessionException('تعذر تسليم الحل دلوقتي. جرّب تاني.');
    }
    return ClassroomSubmission.fromMap(submission);
  }

  /// Grades one submission, 0..the assignment's ceiling. Creator only.
  Future<ClassroomSubmission> gradeClassroomSubmission(
    String submissionId, {
    required int grade,
    required String feedback,
  }) async {
    final payload = await _invokeParity('classroom_submission_grade',
        extra: {
          'submission_id': submissionId.trim(),
          'grade': grade,
          'feedback': feedback.trim(),
        },
        failure: 'تعذر حفظ التقييم دلوقتي. جرّب تاني.');
    final submission = _asMap(payload['submission']);
    if (submission == null) {
      throw const MobileSessionException('تعذر حفظ التقييم دلوقتي. جرّب تاني.');
    }
    return ClassroomSubmission.fromMap(submission);
  }

  /// The shared-files registry, newest first.
  Future<List<ClassroomSharedFile>> loadClassroomFiles(String classId) async {
    final payload = await _invokeParity('classroom_files',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل ملفات الفصل دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['files'])
        .map(ClassroomSharedFile.fromMap)
        .where((file) => file.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Registers a shared file's metadata — the web stores no storage
  /// object, and neither does this; a link share carries its [url].
  Future<ClassroomSharedFile> addClassroomFile(
    String classId, {
    required String name,
    required String fileType,
    int? sizeBytes,
    String? url,
  }) async {
    final payload = await _invokeParity('classroom_file_add',
        extra: {
          'class_id': classId.trim(),
          'name': name.trim(),
          'file_type': fileType,
          if (sizeBytes != null) 'size_bytes': sizeBytes,
          if (url != null && url.trim().isNotEmpty) 'url': url.trim(),
        },
        failure: 'تعذر مشاركة الملف دلوقتي. جرّب تاني.');
    final file = _asMap(payload['file']);
    if (file == null) {
      throw const MobileSessionException(
          'تعذر مشاركة الملف دلوقتي. جرّب تاني.');
    }
    return ClassroomSharedFile.fromMap(file);
  }

  /// Removes a registry row. The sharer or the class creator only.
  Future<void> deleteClassroomFile(String fileId) async {
    await _invokeParity('classroom_file_delete',
        extra: {'file_id': fileId.trim()},
        failure: 'تعذر حذف الملف دلوقتي. جرّب تاني.');
  }

  /// One day's register plus the month summary. Teacher: the class;
  /// student: only my own marks.
  Future<ClassroomAttendanceData> loadClassroomAttendance(
      String classId, DateTime date) async {
    final payload = await _invokeParity('classroom_attendance',
        extra: {
          'class_id': classId.trim(),
          'date':
              '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
        },
        failure: 'تعذر تحميل سجل الحضور دلوقتي. جرّب تاني.');
    return ClassroomAttendanceData.fromPayload(payload);
  }

  /// Marks one student's status for a day. Creator only, server-side.
  Future<ClassroomAttendanceRecord> markClassroomAttendance(
    String classId, {
    required String studentId,
    required DateTime date,
    required String status,
  }) async {
    final payload = await _invokeParity('classroom_attendance_mark',
        extra: {
          'class_id': classId.trim(),
          'student_id': studentId.trim(),
          'date':
              '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
          'status': status,
        },
        failure: 'تعذر حفظ الحضور دلوقتي. جرّب تاني.');
    final record = _asMap(payload['record']);
    if (record == null) {
      throw const MobileSessionException('تعذر حفظ الحضور دلوقتي. جرّب تاني.');
    }
    return ClassroomAttendanceRecord.fromMap(record);
  }

  /// Lesson videos / live links, newest first.
  Future<List<ClassroomLesson>> loadClassroomLessons(String classId) async {
    final payload = await _invokeParity('classroom_lessons',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل حصص الفصل دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['lessons'])
        .map(ClassroomLesson.fromMap)
        .where((lesson) => lesson.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Adds a lesson link. Creator only, server-side.
  Future<ClassroomLesson> addClassroomLesson(
    String classId, {
    required String title,
    required String videoUrl,
    required String description,
    required bool isLive,
  }) async {
    final payload = await _invokeParity('classroom_lesson_add',
        extra: {
          'class_id': classId.trim(),
          'title': title.trim(),
          'video_url': videoUrl.trim(),
          'description': description.trim(),
          'is_live': isLive,
        },
        failure: 'تعذر إضافة الحصة دلوقتي. جرّب تاني.');
    final lesson = _asMap(payload['lesson']);
    if (lesson == null) {
      throw const MobileSessionException('تعذر إضافة الحصة دلوقتي. جرّب تاني.');
    }
    return ClassroomLesson.fromMap(lesson);
  }

  /// Deletes a lesson. Creator only, server-side.
  Future<void> deleteClassroomLesson(String lessonId) async {
    await _invokeParity('classroom_lesson_delete',
        extra: {'lesson_id': lessonId.trim()},
        failure: 'تعذر حذف الحصة دلوقتي. جرّب تاني.');
  }

  /// Counts one opening of a lesson and returns the new view count.
  Future<int> viewClassroomLesson(String lessonId) async {
    final payload = await _invokeParity('classroom_lesson_view',
        extra: {'lesson_id': lessonId.trim()},
        failure: 'تعذر تسجيل مشاهدة الحصة.');
    final count = payload['view_count'];
    return count is num ? count.round() : 0;
  }

  /// Collaborative class challenges with my contribution and claim
  /// flag — never a peer ranking.
  Future<List<ClassroomChallenge>> loadClassroomChallenges(
      String classId) async {
    final payload = await _invokeParity('classroom_challenges',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل تحديات الفصل دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['challenges'])
        .map(ClassroomChallenge.fromMap)
        .where((challenge) => challenge.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Creates a challenge. Creator only; the web's bounds (title 3–80,
  /// target 3–500, ends within 31 days) are enforced server-side.
  Future<ClassroomChallenge> createClassroomChallenge(
    String classId, {
    required String title,
    required String description,
    required int targetCount,
    required DateTime endsAt,
  }) async {
    final payload = await _invokeParity('classroom_challenge_create',
        extra: {
          'class_id': classId.trim(),
          'title': title.trim(),
          'description': description.trim(),
          'target_count': targetCount,
          'ends_at': endsAt.toUtc().toIso8601String(),
        },
        failure: 'تعذر إنشاء التحدي دلوقتي. جرّب تاني.');
    final challenge = _asMap(payload['challenge']);
    if (challenge == null) {
      throw const MobileSessionException(
          'تعذر إنشاء التحدي دلوقتي. جرّب تاني.');
    }
    return ClassroomChallenge.fromMap(challenge);
  }

  /// Claims a completed challenge's points. The payout is atomic in
  /// Postgres; until its migration lands this answers not_available.
  Future<int> claimClassroomChallenge(String challengeId) async {
    final payload = await _invokeParity('classroom_challenge_claim',
        extra: {'challenge_id': challengeId.trim()},
        failure: 'تعذر استلام مكافأة التحدي دلوقتي. جرّب تاني.');
    final points = payload['points'];
    return points is num ? points.round() : 0;
  }

  /// The active learning season and my standing, or null when none is
  /// running.
  Future<ActiveSeason?> loadActiveSeason() async {
    final payload = await _invokeParity('season_active',
        failure: 'تعذر تحميل الموسم التعليمي دلوقتي. جرّب تاني.');
    return ActiveSeason.fromPayload(payload);
  }

  /// Chooses my one season reward. Atomic server-side like the
  /// challenge claim.
  Future<void> claimSeasonReward(String seasonId, String choiceKey) async {
    await _invokeParity('season_claim',
        extra: {'season_id': seasonId.trim(), 'choice_key': choiceKey.trim()},
        failure: 'تعذر حفظ اختيار مكافأة الموسم دلوقتي. جرّب تاني.');
  }

  /// Gradebook: teacher sees every row, student only their own plus
  /// the class average (server-scoped).
  Future<ClassroomGradesData> loadClassroomGrades(String classId) async {
    final payload = await _invokeParity('classroom_grades',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل دفتر الدرجات دلوقتي. جرّب تاني.');
    return ClassroomGradesData.fromPayload(payload);
  }

  /// Real deadlines: assignment due dates, lesson dates, challenge
  /// ends.
  Future<List<ClassroomCalendarEvent>> loadClassroomCalendar(
      String classId) async {
    final payload = await _invokeParity('classroom_calendar',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل تقويم الفصل دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['events'])
        .map(ClassroomCalendarEvent.fromMap)
        .whereType<ClassroomCalendarEvent>()
        .toList(growable: false);
  }

  /// Analytics aggregates over the class's real rows.
  Future<ClassroomAnalytics> loadClassroomAnalytics(String classId) async {
    final payload = await _invokeParity('classroom_analytics',
        extra: {'class_id': classId.trim()},
        failure: 'تعذر تحميل إحصائيات الفصل دلوقتي. جرّب تاني.');
    return ClassroomAnalytics.fromPayload(payload);
  }

  // --- Community + direct messages (Parity Pack 4) -------------------------
  // The web's contracts: 2-minute owner edit/delete window, six reactions
  // plus the older like, admin-only viewer insights, DM read receipts and
  // sender-only delete. Report/block is new (the web has neither); until
  // its migration lands those actions answer not_available and the doors
  // hide. Writes carry a client key so a retry never doubles a post or a
  // message.

  /// One feed page, newest first; pass the previous page's cursor for
  /// older posts. Blocked authors (either direction) never appear.
  Future<CommunityFeedPage> loadCommunityFeed({
    String? cursorCreatedAt,
    String? cursorId,
    int limit = 20,
  }) async {
    final payload = await _invokeParity('community_feed',
        extra: {
          'limit': limit,
          if (cursorCreatedAt != null && cursorId != null) ...{
            'cursor_created_at': cursorCreatedAt,
            'cursor_id': cursorId,
          },
        },
        failure: 'تعذر تحميل منشورات المجتمع دلوقتي. جرّب تاني.');
    return CommunityFeedPage.fromPayload(payload);
  }

  Future<CommunityPost> createCommunityPost(String text,
      {required String clientRequestId}) async {
    final payload = await _invokeParity('community_post_create',
        extra: {'text': text.trim(), 'client_request_id': clientRequestId},
        failure: 'تعذر نشر المنشور دلوقتي. جرّب تاني.');
    final post = _asMap(payload['post']);
    if (post == null) {
      throw const MobileSessionException('تعذر نشر المنشور دلوقتي. جرّب تاني.');
    }
    return CommunityPost.fromMap(post);
  }

  Future<CommunityPost> updateCommunityPost(String postId, String text) async {
    final payload = await _invokeParity('community_post_update',
        extra: {'post_id': postId, 'text': text.trim()},
        failure: 'تعذر حفظ تعديل المنشور دلوقتي. جرّب تاني.');
    final post = _asMap(payload['post']);
    if (post == null) {
      throw const MobileSessionException(
          'تعذر حفظ تعديل المنشور دلوقتي. جرّب تاني.');
    }
    return CommunityPost.fromMap(post);
  }

  Future<void> deleteCommunityPost(String postId) async {
    await _invokeParity('community_post_delete',
        extra: {'post_id': postId},
        failure: 'تعذر حذف المنشور دلوقتي. جرّب تاني.');
  }

  /// The older like toggle; returns the server's count and my state.
  Future<({int likeCount, bool likedByMe})> togglePostLike(
      String postId) async {
    final payload = await _invokeParity('community_post_like',
        extra: {'post_id': postId},
        failure: 'تعذر تحديث الإعجاب دلوقتي. جرّب تاني.');
    final count = payload['like_count'];
    return (
      likeCount: count is num ? count.round() : 0,
      likedByMe: payload['liked_by_me'] == true,
    );
  }

  /// One of the six reactions; tapping the same one again removes it.
  Future<({Map<String, int> reactions, String? myReaction})> togglePostReaction(
      String postId, String reaction) async {
    final payload = await _invokeParity('community_post_react',
        extra: {'post_id': postId, 'reaction': reaction},
        failure: 'تعذر تحديث التفاعل دلوقتي. جرّب تاني.');
    final raw = payload['reactions'];
    final reactions = <String, int>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        final count = entry.value;
        if (count is num && count > 0) {
          reactions['${entry.key}'] = count.round();
        }
      }
    }
    final mine = payload['my_reaction'];
    return (
      reactions: reactions,
      myReaction: mine is String && mine.isNotEmpty ? mine : null,
    );
  }

  /// Admin-only viewer insights, as on the web.
  Future<CommunityInsights> loadCommunityInsights(String postId) async {
    final payload = await _invokeParity('community_post_insights',
        extra: {'post_id': postId},
        failure: 'تعذر تحميل إحصائيات المشاهدات دلوقتي. جرّب تاني.');
    return CommunityInsights.fromPayload(payload);
  }

  /// Reports a post, a message or a member to the admins.
  Future<void> reportContent({
    required String targetType,
    required String targetId,
    required String reason,
    String details = '',
  }) async {
    await _invokeParity('content_report',
        extra: {
          'target_type': targetType,
          'target_id': targetId,
          'reason': reason,
          if (details.trim().isNotEmpty) 'details': details.trim(),
        },
        failure: 'تعذر إرسال البلاغ دلوقتي. جرّب تاني.');
  }

  Future<bool> setUserBlocked(String userId, {required bool blocked}) async {
    final payload = await _invokeParity('user_block_toggle',
        extra: {'user_id': userId, 'blocked': blocked},
        failure: blocked
            ? 'تعذر حظر العضو دلوقتي. جرّب تاني.'
            : 'تعذر إلغاء الحظر دلوقتي. جرّب تاني.');
    return payload['blocked'] == true;
  }

  Future<List<SocialMember>> loadBlockedUsers() async {
    final payload = await _invokeParity('user_blocks_list',
        failure: 'تعذر تحميل قائمة المحظورين دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['users'])
        .map(SocialMember.fromMap)
        .where((user) => user.uid.isNotEmpty)
        .toList(growable: false);
  }

  /// Inbox threads, unread first then most recent (the web's order).
  Future<DmThreadsResult> loadDmThreads() async {
    final payload = await _invokeParity('dm_threads',
        failure: 'تعذر تحميل رسائلك دلوقتي. جرّب تاني.');
    return DmThreadsResult.fromPayload(payload);
  }

  Future<DmConversationPage> loadDmMessages(
    String contactId, {
    String? cursorCreatedAt,
    String? cursorId,
    int limit = 50,
  }) async {
    final uid = _currentUid;
    final payload = await _invokeParity('dm_messages',
        extra: {
          'contact_id': contactId,
          'limit': limit,
          if (cursorCreatedAt != null && cursorId != null) ...{
            'cursor_created_at': cursorCreatedAt,
            'cursor_id': cursorId,
          },
        },
        failure: 'تعذر تحميل المحادثة دلوقتي. جرّب تاني.');
    final page = DmConversationPage.fromPayload(payload);
    // Newest message actually shown, for the mark-read cutoff.
    // Only the first page (no cursor) describes the newest seen.
    if (cursorCreatedAt == null &&
        uid != null &&
        uid.isNotEmpty &&
        _currentUid == uid) {
      DmMessage? newest;
      for (final message in page.messages) {
        if (newest == null ||
            (message.createdAt != null &&
                (newest.createdAt == null ||
                    message.createdAt!.isAfter(newest.createdAt!)))) {
          newest = message;
        }
      }
      if (newest != null) {
        _newestSeenDmByContact[contactId] = (
          uid: uid,
          id: newest.id,
          createdAt: newest.createdAt?.toUtc().toIso8601String() ?? '',
        );
      }
    }
    return page;
  }

  Future<DmMessage> sendDm(String receiverId, String text,
      {required String clientRequestId}) async {
    final payload = await _invokeParity('dm_send',
        extra: {
          'receiver_id': receiverId,
          'text': text.trim(),
          'client_request_id': clientRequestId,
        },
        failure: 'تعذر إرسال الرسالة دلوقتي. جرّب تاني.');
    final message = _asMap(payload['message']);
    if (message == null) {
      throw const MobileSessionException(
          'تعذر إرسال الرسالة دلوقتي. جرّب تاني.');
    }
    return DmMessage.fromMap(message);
  }

  Future<void> markDmRead(String contactId) {
    final seen = _newestSeenDmByContact[contactId];
    final cutoff = (seen != null && seen.uid == _currentUid)
        ? <String, dynamic>{
            'read_up_to_id': seen.id,
            if (seen.createdAt.isNotEmpty)
              'read_up_to_created_at': seen.createdAt,
          }
        : <String, dynamic>{
            'read_up_to_created_at': DateTime.now().toUtc().toIso8601String(),
          };
    return _sendOrQueue(
      'dm_mark_read',
      {'contact_id': contactId, ...cutoff},
      () => _markDmReadNow(
        contactId,
        readUpToId: cutoff['read_up_to_id']?.toString(),
        readUpToCreatedAt: cutoff['read_up_to_created_at']?.toString(),
      ),
      dedupeKey: 'dm_mark_read_$contactId',
    );
  }

  Future<void> _markDmReadNow(String contactId,
      {String? readUpToId,
      String? readUpToCreatedAt,
      String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    await _invokeParity('dm_mark_read',
        extra: {
          'contact_id': contactId,
          if (readUpToId != null && readUpToId.isNotEmpty)
            'read_up_to_id': readUpToId,
          if (readUpToCreatedAt != null && readUpToCreatedAt.isNotEmpty)
            'read_up_to_created_at': readUpToCreatedAt,
        },
        failure: 'تعذر تحديث حالة القراءة دلوقتي.');
  }

  Future<void> deleteDm(String messageId) async {
    await _invokeParity('dm_delete',
        extra: {'message_id': messageId},
        failure: 'تعذر حذف الرسالة دلوقتي. جرّب تاني.');
  }

  Future<int> loadDmUnreadCount() async {
    final payload = await _invokeParity('dm_unread_count',
        failure: 'تعذر تحميل عدد الرسائل غير المقروءة دلوقتي.');
    final count = payload['unread_count'];
    return count is num ? count.round() : 0;
  }

  /// The one star bank, as the app's session function reports it for the
  /// signed-in account. The same row the web plays into.
  Future<RewardBalance> loadRewardBalance() async {
    final payload = await _invokeMobileSession(action: 'reward_balance');
    final balance = _asMap(payload['balance']);
    if (balance == null) {
      throw const MobileSessionException('تعذر تحميل رصيد النجوم دلوقتي.');
    }
    return RewardBalance.fromMap(balance);
  }

  /// Stars for a finished arcade game. The three-a-level clamp is the
  /// database's, not the app's; there is no daily cap. The intent is
  /// queued write-ahead, before any network send, under the run's
  /// owner: killing the app mid-settle cannot lose the stars, and a
  /// judged outcome removes the intent so it never replays.
  Future<Map<String, dynamic>> awardGameStars(
      {required String game,
      required int level,
      required int stars,
      GameRunTicket? ticket}) async {
    // Minted before the first send and presented by every retry, so a
    // timeout after the server paid replays as the original award instead
    // of paying the completion's stars twice. A fresh completion mints a
    // fresh key and pays again: level games stay uncapped.
    final ownerUid = ticket?.ownerUid ?? _currentUid;
    final clientEventKey = OfflineQueue.newEventId();
    final intent = {
      'game': game,
      'level': level,
      'stars': stars,
      'client_event_key': clientEventKey,
      'dedupe_key': clientEventKey,
    };
    var queued = await _enqueueOffline('game_stars', intent,
        id: clientEventKey, ownerUid: ownerUid, flushNow: false);
    final queuedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (ConnectivityService.instance.isOffline || _accountChanged(ownerUid)) {
      if (queued) {
        return const {'queued_offline': true, 'stars_awarded': 0};
      }
      if (_accountChanged(ownerUid)) {
        // Never send under the new account's token, and the intent
        // could not be kept for its owner: say so instead.
        throw const OfflineNetworkException(
            'تبدّل الحساب أثناء التسجيل، فالمكافأة هتتزامن لصاحبها.');
      }
    }
    try {
      final award = await _awardGameStarsNow(
          game: game,
          level: level,
          stars: stars,
          clientEventKey: clientEventKey,
          expectedUid: ownerUid);
      await _removeQueuedIntent(ownerUid, clientEventKey, queuedAtMs);
      return award;
    } on MobileSessionException catch (error) {
      // Offline, ambiguous, or a transient server stumble: the key makes
      // the replay safe, so the queued intent stays instead of losing
      // the stars. A judged refusal removes it — replaying a verdict
      // only burns the drop ceiling.
      if (error is OfflineNetworkException || error.transient) {
        if (!queued) {
          queued = await _enqueueOffline('game_stars', intent,
              id: clientEventKey, ownerUid: ownerUid, flushNow: false);
        }
        if (queued) {
          return const {'queued_offline': true, 'stars_awarded': 0};
        }
      } else {
        await _removeQueuedIntent(ownerUid, clientEventKey, queuedAtMs);
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _awardGameStarsNow(
      {required String game,
      required int level,
      required int stars,
      String? clientEventKey,
      String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    final payload =
        await _invokeMobileSession(action: 'award_game_stars', extra: {
      'game': game,
      'level': level,
      'stars': stars,
      if (clientEventKey != null && clientEventKey.isNotEmpty)
        'client_event_key': clientEventKey,
    });
    final award = _asMap(payload['award']);
    if (award == null) {
      // A reply missing its award field is a truncated/stumbling
      // answer, not a verdict on the run: retry uncounted.
      throw const MobileSessionException('تعذر تسجيل نجوم اللعبة دلوقتي.',
          transient: true);
    }
    return award;
  }

  /// The member's place in the «كلمة السر» ladder: every stage cleared, the
  /// stars each one paid, and the stage that opens next. The same rows the site
  /// plays into, so a stage cleared here is cleared on the web.
  Future<SecretWordProgress?> loadSecretWordProgress() async {
    final payload = await _invokeMobileSession(action: 'secret_word_progress');
    final progress = _asMap(payload['progress']);
    if (progress == null) return null;
    return SecretWordProgress.fromServer(progress);
  }

  /// Records a cleared stage and returns the one payout it made. The
  /// server decides whether the stage was open and what it pays — coins,
  /// XP and stars together in this single call, the same as the site.
  /// The app sends no separate mini-game claim and no separate star
  /// award for كلمة السر, so a clear can never pay twice. The intent
  /// queues write-ahead under [expectedUid] (captured by the screen
  /// when the clear was recorded) before any send, and a judged
  /// outcome removes it.
  Future<SecretWordClearResult> clearSecretWordStage({
    required int stage,
    required int score,
    required int hintsUsed,
    required int wrongAttempts,
    String? expectedUid,
  }) async {
    // Minted before the first send: a retry of this clear presents the
    // same key and reads the original result back instead of paying twice.
    final ownerUid = (expectedUid != null && expectedUid.isNotEmpty)
        ? expectedUid
        : _currentUid;
    final clientEventKey = OfflineQueue.newEventId();
    final intent = {
      'stage': stage,
      'score': score,
      'hints_used': hintsUsed,
      'wrong_attempts': wrongAttempts,
      'client_event_key': clientEventKey,
      // Clearing the same stage twice offline is one clear.
      'dedupe_key': 'secret_word_stage_$stage',
    };
    var queued = await _enqueueOffline('secret_word_clear', intent,
        id: clientEventKey, ownerUid: ownerUid, flushNow: false);
    final queuedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (ConnectivityService.instance.isOffline || _accountChanged(ownerUid)) {
      if (queued) {
        return const SecretWordClearResult(ok: false, queuedOffline: true);
      }
      if (_accountChanged(ownerUid)) {
        throw const OfflineNetworkException(
            'تبدّل الحساب أثناء التسجيل، فالمكافأة هتتزامن لصاحبها.');
      }
    }
    try {
      final result = await _clearSecretWordStageNow(
        stage: stage,
        score: score,
        hintsUsed: hintsUsed,
        wrongAttempts: wrongAttempts,
        clientEventKey: clientEventKey,
        expectedUid: ownerUid,
      );
      await _removeQueuedIntent(
          ownerUid, 'secret_word_stage_$stage', queuedAtMs);
      return result;
    } on MobileSessionException catch (error) {
      if (error is OfflineNetworkException || error.transient) {
        if (!queued) {
          queued = await _enqueueOffline('secret_word_clear', intent,
              id: clientEventKey, ownerUid: ownerUid, flushNow: false);
        }
        if (queued) {
          return const SecretWordClearResult(ok: false, queuedOffline: true);
        }
      } else {
        await _removeQueuedIntent(
            ownerUid, 'secret_word_stage_$stage', queuedAtMs);
      }
      rethrow;
    }
  }

  Future<SecretWordClearResult> _clearSecretWordStageNow({
    required int stage,
    required int score,
    required int hintsUsed,
    required int wrongAttempts,
    String? clientEventKey,
    String? expectedUid,
  }) async {
    _guardExpectedUid(expectedUid);
    final payload =
        await _invokeMobileSession(action: 'secret_word_clear_stage', extra: {
      'stage': stage,
      'score': score,
      'hints_used': hintsUsed,
      'wrong_attempts': wrongAttempts,
      if (clientEventKey != null && clientEventKey.isNotEmpty)
        'client_event_key': clientEventKey,
    });
    return SecretWordClearResult.fromPayload(payload);
  }

  /// Where the player left off in one game: highest cleared level and the
  /// stars those levels paid, from the same ledger rows the web reads. Null
  /// when the server sends no progress; callers fail soft and open level one.
  Future<GameProgress?> loadGameProgress(String game) async {
    // Captured before the request: the cache slot is the asker's,
    // never whoever is signed in when the answer lands.
    final uid = _currentUid;
    try {
      final payload =
          await _invokeMobileSession(action: 'game_progress', extra: {
        'game': game,
      });
      final progress = _asMap(payload['progress']);
      if (progress == null) return null;
      final parsed = GameProgress.fromMap(progress);
      unawaited(_cacheGameProgress(game, parsed, uid));
      return parsed;
    } on OfflineNetworkException {
      // Offline the game opens where the member left off, from the last
      // progress the server reported to this phone.
      final cached = await _cachedGameProgress(game);
      if (cached != null) return cached;
      rethrow;
    }
  }

  /// Serializes game-progress cache writes in this isolate: two
  /// overlapping reads used to read-modify-write the same slot and
  /// the slower one overwrote the fresher answer.
  Future<void> _gameProgressCacheChain = Future<void>.value();

  Future<void> _cacheGameProgress(
      String game, GameProgress progress, String? uid) {
    if (uid == null || uid.isEmpty) return Future<void>.value();
    final write = _gameProgressCacheChain.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        // The background isolate may have written since this one
        // cached its copy; reload so this write merges with the
        // disk state instead of clobbering it from a stale cache.
        try {
          await prefs.reload();
        } catch (_) {}
        // A fresh successful server read is the truth, even when
        // it is lower than the cached copy (a reset, a correction,
        // another device): keeping the max forever pinned the game
        // at a place the server no longer reports.
        await prefs.setString(
          'qs_game_progress_${uid}_$game',
          jsonEncode({
            'game': game,
            'cleared_levels': progress.clearedLevels,
            'stars': progress.stars,
            'total_stars': progress.totalStars,
          }),
        );
      } catch (_) {}
    });
    _gameProgressCacheChain = write.then<void>((_) {}, onError: (_) {});
    return write;
  }

  Future<GameProgress?> _cachedGameProgress(String game) async {
    final uid = _currentUid;
    if (uid == null || uid.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      try {
        await prefs.reload();
      } catch (_) {}
      final raw = prefs.getString('qs_game_progress_${uid}_$game');
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return GameProgress.fromMap(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  /// Today's allowance per game, as the database counts it. Level games come
  /// back unlimited; only the spin wheel counts down. The same rows the web
  /// plays into: a play recorded in the app is recorded on the site too.
  Future<Map<String, MiniGameAllowance>> loadMiniGameAllowances() async {
    final payload = await _invokeMobileSession(action: 'mini_game_allowance');
    final allowance = _asMap(payload['allowance']);
    if (allowance == null) {
      throw const MobileSessionException('تعذر تحميل محاولاتك دلوقتي.');
    }
    final result = <String, MiniGameAllowance>{};
    allowance.forEach((game, value) {
      final row = _asMap(value);
      if (row != null) result[game] = MiniGameAllowance.fromMap(row);
    });
    return result;
  }

  /// Starts one run: captures its owner now and asks the server for
  /// the play session this run's claim will pay against (score capped
  /// by the server-measured duration). The ticket is run-scoped — a
  /// newer run of the same game gets its own, so overlapping settles
  /// can never consume each other's session.
  GameRunTicket startMiniGameSession(String game) {
    final ownerUid = _currentUid;
    final sessionId = () async {
      if (ownerUid == null || ownerUid.isEmpty) return null;
      if (ConnectivityService.instance.isOffline) return null;
      // The account changed before the request even left: a session
      // issued now would belong to the new account, not this run.
      if (_currentUid != ownerUid) return null;
      try {
        final payload = await _invokeMobileSession(
            action: 'start_mini_game_session', extra: {'game': game});
        final session = _asMap(payload['session']);
        if (session == null || session['ok'] != true) return null;
        final id = session['session_id']?.toString();
        return (id == null || id.isEmpty) ? null : id;
      } catch (_) {
        // No session: the run still plays; its claim is refused honestly
        // with no_session instead of paying an unproven score.
        return null;
      }
    }();
    return GameRunTicket(game: game, ownerUid: ownerUid, sessionId: sessionId);
  }

  /// Records a finished run and returns what the database paid for it. The
  /// score and the run's server session are sent: the day, the coins and
  /// the XP are the row's, exactly as on the web. Level games pay every
  /// run; a refusal comes back in the result's reason (for example
  /// no_session for a run the server never saw start), never as a thrown
  /// error. The intent queues write-ahead under the ticket's owner
  /// before any send; a judged outcome removes it.
  Future<MiniGamePlay> claimMiniGamePlay(
      {required String game, required int score, GameRunTicket? ticket}) async {
    const queuedResult = MiniGamePlay(
      ok: false,
      reason: 'queued_offline',
      coinsAwarded: 0,
      xpAwarded: 0,
      coins: 0,
      xp: 0,
      allowance: null,
    );
    // Minted before the first send and presented by every retry, so
    // a timeout after the server paid replays as "already judged"
    // instead of paying twice — or being dropped, as it used to be.
    final ownerUid = ticket?.ownerUid ?? _currentUid;
    final clientEventKey = OfflineQueue.newEventId();
    String? sessionId;
    if (ticket != null && ticket.game == game) {
      try {
        sessionId = await ticket.sessionId;
      } catch (_) {
        sessionId = null;
      }
    }
    final intent = {
      'game': game,
      'score': score,
      'client_event_key': clientEventKey,
      if (sessionId != null) 'session_id': sessionId,
      'dedupe_key': clientEventKey,
    };
    var queued = await _enqueueOffline('mini_game_play', intent,
        id: clientEventKey, ownerUid: ownerUid, flushNow: false);
    final queuedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (ConnectivityService.instance.isOffline || _accountChanged(ownerUid)) {
      if (queued) return queuedResult;
      if (_accountChanged(ownerUid)) {
        throw const OfflineNetworkException(
            'تبدّل الحساب أثناء التسجيل، فالمكافأة هتتزامن لصاحبها.');
      }
    }
    try {
      final play = await _claimMiniGamePlayNow(
          game: game,
          score: score,
          clientEventKey: clientEventKey,
          sessionId: sessionId,
          expectedUid: ownerUid);
      await _removeQueuedIntent(ownerUid, clientEventKey, queuedAtMs);
      return play;
    } on MobileSessionException catch (error) {
      if (error is OfflineNetworkException || error.transient) {
        if (!queued) {
          queued = await _enqueueOffline('mini_game_play', intent,
              id: clientEventKey, ownerUid: ownerUid, flushNow: false);
        }
        if (queued) return queuedResult;
      } else {
        await _removeQueuedIntent(ownerUid, clientEventKey, queuedAtMs);
      }
      rethrow;
    }
  }

  /// Settles one finished run: coins/XP and stars concurrently, each
  /// leg write-ahead queued under the run's owner before its send, so
  /// neither leg waits on (or dies with) the other and killing the
  /// app mid-settle loses neither. The snapshot values are the
  /// caller's, captured at finish; a newer run starting meanwhile
  /// cannot re-aim this settle. A leg still queued at the end (the
  /// road stumbled while online) gets one flush now that both direct
  /// sends are done — never a flush racing them.
  Future<GameRunSettlement> settleGameRun({
    required String game,
    required int score,
    required int level,
    required int stars,
    GameRunTicket? ticket,
  }) async {
    final ownerUid = ticket?.ownerUid ?? _currentUid;
    Future<(MiniGamePlay?, Object?)> claimLeg() async {
      try {
        return (
          await claimMiniGamePlay(game: game, score: score, ticket: ticket),
          null
        );
      } catch (error) {
        return (null, error);
      }
    }

    Future<(Map<String, dynamic>?, Object?)> starsLeg() async {
      if (stars <= 0) return (null, null);
      try {
        return (
          await awardGameStars(
              game: game, level: level, stars: stars, ticket: ticket),
          null
        );
      } catch (error) {
        return (null, error);
      }
    }

    final claimFuture = claimLeg();
    final starsFuture = starsLeg();
    final (play, playError) = await claimFuture;
    final (award, awardError) = await starsFuture;
    final stillQueued =
        play?.reason == 'queued_offline' || award?['queued_offline'] == true;
    if (stillQueued &&
        ownerUid != null &&
        ownerUid.isNotEmpty &&
        _currentUid == ownerUid &&
        ConnectivityService.instance.isOnline) {
      unawaited(OfflineQueue.instance.flush(ownerUid, force: true));
    }
    return GameRunSettlement(
      play: play,
      playError: playError,
      award: award,
      awardError: awardError,
    );
  }

  Future<MiniGamePlay> _claimMiniGamePlayNow(
      {required String game,
      required int score,
      String? clientEventKey,
      String? sessionId,
      String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    final payload =
        await _invokeMobileSession(action: 'claim_mini_game_play', extra: {
      'game': game,
      'score': score,
      if (clientEventKey != null && clientEventKey.isNotEmpty)
        'client_event_key': clientEventKey,
      if (sessionId != null && sessionId.isNotEmpty) 'session_id': sessionId,
    });
    final play = _asMap(payload['play']);
    if (play == null) {
      throw const MobileSessionException('تعذر تسجيل الجولة دلوقتي.',
          transient: true);
    }
    return MiniGamePlay.fromMap(play);
  }

  /// Opens the daily mystery box for the signed-in player. The server owns the
  /// cycle, the streak and the payout; a second call the same UTC day comes
  /// back with claimed false and no coins.
  Future<DailyGiftResult> claimDailyGift() async {
    // One-shot station: never queued offline. The server rolls the
    // prize once a day; a queued claim could spend tomorrow's box.
    if (ConnectivityService.instance.isOffline) {
      throw const MobileSessionException(
          'صندوق الغموض محتاج إنترنت، عشان السيرفر هو اللي بيفتحه مرة واحدة بس لكل حساب.');
    }
    final payload = await _invokeMobileSession(action: 'claim_daily_gift');
    final gift = _asMap(payload['gift']);
    if (gift == null) {
      throw const MobileSessionException('تعذر فتح الصندوق دلوقتي.');
    }
    return DailyGiftResult.fromMap(gift);
  }

  /// Spins the daily wheel. The server picks and grants the prize; the app only
  /// learns which slice won, and a second spin the same UTC day comes back with
  /// claimed false and alreadyClaimed true.
  Future<LuckyWheelResult> claimLuckyWheel() async {
    // One-shot station: never queued offline, same reason as the box.
    if (ConnectivityService.instance.isOffline) {
      throw const MobileSessionException(
          'عجلة الحظ محتاجة إنترنت، عشان السيرفر هو اللي بيلفها مرة واحدة بس لكل حساب.');
    }
    final payload = await _invokeMobileSession(action: 'claim_lucky_wheel');
    final wheel = _asMap(payload['wheel']);
    if (wheel == null) {
      throw const MobileSessionException('تعذر لف العجلة دلوقتي.');
    }
    return LuckyWheelResult.fromMap(wheel);
  }

  /// Trades [stars] for coins at the store's fixed rate.
  Future<StarExchangeResult> exchangeStarsForCoins(int stars,
      {String? clientRequestId}) async {
    final payload =
        await _invokeMobileSession(action: 'exchange_stars_for_coins', extra: {
      'stars': stars,
      if (clientRequestId != null && clientRequestId.isNotEmpty)
        'client_request_id': clientRequestId,
    });
    final exchange = _asMap(payload['exchange']);
    if (exchange == null) {
      throw const MobileSessionException(
          'التحويل مش متاح دلوقتي، جرّب تاني بعد شوية.');
    }
    return StarExchangeResult.fromMap(exchange);
  }

  /// The shelf: the site's active rows, each with whether this member owns it.
  Future<List<StoreItem>> loadStoreItems() async {
    final payload = await _invokeMobileSession(action: 'store_items');
    final items = payload['items'];
    if (items is! List) {
      throw const MobileSessionException('تعذر تحميل المتجر دلوقتي.');
    }
    return _asListOfMaps(items)
        .map(StoreItem.fromMap)
        .where((item) => item.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Buying is the server's: it checks the price, the balance and the plan, and
  /// writes the inventory row the site writes.
  Future<StorePurchase> purchaseStoreItem(String itemId,
      {String? clientRequestId}) async {
    final payload =
        await _invokeMobileSession(action: 'store_purchase_item', extra: {
      'item_id': itemId,
      if (clientRequestId != null && clientRequestId.isNotEmpty)
        'client_request_id': clientRequestId,
    });
    final purchase = _asMap(payload['purchase']);
    if (purchase == null) {
      throw const MobileSessionException(
          'الشراء مش متاح دلوقتي، جرّب تاني بعد شوية.');
    }
    return StorePurchase.fromMap(purchase);
  }

  /// Saves the settings draft bound to the account that owned it
  /// when the save began: the intent queues write-ahead under the
  /// captured uid before any send, the send itself refuses to run
  /// under a different account, and a transient failure keeps the
  /// queued intent for its owner instead of writing the draft onto
  /// whoever signed in next (or losing it to a 5xx).
  Future<NotificationPreferences> saveNotificationPreferences(
      NotificationPreferences preferences) async {
    final uid = _currentUid;
    final intent = <String, dynamic>{
      'preferences': {
        'email_alerts': preferences.emailAlerts,
        'rank_updates': preferences.rankUpdates,
        'weekly_reports': preferences.weeklyReports,
        'push_enabled': preferences.pushEnabled,
      },
      'dedupe_key': 'notification_prefs',
    };
    var queued = await _enqueueOffline('notification_prefs', intent,
        ownerUid: uid, flushNow: false);
    final queuedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (ConnectivityService.instance.isOffline || _accountChanged(uid)) {
      if (queued) return preferences;
      if (_accountChanged(uid)) {
        throw const OfflineNetworkException(
            'الحساب اتغيّر أثناء الحفظ، فالتعديلات ما اتحفظتش.');
      }
    }
    try {
      final saved =
          await _saveNotificationPreferencesNow(preferences, expectedUid: uid);
      // The server accepted this choice: drop the write-ahead copy
      // (and any older queued choice) so neither overwrites it
      // later. A newer choice queued during this send survives; a
      // stale choice already sending is answered by re-queueing
      // this one behind it.
      if (uid != null && uid.isNotEmpty) {
        final conflict = await OfflineQueue.instance.removeByDedupeKey(
            uid, 'notification_prefs',
            enqueuedBeforeMs: queuedAtMs);
        if (conflict) {
          await _enqueueOffline('notification_prefs', intent, ownerUid: uid);
        }
      }
      return saved;
    } on MobileSessionException catch (error) {
      if (error is OfflineNetworkException || error.transient) {
        // The choice is durable locally and lands in the
        // background; a later change replaces it in the queue
        // (same dedupe key).
        if (!queued) {
          queued = await _enqueueOffline('notification_prefs', intent,
              ownerUid: uid, flushNow: false);
        }
        if (queued) return preferences;
      } else if (queued) {
        await _removeQueuedIntent(uid, 'notification_prefs', queuedAtMs);
      }
      rethrow;
    }
  }

  Future<NotificationPreferences> _saveNotificationPreferencesNow(
      NotificationPreferences preferences,
      {String? expectedUid}) async {
    _guardExpectedUid(expectedUid);
    final payload =
        await _invokeMobileSession(action: 'notification_preferences', extra: {
      'write': true,
      'email_alerts': preferences.emailAlerts,
      'rank_updates': preferences.rankUpdates,
      'weekly_reports': preferences.weeklyReports,
      'push_enabled': preferences.pushEnabled,
    });
    final result = _asMap(payload['preferences']);
    if (result == null) {
      throw const MobileSessionException('تعذر حفظ تفضيلات الإشعارات.',
          transient: true);
    }
    return NotificationPreferences.fromMap(result);
  }

  Future<void> sendPasswordReset({required String email}) async {
    final normalizedEmail = email.trim();
    if (!normalizedEmail.contains('@')) {
      throw const MobileSessionException('اكتب بريدًا إلكترونيًا صحيحًا.');
    }
    await firebase.FirebaseAuth.instance
        .sendPasswordResetEmail(email: normalizedEmail);
  }

  Future<void> signIn({required String email, required String password}) async {
    final previousUid = _currentUid;
    final credential =
        await firebase.FirebaseAuth.instance.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    final user = credential.user;
    if (user == null) {
      throw firebase.FirebaseAuthException(code: 'user-not-found');
    }
    if (!user.emailVerified) {
      _pendingAuthNotice = MobileAuthNotice(
        email: email.trim(),
        message:
            'الحساب غير مؤكّد. افتح رسالة التأكيد في بريدك ثم ارجع وسجّل الدخول مرة أخرى.',
        kind: MobileAuthNoticeKind.error,
      );
      await firebase.FirebaseAuth.instance.signOut();
      await _dropReplacedAccountState(previousUid, null);
      throw firebase.FirebaseAuthException(code: 'email-not-verified');
    }
    await _dropReplacedAccountState(previousUid, user.uid);
  }

  Future<void> signUp({required String email, required String password}) async {
    final previousUid = _currentUid;
    final normalizedEmail = email.trim();
    final credential =
        await firebase.FirebaseAuth.instance.createUserWithEmailAndPassword(
      email: normalizedEmail,
      password: password,
    );
    try {
      await credential.user?.sendEmailVerification();
    } finally {
      // Never leave the unverified session standing, even when sending the
      // verification mail throws: a persisted unverified session used to
      // open the shell on next launch with every data call failing.
      try {
        await firebase.FirebaseAuth.instance.signOut();
      } catch (_) {}
      // Creating the account displaced any session that was
      // standing; its role/gate/device state must not survive for
      // the next holder, even when sending the mail failed.
      await _dropReplacedAccountState(previousUid, null);
    }
    _pendingAuthNotice = MobileAuthNotice(
      email: normalizedEmail,
      message:
          'تم إرسال رسالة تأكيدية للحساب. من فضلك افتح بريدك الإلكتروني واستكشف الرسالة، ثم ارجع وسجّل الدخول.',
      kind: MobileAuthNoticeKind.success,
    );
  }

  Future<void> signInWithGoogle() async {
    final previousUid = _currentUid;
    if (!_googleInitialized) {
      const defined = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');
      final serverClientId = defined.isEmpty
          ? '14310881484-jf8mf8hj33boe7jmc0lajp4fbi74nh12.apps.googleusercontent.com'
          : defined;
      await GoogleSignIn.instance.initialize(serverClientId: serverClientId);
      _googleInitialized = true;
    }

    final googleUser = await GoogleSignIn.instance.authenticate();
    final googleAuth = googleUser.authentication;
    final idToken = googleAuth.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw firebase.FirebaseAuthException(code: 'missing-google-id-token');
    }

    final credential = firebase.GoogleAuthProvider.credential(idToken: idToken);
    final signedIn =
        await firebase.FirebaseAuth.instance.signInWithCredential(credential);
    await _dropReplacedAccountState(previousUid, signedIn.user?.uid);
  }

  /// Device copies of account state, dropped on sign-out. Run twice:
  /// once before the push unbind (which can take seconds while still
  /// signed in) and once after Firebase sign-out, because a read that
  /// was in flight during that window would otherwise re-save the old
  /// account's profile/onboarding/preferences after the first clear.
  Future<void> _clearAccountDeviceState({String? uid}) async {
    _clearReadCaches();
    _inFlightReads.clear();
    // The platform gate carries this account's admin/suspension flags;
    // it must not answer for the next account on this device.
    _platformGate = null;
    _platformGateUid = null;
    try {
      await const ProfileStore().clearAll();
      await const OnboardingStore().clearAll();
      // Offline quiz packs carry answer keys; they leave with the
      // account. The outbox stays: those runs were really played and
      // flush when their owner signs back in.
      await QuizOfflinePackStore.instance.clearAll();
      // The pre-scoping creator draft slot has no owner: left standing
      // it would be claimed by the next account to open the creator.
      // Per-member drafts stay for their owner.
      final draftPrefs = await SharedPreferences.getInstance();
      await draftPrefs.remove(CreatorDraftStore.legacyKey);
      // The notification-preference device cache is shown as known
      // values in settings; the next account must not inherit them.
      final prefs = await SharedPreferences.getInstance();
      // This account's sync caches leave with it: the background
      // snapshot, per-game progress and secret-word progress are
      // uid-scoped, but left standing they are the previous
      // account's balances/progress sitting on a shared phone —
      // and the second clear (after Firebase sign-out) can only
      // find them by the uid captured before sign-out began.
      final ownerUid = (uid != null && uid.isNotEmpty) ? uid : _currentUid;
      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith('native_') && key.endsWith('_enabled')) {
          await prefs.remove(key);
        } else if (ownerUid != null &&
            ownerUid.isNotEmpty &&
            (key == 'qs_sync_snapshot_$ownerUid' ||
                key.startsWith('qs_game_progress_${ownerUid}_') ||
                key == 'secret_word_progress_v1_$ownerUid')) {
          await prefs.remove(key);
        }
      }
      _newestSeenNotification = null;
      _newestSeenDmByContact.clear();
    } catch (_) {
      // Clearing must never trap someone in an account they asked to leave;
      // the uid-scoped profile read still refuses another account's copy.
    }
  }

  /// A different account just replaced [previousUid] without a
  /// sign-out in between (a direct sign-in switch, an unverified
  /// sign-in signing itself back out, a sign-up displacing the
  /// session): the previous holder's confirmed role, platform gate
  /// and device copies leave with it, exactly as on sign-out,
  /// instead of surviving for the next holder to inherit. The shell
  /// also revokes on the auth change; the repository does not rely
  /// on a listener being mounted to keep roles account-scoped.
  Future<void> _dropReplacedAccountState(
      String? previousUid, String? nextUid) async {
    if (previousUid == null || previousUid.isEmpty || previousUid == nextUid) {
      return;
    }
    revokeAdminAccess(nextUid ?? '');
    await _clearAccountDeviceState(uid: previousUid);
  }

  Future<void> signOut() async {
    // Captured before anything signs out: the second device-state
    // clear runs after Firebase sign-out, when the uid is gone.
    final uid = _currentUid;
    // No expedited background pass for an account that is leaving:
    // it would wake, find nobody (or the next account) signed in,
    // and at best waste the wake-up. The periodic pass stays; it
    // no-ops signed out and serves whoever signs in next. Queued
    // events stay in the outbox for their owner either way.
    await BackgroundSyncScheduler.cancelExpedited();
    // Nothing read for this account may answer for the next one: not the
    // in-memory reads, and not what the device kept — the cached profile
    // or the onboarding answers. The creator draft stays: it is stored
    // per member now, so it can only ever be offered back to its owner,
    // and signing out no longer destroys unfinished work.
    await _clearAccountDeviceState(uid: uid);
    // Unbind this phone's push token while the Firebase user still exists:
    // both unregister calls authenticate as that user, so doing this after
    // sign-out (the old PushService.stop path) always threw and the phone
    // kept receiving the signed-out account's pushes — approval pushes
    // included — until another account happened to rebind the token.
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final token = await FirebaseMessaging.instance
            .getToken()
            .timeout(const Duration(seconds: 5));
        if (token != null && token.isNotEmpty) {
          try {
            await unregisterDeviceToken(token)
                .timeout(const Duration(seconds: 8));
          } catch (_) {}
          try {
            await AccountSecurityApi.instance
                .unregisterPushToken(token,
                    platform: Platform.isIOS ? 'ios' : 'android')
                .timeout(const Duration(seconds: 8));
          } catch (_) {}
        }
      } catch (_) {
        // Push cleanup must never trap someone in the account either.
      } finally {
        // Even if the server rows survive (offline sign-out, or
        // getToken itself failed), deleting the token makes them
        // stale: FCM answers UNREGISTERED and the senders prune them.
        // The next sign-in mints and registers a fresh token. This
        // used to sit after getToken in the same try, so a getToken
        // timeout skipped the deletion entirely.
        try {
          await FirebaseMessaging.instance
              .deleteToken()
              .timeout(const Duration(seconds: 5));
        } catch (_) {}
      }
    }
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {
      // An email-only user may have no Google session to end; that must
      // not stop the Firebase sign-out below (the button looked dead).
    }
    await firebase.FirebaseAuth.instance.signOut();
    // Second clear: anything an in-flight read re-saved while the
    // unbind above was still signed in leaves now.
    await _clearAccountDeviceState(uid: uid);
    // Pushed admin routes outlive the shell swap on the root navigator;
    // this closes them (and their sheets) with the account.
    revokeAdminAccess('');
  }

  /// Verifies Firebase and lets the server resolve the legacy QuizSpace UID.
  /// The app never rewrites users.uid and never uses a service-role key.
  PlatformGate? _platformGate;

  /// The account [_platformGate] was read for. The repository outlives
  /// sign-outs and direct account switches, so the gate is only ever
  /// handed back to the account it describes — a previous admin's
  /// maintenance bypass (or a previous member's suspension) must never
  /// be applied to whoever signs in next on a shared phone.
  String? _platformGateUid;

  /// The server's latest word on whether the signed-in account is an
  /// admin (`users.is_admin` — the only admin flag the server has; there
  /// is no super-admin field to read). The confirmed flag is true only
  /// when a server answer said so (profile bootstrap, platform gate, an
  /// admin action accepted or refused as `admin_required`); a sign-out
  /// or a direct account switch records an unconfirmed revocation
  /// instead, so admin screens already on the navigation stack close at
  /// once without the shell mistaking "not asked yet" for "member".
  /// Null until the first answer of either kind.
  final ValueNotifier<({String uid, bool isAdmin, bool confirmed})?>
      adminAccess = ValueNotifier(null);

  /// Records a server-confirmed role for [uid]. A late answer for an
  /// account that is no longer signed in is dropped: it must not hand
  /// the previous account's role to whoever holds the phone now.
  void noteAdminAccess(String uid, bool isAdmin) {
    // Fail closed once auth is ready (see [roleAnswerApplies]): a
    // late answer landing after sign-out, or stamped with no account
    // at all, must not resurrect the previous holder's admin access.
    if (!roleAnswerApplies(
        answerUid: uid, currentUid: _currentUid, authReady: _authReady)) {
      return;
    }
    adminAccess.value = (uid: uid, isAdmin: isAdmin, confirmed: true);
  }

  /// Closes every open admin screen without claiming a role answer:
  /// sign-out and account switch revoke first and ask later.
  void revokeAdminAccess(String uid) {
    adminAccess.value = (uid: uid, isAdmin: false, confirmed: false);
  }

  /// The confirmed role for the signed-in account, or null when no
  /// server answer for this account has landed yet. Doors that open
  /// admin screens read this, never a cached profile.
  bool? get confirmedAdminAccess => confirmedAdminFor(
      state: adminAccess.value, currentUid: _currentUid, authReady: _authReady);

  /// The last platform gate bootstrap (or [loadPlatformGate]) reported
  /// for the currently signed-in account. Null until the first read
  /// lands for this account; the shell fails closed on a bootstrap
  /// failure that is not a plain loss of connection.
  PlatformGate? get lastPlatformGate {
    // Signed out is not "whoever the gate described": once auth is
    // ready the gate answers only for the account it was read for,
    // so a previous admin's maintenance bypass (or a previous
    // member's suspension) cannot be handed to a signed-out phone or
    // the next holder.
    if (!roleAnswerApplies(
        answerUid: _platformGateUid ?? '',
        currentUid: _currentUid,
        authReady: _authReady)) {
      return null;
    }
    return _platformGate;
  }

  /// Stamped with the account that asked, captured before the request:
  /// stamping whoever is signed in when the answer lands handed one
  /// account's admin bypass (or suspension) to the next on a shared
  /// phone when the switch happened mid-flight.
  void _rememberPlatformGate(PlatformGate gate, String? ownerUid) {
    if (ownerUid == null || ownerUid.isEmpty || _currentUid != ownerUid) {
      return;
    }
    _platformGate = gate;
    _platformGateUid = ownerUid;
  }

  /// Maintenance + suspension, fresh from the server. The gate screens'
  /// retry door calls this; a failure throws and the screen keeps its
  /// honest state instead of pretending the platform reopened.
  Future<PlatformGate> loadPlatformGate() async {
    final uid = _currentUid;
    final payload = await _invokeParity('platform_gate',
        failure: 'تعذر التأكد من حالة المنصة دلوقتي. جرّب تاني.');
    final gate = _asMap(payload['platform']);
    if (gate == null) {
      throw const MobileSessionException(
          'تعذر التأكد من حالة المنصة دلوقتي. جرّب تاني.');
    }
    final parsed = PlatformGate.fromMap(gate);
    if (uid != null && uid.isNotEmpty && _currentUid != uid) {
      // The account changed while the gate was being read: this
      // answer describes the previous holder, and returning it would
      // let the new account's shell apply the old one's admin bypass
      // or suspension. The new account reads its own gate.
      throw const MobileSessionException(
          'تبدّل الحساب أثناء التأكد من حالة المنصة. جرّب تاني.',
          transient: true);
    }
    _rememberPlatformGate(parsed, uid);
    if (uid != null && uid.isNotEmpty) noteAdminAccess(uid, parsed.isAdmin);
    return parsed;
  }

  /// Members matching a name or @handle, for the global search sheet.
  /// Privacy and blocks are the server's call; an empty/short query
  /// answers empty without a request.
  Future<List<MemberSearchHit>> searchMembers(String query) async {
    if (query.trim().replaceFirst(RegExp(r'^@'), '').length < 2) {
      return const [];
    }
    final payload = await _invokeParity('member_search',
        extra: {'query': query.trim()},
        failure: 'تعذر البحث عن الأعضاء دلوقتي. جرّب تاني.');
    return _asListOfMaps(payload['members'])
        .map(MemberSearchHit.fromMap)
        .where((member) => member.uid.isNotEmpty)
        .toList(growable: false);
  }

  /// Whether an @handle is free for this account, with the reason.
  Future<HandleCheck> checkHandle(String handle) async {
    final payload = await _invokeParity('handle_check',
        extra: {'handle': qsNormalizeHandle(handle)},
        failure: 'تعذر التأكد من المعرف دلوقتي. جرّب تاني.');
    return HandleCheck.fromMap(payload);
  }

  /// The onboarding tour's server record (the web guide's intro tabs).
  /// Throws not_available until the Depth-3B migration lands; the tour
  /// then runs on its local progress alone.
  Future<List<String>> loadGuideIntroTabs() async {
    final payload = await _invokeParity('guide_progress',
        failure: 'تعذر تحميل تقدم الجولة.');
    final progress = _asMap(payload['progress']) ?? const {};
    final tabs = progress['intro_tabs'];
    return tabs is List
        ? tabs.map((tab) => tab.toString()).toList(growable: false)
        : const [];
  }

  Future<void> markGuideShown(String tab) async {
    await _invokeParity('guide_mark',
        extra: {'tab': tab}, failure: 'تعذر حفظ تقدم الجولة.');
  }

  Future<ReferralStatus> loadReferralStatus() async {
    final payload = await _invokeParity('referral_status',
        failure: 'تعذر تحميل بيانات الإحالة دلوقتي. جرّب تاني.');
    return ReferralStatus.fromMap(payload);
  }

  Future<ReferralAttachResult> attachReferral(String code) async {
    final payload = await _invokeParity('referral_attach',
        extra: {'code': code.trim()},
        failure: 'تعذر تسجيل الإحالة دلوقتي. جرّب تاني.');
    return ReferralAttachResult.fromMap(payload);
  }

  /// Streak + brain challenge + happy hour in one read.
  Future<MotivationStatus> loadMotivationStatus() async {
    final payload = await _invokeParity('motivation_status',
        failure: 'تعذر تحميل حالة الحافز دلوقتي. جرّب تاني.');
    final motivation = _asMap(payload['motivation']);
    if (motivation == null) {
      throw const MobileSessionException(
          'تعذر تحميل حالة الحافز دلوقتي. جرّب تاني.');
    }
    return MotivationStatus.fromMap(motivation);
  }

  Future<BrainSubmitResult> submitBrainChallenge(String answer) async {
    final payload = await _invokeParity('brain_submit',
        extra: {'answer': answer.trim()},
        failure: 'تعذر تسجيل إجابتك دلوقتي. جرّب تاني.');
    return BrainSubmitResult.fromMap(_asMap(payload['result']) ?? const {});
  }

  Future<StreakCheckInResult> checkInStreak() async {
    final payload = await _invokeParity('streak_checkin',
        failure: 'تعذر تسجيل حضور اليوم دلوقتي. جرّب تاني.');
    return StreakCheckInResult.fromMap(_asMap(payload['result']) ?? const {});
  }

  Future<SeasonBoard> loadSeasonLeaderboard() async {
    final payload = await _invokeParity('season_leaderboard',
        failure: 'تعذر تحميل لوحة الموسم دلوقتي. جرّب تاني.');
    return SeasonBoard.fromMap(payload);
  }

  Future<void> enrollInSeason(String seasonId) async {
    await _invokeParity('season_enroll',
        extra: {'season_id': seasonId},
        failure: 'تعذر الانضمام للموسم دلوقتي. جرّب تاني.');
  }

  /// The «لك» ranking signals: own completions, bookmarks, follows.
  Future<ExploreSignals> loadExploreSignals() async {
    final payload = await _invokeParity('explore_signals',
        failure: 'تعذر تحميل إشارات التخصيص.');
    return ExploreSignals.fromMap(payload);
  }

  Future<void> prepareDataSession() async {
    final payload = await _invokeMobileSession();
    final appUid = (payload['app_user_uid'] ?? '').toString().trim();
    if (appUid.isEmpty || _asMap(payload['profile']) == null) {
      throw const MobileSessionException(
          'تعذر تجهيز بيانات حساب QuizSpace الآن. حاول مرة أخرى.');
    }
  }

  static const _profileStore = ProfileStore();

  Future<ProfileModel> loadOwnProfile() async {
    // Captured before the request: the envelope is filed under whoever
    // asked, never whoever is signed in when the answer lands.
    final uid = _currentUid;
    final payload = await _invokeMobileSession();
    final gate = _asMap(payload['platform']);
    if (gate != null) {
      _rememberPlatformGate(PlatformGate.fromMap(gate), uid);
    } else {
      // Bootstrap without the platform gate must not read as "platform
      // open": ask for the gate explicitly and let a failure surface,
      // so the shell can fail closed instead of waving a suspended or
      // maintenance-blocked account through.
      await loadPlatformGate();
    }
    final profile = _profileFromPayload(payload);
    if (profile == null) {
      throw const MobileSessionException(
          'بيانات الحساب غير مكتملة. حاول مرة أخرى.');
    }
    if (uid != null && uid.isNotEmpty && _currentUid != uid) {
      // The account changed while this profile was being read.
      // Returning it would draw the previous holder's plan, admin
      // flag and suspension for the new account — and callers that
      // re-note the role under the current uid would hand the old
      // account's admin access to whoever signed in next. The new
      // account reads its own profile.
      throw const MobileSessionException(
          'تبدّل الحساب أثناء تحميل بيانات الحساب. جرّب تاني.',
          transient: true);
    }
    if (uid != null && uid.isNotEmpty) {
      noteAdminAccess(uid, profile.isAdmin);
      // The profile just read is the freshest role answer: fold it
      // into the remembered gate so a demotion (or a fresh
      // suspension) also ends the maintenance/suspension bypass a
      // gate copy read moments earlier still carried.
      if (_platformGateUid == uid && _platformGate != null) {
        _platformGate = _platformGate!.copyWith(
            isAdmin: profile.isAdmin, isSuspended: profile.isSuspended);
      }
    }
    // The device keeps what the server just said, so the next cold start has
    // something true to draw while it asks again.
    final envelope = _asMap(payload['profile']);
    final appUid = (payload['app_user_uid'] ?? '').toString().trim();
    if (envelope != null && uid != null && uid.isNotEmpty) {
      await _profileStore.save({
        'app_user_uid': appUid,
        'owner_uid': uid,
        'profile': envelope,
      });
    }
    return profile;
  }

  /// Background read-state refresh: everything opening the app draws
  /// first, re-read from the server into the device caches while the
  /// app is closed, so the next open finds it already synced instead
  /// of starting to sync then. Each read fails soft on its own; the
  /// return is how many landed. Profile carries the plan, my quizzes
  /// and completions; game progress caches per game; the snapshot
  /// keeps balances and unread counts beside them.
  Future<int> refreshReadStateCaches() async {
    final uid = _currentUid;
    if (uid == null || uid.isEmpty) return 0;
    var landed = 0;
    Future<void> attempt(Future<void> Function() read) async {
      // Account switched mid-refresh: reads now answer for the new
      // account and must not be cached under the old one's keys.
      if (_currentUid != uid) return;
      try {
        await read();
        if (_currentUid == uid) landed++;
      } catch (_) {}
    }

    // Merge into the previous snapshot instead of replacing it: a
    // pass where only some reads land must not erase the fields the
    // last complete pass stored, and a pass where none land must
    // not stamp a fresh at_ms over an empty shell.
    final snapshot = <String, dynamic>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final raw = prefs.getString('qs_sync_snapshot_$uid');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          snapshot.addAll(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
    // Older passes fetched the whole Cosmo history (up to 200
    // messages) into the snapshot, but nothing ever read those keys
    // back — the Cosmo screen loads history live — so drop them
    // instead of re-saving the bloat every pass.
    snapshot
      ..remove('cosmo_conversation_id')
      ..remove('cosmo_messages');
    var snapshotLanded = 0;

    // Every read is independent (distinct server actions, distinct
    // cache keys / snapshot fields), so run them a few at a time
    // instead of one after another; each still fails soft on its
    // own through [attempt].
    final reads = <Future<void> Function()>[
      () async => loadOwnProfile(),
      for (final game in const [
        'cosmic_match',
        'word_hunter',
        'missing_letters',
        'sequence_challenge',
      ])
        () async => loadGameProgress(game),
      () async {
        final progress = await loadSecretWordProgress();
        if (progress != null && _currentUid == uid) {
          await SecretWordProgressStore().save(uid, progress);
        }
      },
      () async {
        final balance = await loadRewardBalance();
        snapshot['coins'] = balance.coins;
        snapshotLanded++;
        snapshot['stars'] = balance.stars;
        if (balance.points != null) snapshot['points'] = balance.points;
      },
      () async {
        snapshot['unread_notifications'] = await loadUnreadNotificationCount();
        snapshotLanded++;
      },
      () async {
        snapshot['unread_messages'] = await loadDmUnreadCount();
        snapshotLanded++;
      },
    ];
    var nextRead = 0;
    Future<void> worker() async {
      while (nextRead < reads.length) {
        await attempt(reads[nextRead++]);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    if (_currentUid == uid && snapshotLanded > 0) {
      snapshot['at_ms'] = DateTime.now().millisecondsSinceEpoch;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('qs_sync_snapshot_$uid', jsonEncode(snapshot));
      } catch (_) {}
    }
    return landed;
  }

  /// The last background snapshot for the signed-in account, if any:
  /// balances, unread counts and the Cosmo conversation as the server
  /// last reported them, with `at_ms` saying when.
  Future<Map<String, dynamic>?> cachedSyncSnapshot() async {
    final uid = _currentUid;
    if (uid == null || uid.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final raw = prefs.getString('qs_sync_snapshot_$uid');
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// Writes the device's copy without a network read. Tests seed a cold start
  /// with it; nothing in the app calls it.
  @visibleForTesting
  Future<void> debugSeedProfileCache(Map<String, dynamic> envelope) =>
      _profileStore.save(envelope);

  /// The last profile this device was given, or null on a device that has never
  /// had one. It is the server's own answer, not a guess: the plan, the name and
  /// the counts are what the last read returned.
  Future<ProfileModel?> cachedOwnProfile() async {
    final stored = await _profileStore.load(ownerUid: _currentUid);
    if (stored == null) return null;
    // The account may have switched while the device copy was being
    // read: a copy stamped for another holder (its plan, admin flag
    // and suspension included) never answers for this one. A copy
    // with no stamp is the cold-start shape and stands.
    final ownerUid = (stored['owner_uid'] ?? '').toString().trim();
    final current = _currentUid;
    if (ownerUid.isNotEmpty &&
        current != null &&
        current.isNotEmpty &&
        ownerUid != current) {
      return null;
    }
    return _profileFromPayload(stored);
  }

  ProfileModel? _profileFromPayload(Map<String, dynamic> payload) {
    final appUid = (payload['app_user_uid'] ?? '').toString().trim();
    final envelope = _asMap(payload['profile']);
    if (appUid.isEmpty || envelope == null) return null;
    final user = _asMap(envelope['user']) ?? <String, dynamic>{};
    // A user row naming a different account must not lend its
    // admin/premium/suspension flags to this one.
    if (!profileRowMatchesAccount(appUid, user)) return null;
    return ProfileModel.fromMaps(
      id: appUid,
      user: user,
      quizzes: _asListOfMaps(envelope['quizzes']),
      completions: _asListOfMaps(envelope['completions']),
    );
  }

  /// The categories page's browse read: the same public list the tracks
  /// are grouped from, allowed a five-minute memory copy because track
  /// membership does not change minute to minute. Search and discover
  /// keep using [loadPublicQuizzes] directly and always read live.
  /// Creating, editing or deleting a quiz drops the copy.
  /// One page of the categories browse read. The first page (40, the
  /// server's page ceiling) may come from the five-minute memory copy;
  /// «عرض المزيد» pages always read live at their offset.
  Future<List<QuizModel>> loadCategoryQuizzes({int offset = 0}) async {
    if (offset == 0) {
      final cached = _categoryQuizzesCache;
      if (cached != null && _cacheFresh(cached.at, cached.uid)) {
        return cached.quizzes;
      }
    }
    // Captured before the read, like the offers/catalog stamps: a
    // copy stamped with whoever is signed in when it lands would
    // serve the previous account's list to the next holder.
    final ownerUid = _currentUid ?? '';
    final quizzes = await loadPublicQuizzes(limit: 40, offset: offset);
    if (offset == 0 && ownerUid.isNotEmpty && (_currentUid ?? '') == ownerUid) {
      _categoryQuizzesCache =
          (uid: ownerUid, at: DateTime.now(), quizzes: quizzes);
    }
    return quizzes;
  }

  Future<List<QuizModel>> loadPublicQuizzes(
      {String search = '',
      String category = '',
      String tag = '',
      int limit = 20,
      int offset = 0}) async {
    final payload = await _invokeMobileSession(
      action: 'public_quizzes',
      extra: {
        'search': search.trim().substring(
            0, search.trim().length > 120 ? 120 : search.trim().length),
        'category': category.trim().substring(
            0, category.trim().length > 80 ? 80 : category.trim().length),
        'tag': tag
            .trim()
            .substring(0, tag.trim().length > 60 ? 60 : tag.trim().length),
        'limit': limit.clamp(1, 40),
        'offset': offset < 0 ? 0 : offset,
      },
    );
    // One row per quiz id, first wins: a duplicated server row would
    // otherwise crash Discover on duplicate Hero tags / ValueKeys.
    final seen = <String>{};
    return _asListOfMaps(payload['quizzes'])
        .map(QuizModel.fromMap)
        .where((item) => item.id.isNotEmpty && seen.add(item.id))
        .toList(growable: false);
  }

  /// Deletes a quiz the member owns. The server decides whether this account may:
  /// it deletes only where the quiz's creator is the caller, and answers false
  /// otherwise, so the app never deletes on its own authority.
  Future<bool> deleteQuiz(String quizId) async {
    final payload = await _invokeMobileSession(
        action: 'delete_quiz', extra: {'quiz_id': quizId});
    if (payload['deleted'] == true) _categoryQuizzesCache = null;
    return payload['deleted'] == true;
  }

  /// An admin removing a quiz that is not theirs, through the same server
  /// function the website calls. The admin flag is the server's to read, and the
  /// delete leaves the same audit row the website's leaves.
  Future<bool> adminDeleteQuiz(String quizId) async {
    final payload = await _invokeAdmin('admin_delete_quiz',
        extra: {'quiz_id': quizId.trim()},
        failure: 'تعذر حذف الاختبار دلوقتي. جرّب تاني.');
    if (payload['deleted'] == true) _categoryQuizzesCache = null;
    return payload['deleted'] == true;
  }

  Future<QuizDetailModel> loadQuizDetails(String quizId) async {
    final normalizedQuizId = quizId.trim();
    if (normalizedQuizId.isEmpty) {
      throw const MobileSessionException('رقم الاختبار غير صحيح.');
    }
    try {
      final payload = await _invokeMobileSession(
          action: 'quiz_detail', quizId: normalizedQuizId);
      final quiz = _asMap(payload['quiz']);
      if (quiz == null) {
        throw const MobileSessionException('بيانات الاختبار غير مكتملة.');
      }
      // Entering a quiz pulls its questions and answers onto the phone
      // at once, in the background, so it can be solved later or
      // offline and checked immediately (Youssef, 2026-12-20).
      // Daily quizzes are the exception: server-only, no pack.
      if (!normalizedQuizId.toLowerCase().startsWith('daily-')) {
        unawaited(_prefetchQuizOfflinePack(normalizedQuizId));
      }
      return QuizDetailModel.fromMap(quiz);
    } on OfflineNetworkException {
      final uid = _currentUid;
      if (uid != null &&
          uid.isNotEmpty &&
          !normalizedQuizId.toLowerCase().startsWith('daily-')) {
        final pack =
            await QuizOfflinePackStore.instance.load(normalizedQuizId, uid);
        if (pack != null) return QuizDetailModel.fromMap(pack.quiz);
      }
      rethrow;
    }
  }

  /// Fetches and stores the entered quiz with its key. Fail-soft: a
  /// pack that cannot be fetched (an older server without the action,
  /// a connection that just dropped) simply means this quiz stays
  /// online-only, exactly as before.
  Future<void> _prefetchQuizOfflinePack(String quizId) {
    // Keyed by account too: a fetch started for the previous
    // account must not stand in for this one's pack.
    final key = '${_currentUid ?? ''}:$quizId';
    final running = _packFetches[key];
    if (running != null) return running;
    final future = _fetchQuizOfflinePack(quizId).whenComplete(() {
      _packFetches.remove(key);
    });
    _packFetches[key] = future;
    return future;
  }

  Future<void> _fetchQuizOfflinePack(String quizId) async {
    final uid = _currentUid;
    if (uid == null || uid.isEmpty) return;
    try {
      final payload = await _invokeMobileSession(
          action: 'quiz_offline_pack', quizId: quizId);
      final quiz = _asMap(payload['quiz']);
      if (quiz == null) return;
      // Signed out (or switched) while fetching: saving now would
      // resurrect an answer key after sign-out cleared them, or
      // file the new account's pack under the old account.
      if (_currentUid != uid) return;
      // A pack with no key at all (the server's keyless fallback since
      // the answers cutover, when the pack RPC cannot answer) must not
      // overwrite a good pack already on the phone: offline verdicts
      // would silently stop working for a quiz already entered. An
      // all-essay quiz legitimately has no objective key.
      final questions = quiz['questions'];
      if (questions is List && questions.isNotEmpty) {
        var objective = 0;
        var keyed = 0;
        for (final raw in questions) {
          if (raw is! Map) continue;
          final type = (raw['type'] ?? 'mcq').toString().toLowerCase();
          if (type == 'essay') continue;
          objective++;
          final key = raw['correctIndex'] ?? raw['correct_index'];
          if (key is num && key >= 0) keyed++;
        }
        if (objective > 0 && keyed == 0) return;
      }
      await QuizOfflinePackStore.instance.save(QuizOfflinePack(
        quizId: quizId,
        ownerUid: uid,
        fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
        quiz: quiz,
      ));
    } catch (_) {}
  }

  Future<QuizDetailModel> createQuiz({
    required String title,
    required String description,
    required String category,
    required List<Map<String, dynamic>> questions,
    int timeLimit = 0,
    String essayGradingMode = 'manual',
    String coverUrl = '',

    /// Create-for-class: when set, the quiz routes to this classroom
    /// (the web creator's destination picker). The server checks the
    /// classroom is the maker's own.
    String? classroomId,
  }) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.length < 2 || normalizedTitle.length > 160) {
      throw const MobileSessionException(
          'اسم الاختبار لازم يكون بين حرفين و160 حرفًا.');
    }
    if (questions.isEmpty || questions.length > 200) {
      throw const MobileSessionException(
          'الاختبار لازم يحتوي من سؤال واحد إلى 200 سؤال.');
    }
    final payload = await _invokeMobileSession(
      action: 'create_quiz',
      extra: {
        'title': normalizedTitle,
        'description': description.trim(),
        'category': category.trim().isEmpty ? 'عام' : category.trim(),
        'questions': questions,
        'time_limit': timeLimit.clamp(0, 86400),
        'essay_grading_mode': essayGradingMode == 'ai' ? 'ai' : 'manual',
        if (coverUrl.trim().isNotEmpty) 'cover_url': coverUrl.trim(),
        if (classroomId != null && classroomId.trim().isNotEmpty)
          'classroom_id': classroomId.trim(),
      },
    );
    final quiz = _asMap(payload['quiz']);
    if (quiz == null) throw const MobileSessionException('تعذر حفظ الاختبار.');
    _categoryQuizzesCache = null;
    return QuizDetailModel.fromMap(quiz);
  }

  /// The quiz as its maker left it, answer key included, so the creator screen
  /// can open already filled. The server answers this for the quiz's own maker
  /// (and for an admin); anyone else is refused there, not here.
  Future<QuizDetailModel> loadQuizEditDraft(String quizId) async {
    final normalized = quizId.trim();
    if (normalized.isEmpty) {
      throw const MobileSessionException('رقم الاختبار غير صحيح.');
    }
    try {
      final payload = await _invokeMobileSession(
          action: 'quiz_edit_draft', quizId: normalized);
      final quiz = _asMap(payload['quiz']);
      if (quiz == null) {
        throw const MobileSessionException('تعذر فتح الاختبار للتعديل.');
      }
      return QuizDetailModel.fromMap(quiz);
    } on MobileSessionException catch (error) {
      throw _ownerRefusal(error);
    }
  }

  /// The server's refusals, in words a member reads. The code it sends is for
  /// the app, not for the screen.
  MobileSessionException _ownerRefusal(MobileSessionException error) {
    if (error.message == 'not_owner') {
      return const MobileSessionException(
          'الاختبار ده مش من اختباراتك، فمش هينفع تعدله.');
    }
    if (error.message == 'quiz_not_found') {
      return const MobileSessionException('الاختبار ده مش موجود، يمكن اتحذف.');
    }
    return error;
  }

  /// Saves a maker's edit of their own quiz. The server applies the patch only
  /// when the quiz's creator is the caller, so this cannot change someone
  /// else's quiz however it is called.
  Future<QuizDetailModel> updateOwnQuiz({
    required String quizId,
    required String title,
    required String description,
    required String category,
    required List<Map<String, dynamic>> questions,
    int? timeLimit,
    String? essayGradingMode,
    String? coverUrl,
  }) async {
    final normalizedQuizId = quizId.trim();
    if (normalizedQuizId.isEmpty) {
      throw const MobileSessionException('رقم الاختبار غير صحيح.');
    }
    final normalizedTitle = title.trim();
    if (normalizedTitle.length < 2 || normalizedTitle.length > 160) {
      throw const MobileSessionException(
          'اسم الاختبار لازم يكون بين حرفين و160 حرفًا.');
    }
    if (questions.isEmpty || questions.length > 200) {
      throw const MobileSessionException(
          'الاختبار لازم يحتوي من سؤال واحد إلى 200 سؤال.');
    }
    try {
      final payload = await _invokeMobileSession(
        action: 'update_quiz',
        quizId: normalizedQuizId,
        extra: {
          'patch': {
            'title': normalizedTitle,
            'description': description.trim(),
            'category': category.trim().isEmpty ? 'عام' : category.trim(),
            'questions': questions,
            if (timeLimit != null) 'time_limit': timeLimit.clamp(0, 86400),
            if (essayGradingMode != null)
              'essay_grading_mode': essayGradingMode == 'ai' ? 'ai' : 'manual',
            if (coverUrl != null) 'cover_url': coverUrl.trim(),
          },
        },
      );
      final quiz = _asMap(payload['quiz']);
      if (quiz == null) throw const MobileSessionException('تعذر حفظ التعديل.');
      _categoryQuizzesCache = null;
      return QuizDetailModel.fromMap(quiz);
    } on MobileSessionException catch (error) {
      throw _ownerRefusal(error);
    }
  }

  /// The site's own review payload, read after an attempt is stored: the key for
  /// each question, and which questions are essays. The phone never keeps a key
  /// of its own, so this is where a finished attempt is scored against the
  /// server's answer rather than a local guess.
  Future<QuizReviewModel> loadQuizReview(String quizId,
      {String? attemptId}) async {
    final normalized = quizId.trim();
    if (normalized.isEmpty) {
      throw const MobileSessionException('رقم الاختبار غير صحيح.');
    }
    final payload = await _invokeMobileSession(
      action: 'quiz_review',
      quizId: normalized,
      extra: {
        if (attemptId != null && attemptId.isNotEmpty) 'attempt_id': attemptId
      },
    );
    final review = _asMap(payload['review']);
    if (review == null) {
      throw const MobileSessionException('تعذر قراءة تصحيح المحاولة.');
    }
    return QuizReviewModel.fromMap(review);
  }

  /// Hands the phone a signed URL for its own folder in the extraction bucket.
  ///
  /// The app has no Supabase session, so it cannot write to storage directly.
  /// The server checks the type and the 12 MB cap the web flow uses and signs
  /// one path under this user's uid; the bytes then go straight from the phone
  /// to storage.
  Future<Map<String, dynamic>> requestExtractionUpload({
    required String fileName,
    required String mimeType,
    required int byteSize,
  }) async {
    final payload = await _invokeMobileSession(
      action: 'extraction_upload_url',
      extra: {
        'file_name': fileName,
        'mime_type': mimeType,
        'byte_size': byteSize,
      },
    );
    final upload = _asMap(payload['upload']);
    if (upload == null) {
      throw const MobileSessionException(
          'تعذر تجهيز رفع الملف. حاول مرة أخرى.');
    }
    return upload;
  }

  /// Partial profile update: only the fields passed are sent, and the
  /// server validates each one (image URLs must sit in the avatars bucket
  /// under this account's own prefix; a frame must be owned). An empty
  /// [photoUrl]/[coverUrl] clears that image; an empty [activeFrameId]
  /// unequips the frame. The returned user row is folded into the device
  /// cache so a cold start draws the new cover/frame/photo at once.
  Future<Map<String, dynamic>> updateOwnProfile({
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
    bool? socialVisible,
  }) async {
    final extra = <String, dynamic>{
      if (name != null) 'name': name.trim(),
      if (customId != null) 'custom_id': qsNormalizeHandle(customId),
      if (bio != null) 'bio': bio.trim(),
      if (location != null) 'location': location.trim(),
      if (photoUrl != null) 'photo_url': photoUrl.trim(),
      if (coverUrl != null) 'cover_url': coverUrl.trim(),
      if (activeFrameId != null) 'active_frame_id': activeFrameId.trim(),
      if (activeQuizFrameId != null)
        'active_quiz_frame_id': activeQuizFrameId.trim(),
      if (gender != null) 'gender': gender.trim(),
      if (birthdate != null) 'birthdate': birthdate.trim(),
      if (onboarded != null) 'onboarded': onboarded,
      if (socialVisible != null) 'social_visible': socialVisible,
    };
    if (extra.isEmpty) {
      throw const MobileSessionException(
          'مفيش حاجة تتعدّل. غيّر حاجة الأول وبعدين احفظ.');
    }
    final uid = _currentUid;
    final payload =
        await _invokeMobileSession(action: 'update_profile', extra: extra);
    final user = _asMap(payload['user']);
    if (user == null) {
      throw const MobileSessionException('تعذر حفظ بيانات البروفايل.');
    }
    // Filed under the account that edited, even if the phone switched
    // accounts while the save was in flight.
    await _profileStore.mergeUser(user, ownerUid: uid);
    return user;
  }

  /// Equips an owned frame on the account — the one equip door, shared by
  /// the profile frame picker and the store (Slice D). Ownership is the
  /// server's call, with the web's rule (active inventory, rentals not
  /// expired, the two free frames exempt); a frame the account does not
  /// own comes back as an Arabic refusal, never a silent no-op. Returns
  /// the frame id now equipped.
  Future<String> equipFrame(String frameId) async {
    final id = frameId.trim();
    if (id.isEmpty) {
      throw const MobileSessionException(
          'اختر إطارًا الأول، أو شيل الإطار الحالي من «من غير إطار».');
    }
    final user = await updateOwnProfile(activeFrameId: id);
    return (user['active_frame_id'] ?? id).toString();
  }

  /// Takes the equipped frame off. Returns the empty frame id.
  Future<String> unequipFrame() async {
    final user = await updateOwnProfile(activeFrameId: '');
    return (user['active_frame_id'] ?? '').toString();
  }

  /// Equips a quiz-card frame through the same server rule the web uses:
  /// aurora/cyber/crystal need an active membership, electric/solar need
  /// owned inventory or an included-frame claim. A refusal comes back as
  /// the server's Arabic reason, never a silent no-op.
  Future<String> equipQuizFrame(String frameId) async {
    final id = frameId.trim();
    if (id.isEmpty) {
      throw const MobileSessionException(
          'اختر إطار بطاقات الأول، أو شيل الإطار الحالي من «من غير إطار».');
    }
    final user = await updateOwnProfile(activeQuizFrameId: id);
    return (user['active_quiz_frame_id'] ?? id).toString();
  }

  /// Takes the quiz-card frame off. Returns the empty frame id.
  Future<String> unequipQuizFrame() async {
    final user = await updateOwnProfile(activeQuizFrameId: '');
    return (user['active_quiz_frame_id'] ?? '').toString();
  }

  /// Hands the phone a signed URL for its own prefix in the avatars
  /// bucket, mirroring [requestExtractionUpload]: the server checks the
  /// kind, the image type and the size cap, and signs one path only this
  /// account may write. The bytes then go straight to storage through
  /// [uploadProfileImageBytes], and the profile is pointed at the public
  /// URL with [updateOwnProfile] — until that save lands, the old image
  /// stays exactly as it was.
  Future<ProfileImageUpload> requestProfileImageUpload({
    required ProfileImageKind kind,
    required String mimeType,
    required int byteSize,
  }) async {
    final Map<String, dynamic> payload;
    try {
      payload = await _invokeMobileSession(
        action: 'profile_image_upload_url',
        extra: {
          'kind': kind.wireName,
          'mime_type': mimeType,
          'byte_size': byteSize,
        },
      );
    } on MobileSessionException catch (error) {
      // A server that predates this action answers with its generic
      // refusal. Say what is true and what to do: the current image is
      // untouched and trying again later is the next step.
      if (error.message == 'تعذر تأمين جلسة QuizSpace.') {
        throw const MobileSessionException(
          'رفع الصور لسه بيتفعّل على السيرفر. صورتك الحالية زي ما هي، جرّب تاني بعد شوية.',
        );
      }
      rethrow;
    }
    final upload = _asMap(payload['upload']);
    if (upload == null) {
      throw const MobileSessionException(
          'تعذر تجهيز رفع الصورة. حاول مرة أخرى.');
    }
    final parsed = ProfileImageUpload.fromMap(kind, upload);
    if (!parsed.isUsable) {
      throw const MobileSessionException(
          'تعذر تجهيز رفع الصورة. حاول مرة أخرى.');
    }
    return parsed;
  }

  /// Uploads prepared profile-image bytes to the signed slot, in chunks
  /// so the header can show real progress, over the pinned transport.
  /// [isCancelled] is polled between chunks; cancelling closes the
  /// connection and throws, leaving the profile on its old image.
  Future<void> uploadProfileImageBytes({
    required ProfileImageUpload upload,
    required Uint8List bytes,
    required String mimeType,
    void Function(double fraction)? onProgress,
    bool Function()? isCancelled,
  }) async {
    AppIntegrityGuard.ensureGenuine();
    if (bytes.isEmpty) {
      throw const MobileSessionException(
          'الصورة فاضية. اختر صورة تانية وجرّب.');
    }
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 10));
    try {
      final request = await client
          .putUrl(Uri.parse(upload.signedUrl))
          .timeout(const Duration(seconds: 15));
      request.headers
        ..set(HttpHeaders.contentTypeHeader, mimeType)
        ..set('x-upsert', 'false')
        ..set(HttpHeaders.cacheControlHeader, 'max-age=31536000');
      request.contentLength = bytes.length;
      const chunkSize = 64 * 1024;
      var sent = 0;
      while (sent < bytes.length) {
        if (isCancelled?.call() == true) {
          throw const MobileSessionException(
              'اتلغى الرفع. صورتك الحالية زي ما هي.');
        }
        final end = math.min(sent + chunkSize, bytes.length);
        request.add(bytes.sublist(sent, end));
        sent = end;
        onProgress?.call(sent / bytes.length);
        await request.flush().catchError((Object _) {});
      }
      final response =
          await request.close().timeout(const Duration(seconds: 120));
      await response.drain<void>();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const MobileSessionException(
            'تعذر رفع الصورة. اتأكد من الاتصال وحاول مرة أخرى، صورتك الحالية ما اتغيرتش.');
      }
      onProgress?.call(1);
    } on MobileSessionException {
      rethrow;
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    } on HandshakeException {
      throw const MobileSessionException(pinnedTransportMessage);
    } on TimeoutException {
      throw const MobileSessionException(
          'رفع الصورة اتأخر. جرّب اتصالًا أفضل، صورتك الحالية ما اتغيرتش.');
    } on SocketException {
      throw const MobileSessionException(
          'تعذر رفع الصورة. اتأكد من الاتصال وحاول مرة أخرى.');
    } finally {
      client.close(force: true);
    }
  }

  // --- Parity Depth-2: quiz cover, question rating, error bank, smart
  // review, verification badges. Typed server codes become Arabic through
  // _invokeParity, the same door as the earlier packs.

  /// A signed slot for one quiz cover, mirroring the profile cover upload.
  /// Fail-soft at the call site: a refused cover never blocks publishing.
  Future<ProfileImageUpload> requestQuizCoverUpload({
    required String mimeType,
    required int byteSize,
  }) async {
    final payload = await _invokeParity(
      'quiz_cover_upload_url',
      extra: {'mime_type': mimeType, 'byte_size': byteSize},
      failure:
          'تعذر تجهيز رفع غلاف الاختبار. الاختبار هيتنشر من غير غلاف لو كملت.',
    );
    final upload = _asMap(payload['upload']);
    if (upload == null) {
      throw const MobileSessionException(
          'تعذر تجهيز رفع غلاف الاختبار. حاول مرة أخرى.');
    }
    final parsed = ProfileImageUpload.fromMap(ProfileImageKind.cover, upload);
    if (!parsed.isUsable) {
      throw const MobileSessionException(
          'تعذر تجهيز رفع غلاف الاختبار. حاول مرة أخرى.');
    }
    return parsed;
  }

  /// Like/dislike one reviewed question (the web's question_ratings row).
  Future<void> rateQuestion({
    required String quizId,
    required String questionId,
    required String rating,
  }) async {
    await _invokeParity(
      'question_rate',
      extra: {
        'quiz_id': quizId.trim(),
        'question_id': questionId.trim(),
        'rating': rating,
      },
      failure: 'تعذر حفظ تقييمك للسؤال. حاول مرة أخرى.',
    );
  }

  /// This account's ratings, as questionId -> like|dislike, for one quiz
  /// or (without [quizId]) the most recent few hundred.
  Future<Map<String, String>> loadMyQuestionRatings({String? quizId}) async {
    final payload = await _invokeParity(
      'question_ratings_mine',
      extra: {
        if (quizId != null && quizId.trim().isNotEmpty)
          'quiz_id': quizId.trim(),
      },
      failure: 'تعذر تحميل تقييماتك للأسئلة.',
    );
    return {
      for (final row in _asListOfMaps(payload['ratings']))
        if ((row['question_id'] ?? '').toString().isNotEmpty)
          row['question_id'].toString(): (row['rating_value'] ?? '').toString(),
    };
  }

  /// The error bank: wrong questions kept for retry, newest first.
  Future<List<ErrorBankItem>> loadErrorBank(
      {bool includeResolved = false}) async {
    final payload = await _invokeParity(
      'error_bank_list',
      extra: {'include_resolved': includeResolved},
      failure: 'تعذر تحميل بنك الأخطاء دلوقتي. حاول مرة أخرى.',
    );
    return _asListOfMaps(payload['items'])
        .map(ErrorBankItem.fromMap)
        .where((item) => item.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<bool> resolveErrorBankItem(String id) async {
    final payload = await _invokeParity(
      'error_bank_resolve',
      extra: {'id': id.trim()},
      failure: 'تعذر تعليم السؤال كاتصلح. حاول مرة أخرى.',
    );
    return payload['resolved'] == true;
  }

  Future<int> clearResolvedErrorBank() async {
    final payload = await _invokeParity(
      'error_bank_clear_resolved',
      failure: 'تعذر مسح الأسئلة المتصلحة. حاول مرة أخرى.',
    );
    final cleared = payload['cleared'];
    return cleared is num ? cleared.round() : 0;
  }

  /// Weakest topics + 28-day improvement for the smart-review screen.
  Future<SmartReviewData> loadSmartReview() async {
    final payload = await _invokeParity(
      'smart_review',
      failure: 'تعذر تحميل المراجعة الذكية دلوقتي. حاول مرة أخرى.',
    );
    return SmartReviewData.fromPayload(payload);
  }

  /// Verification badges this account may wear (server decides eligibility).
  Future<VerificationBadgesResult> loadVerificationBadges() async {
    final payload = await _invokeParity(
      'verification_badges',
      failure: 'تعذر تحميل علامات التوثيق دلوقتي. حاول مرة أخرى.',
    );
    return VerificationBadgesResult.fromPayload(payload);
  }

  /// Wears [badgeId], or clears the mark when null/empty.
  Future<void> setVerificationBadge(String? badgeId) async {
    await _invokeParity(
      'verification_badge_set',
      extra: {
        'badge_id':
            (badgeId == null || badgeId.trim().isEmpty) ? null : badgeId.trim(),
      },
      failure: 'تعذر حفظ علامة التوثيق. حاول مرة أخرى.',
    );
  }

  Future<Map<String, dynamic>> submitQuizAttempt({
    required String quizId,
    required List<String?> answers,
    int? rating,
    String feedback = '',
    String? clientAttemptKey,
    Map<int, String> essayAnswers = const {},
  }) async {
    final normalizedQuizId = quizId.trim();
    if (normalizedQuizId.isEmpty) {
      throw const MobileSessionException('رقم الاختبار غير صحيح.');
    }
    final attemptKey = (clientAttemptKey ?? '').trim().isEmpty
        ? newQuizAttemptKey()
        : clientAttemptKey!.trim();
    // The attempt belongs to whoever solved it, captured now: if the
    // send hangs and the phone switches accounts before it fails,
    // the queued attempt must still be the solver's, not the next
    // account's.
    final ownerUid = _currentUid;
    // Daily quizzes never queue offline and never show a provisional
    // local score: the server alone grades them, while connected.
    final isDaily = normalizedQuizId.toLowerCase().startsWith('daily-');
    // Write-ahead, like the game legs: the attempt is durable in
    // the outbox under its client_attempt_key before any send, so
    // killing the app mid-send cannot lose a finished solve. A
    // judged outcome removes it; a transient failure keeps it.
    var queued = false;
    if (!isDaily) {
      queued = await _enqueueQuizAttempt(
        quizId: normalizedQuizId,
        answers: answers,
        attemptKey: attemptKey,
        essayAnswers: essayAnswers,
        rating: rating,
        feedback: feedback,
        ownerUid: ownerUid,
      );
    }
    final queuedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (!isDaily &&
        (ConnectivityService.instance.isOffline || _accountChanged(ownerUid))) {
      if (queued) {
        return _provisionalQuizResult(
            quizId: normalizedQuizId,
            answers: answers,
            attemptKey: attemptKey,
            ownerUid: ownerUid);
      }
      if (_accountChanged(ownerUid)) {
        throw const OfflineNetworkException(
            'تبدّل الحساب أثناء الحفظ، فالمحاولة هتتزامن لصاحبها.');
      }
    }
    try {
      final completion = await _submitQuizAttemptNow(
        quizId: normalizedQuizId,
        answers: answers,
        rating: rating,
        feedback: feedback,
        clientAttemptKey: attemptKey,
        essayAnswers: essayAnswers,
        expectedUid: ownerUid,
      );
      if (queued) {
        await _removeQueuedIntent(
            ownerUid, 'quiz_attempt_$attemptKey', queuedAtMs);
      }
      return completion;
    } on MobileSessionException catch (error) {
      if (isDaily) {
        if (error is OfflineNetworkException) {
          throw const MobileSessionException(
              'الاختبار اليومي لازم يتبعت وانت متصل بالإنترنت. إجاباتك لسه هنا، وصّل النت ودوس إنهاء وحفظ تاني.');
        }
        rethrow;
      }
      if (error is OfflineNetworkException || error.transient) {
        // Offline, ambiguous, or a transient stumble (5xx, 401/403,
        // 408/429, a reply missing its completion): the attempt key
        // is idempotent on the server, so the write-ahead intent
        // stays and replays safely instead of the solve being lost
        // to a server hiccup while the member was online.
        if (!queued) {
          queued = await _enqueueQuizAttempt(
            quizId: normalizedQuizId,
            answers: answers,
            attemptKey: attemptKey,
            essayAnswers: essayAnswers,
            rating: rating,
            feedback: feedback,
            ownerUid: ownerUid,
          );
        }
        if (queued) {
          return _provisionalQuizResult(
              quizId: normalizedQuizId,
              answers: answers,
              attemptKey: attemptKey,
              ownerUid: ownerUid);
        }
      } else if (queued) {
        // Judged refusal: remove the intent, replaying a verdict
        // only burns the drop ceiling.
        await _removeQueuedIntent(
            ownerUid, 'quiz_attempt_$attemptKey', queuedAtMs);
      }
      rethrow;
    }
  }

  /// Stores the attempt intent in the outbox under its
  /// client_attempt_key. False when it could not be kept.
  Future<bool> _enqueueQuizAttempt({
    required String quizId,
    required List<String?> answers,
    required String attemptKey,
    required Map<int, String> essayAnswers,
    int? rating,
    String feedback = '',
    String? ownerUid,
  }) {
    return _enqueueOffline(
        'quiz_attempt',
        {
          'quiz_id': quizId,
          'answers': answers,
          'client_attempt_key': attemptKey,
          if (rating != null) 'rating': rating,
          if (feedback.trim().isNotEmpty) 'feedback': feedback.trim(),
          'essay_answers': {
            for (final entry in essayAnswers.entries)
              '${entry.key}': entry.value,
          },
          'dedupe_key': 'quiz_attempt_$attemptKey',
        },
        ownerUid: ownerUid,
        flushNow: false);
  }

  /// The provisional local result for a queued attempt, so the
  /// member sees their score now and the server grades the same
  /// answers when the intent lands.
  Future<Map<String, dynamic>> _provisionalQuizResult({
    required String quizId,
    required List<String?> answers,
    required String attemptKey,
    String? ownerUid,
  }) async {
    var score = 0;
    var total = 0;
    final uid = ownerUid;
    if (uid != null && uid.isNotEmpty) {
      final pack = await QuizOfflinePackStore.instance.load(quizId, uid);
      if (pack != null) {
        final local = pack.localScore(answers);
        score = local.score;
        total = local.total;
      }
    }
    return {
      'id': 'offline-queued-$attemptKey',
      'score': score,
      'total_questions': total,
      'queued_offline': true,
    };
  }

  Future<Map<String, dynamic>> _submitQuizAttemptNow({
    required String quizId,
    required List<String?> answers,
    int? rating,
    String feedback = '',
    String? clientAttemptKey,
    Map<int, String> essayAnswers = const {},
    String? expectedUid,
  }) async {
    _guardExpectedUid(expectedUid);
    final normalizedQuizId = quizId.trim();
    if (normalizedQuizId.isEmpty) {
      throw const MobileSessionException('رقم الاختبار غير صحيح.');
    }
    final attemptKey = (clientAttemptKey ?? '').trim();
    final payload = await _invokeMobileSession(
      action: 'submit_attempt',
      extra: {
        'quiz_id': normalizedQuizId,
        'answers': answers,
        if (rating != null) 'rating': rating,
        if (feedback.trim().isNotEmpty) 'feedback': feedback.trim(),
        // Same key on every save of this attempt: the server returns the stored
        // completion for a repeat instead of writing another one.
        if (attemptKey.isNotEmpty) 'client_attempt_key': attemptKey,
        // Written answers travel with the attempt they belong to, keyed by
        // question position. The scoring function does not read them; the
        // server stores them on the completion the review reads.
        if (essayAnswers.isNotEmpty)
          'essay_answers': {
            for (final entry in essayAnswers.entries)
              '${entry.key}': entry.value,
          },
      },
    );
    final completion = _asMap(payload['completion']);
    if (completion == null) {
      // Missing completion field: a truncated/stumbling reply, not
      // a verdict — the queued attempt retries uncounted.
      throw const MobileSessionException('تعذر حفظ المحاولة.', transient: true);
    }
    return completion;
  }

  Future<List<TakerModel>> loadQuizTakers(String quizId) async {
    final normalizedQuizId = quizId.trim();
    if (normalizedQuizId.isEmpty) return const [];

    final payload = await _invokeMobileSession(
        action: 'quiz_takers', quizId: normalizedQuizId);
    final rows = _asListOfMaps(payload['takers']);
    return rows.map(TakerModel.fromMap).toList(growable: false);
  }

  /// The ranked board, computed on the server. get_leaderboard orders by the
  /// same public.users.xp the profile and the points system read, so the app
  /// never sorts or invents a ranking of its own. The roster call it replaces
  /// returned no points column at all, which is why every row used to read 0.
  Future<List<LeaderboardUser>> loadGlobalLeaderboard({int limit = 35}) {
    // A read like the session ones, just on its own RPC door. The
    // clamp runs before the dedupe key so equivalent asks share.
    final bounded = clampLeaderboardLimit(limit);
    return _dedupeRead('rpc:get_leaderboard|$bounded',
        () => _loadGlobalLeaderboardOnce(limit: bounded));
  }

  Future<List<LeaderboardUser>> _loadGlobalLeaderboardOnce(
      {int limit = 35}) async {
    AppIntegrityGuard.ensureGenuine();
    if (supabaseUrl.trim().isEmpty || supabaseAnonKey.trim().isEmpty) {
      throw const MobileSessionException('إعداد التطبيق غير مكتمل.');
    }
    final endpoint = Uri.parse(
        '${supabaseUrl.replaceFirst(RegExp(r'/+$'), '')}/rest/v1/rpc/get_leaderboard');
    // Same Supabase host as the session function, so the same
    // pooled client (and its TLS connection) serves both.
    final httpClient = _sharedSessionClient();
    try {
      final request = await httpClient
          .postUrl(endpoint)
          .timeout(const Duration(seconds: 12));
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set('apikey', supabaseAnonKey)
        ..set(HttpHeaders.authorizationHeader, 'Bearer $supabaseAnonKey');
      request.add(utf8.encode(jsonEncode({'p_limit': limit})));
      final httpResponse =
          await request.close().timeout(const Duration(seconds: 18));
      final rawBody = await httpResponse
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
        throw const MobileSessionException(
            'مش قادرين نجيب لوحة المتصدرين دلوقتي. جرّب تاني.');
      }
      final decoded =
          rawBody.trim().isEmpty ? const <dynamic>[] : jsonDecode(rawBody);
      final users = _asListOfMaps(decoded)
          .map(LeaderboardUser.fromMap)
          .where((user) => user.userId.isNotEmpty || user.name.isNotEmpty)
          .toList();
      users.sort((a, b) => b.xp.compareTo(a.xp));
      return users.take(limit).toList(growable: false);
    } on MobileSessionException {
      rethrow;
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    } on HandshakeException {
      // A TLS handshake failure is the road, not a verdict:
      // uncounted retry for queued events.
      throw const MobileSessionException(pinnedTransportMessage,
          transient: true);
    } on HttpException {
      throw const MobileSessionException(
          'تعذر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.',
          transient: true);
    } on SocketException {
      throw const MobileSessionException(
          'تعذر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.');
    } on TimeoutException {
      throw const MobileSessionException(
          'الخادم اتأخر في الرد. حاول مرة أخرى.');
    } on FormatException {
      throw const MobileSessionException(
          'وصل رد غير مكتمل من الخادم. حاول مرة أخرى.',
          transient: true);
    }
    // No close: shared pooled client, as in [_invokeMobileSessionOnce].
  }

  /// The device's FCM token is registered through the session function, which
  /// is the only place that knows who the Firebase token belongs to.
  Future<void> registerDeviceToken(String token,
      {String platform = 'android', String? appVersion}) async {
    await _invokeMobileSession(action: 'register_device_token', extra: {
      'token': token,
      'platform': platform,
      if (appVersion != null && appVersion.isNotEmpty)
        'app_version': appVersion,
    });
  }

  Future<void> unregisterDeviceToken(String token) async {
    await _invokeMobileSession(
        action: 'unregister_device_token', extra: {'token': token});
  }

  /// Cosmo's conversation as the server keeps it: the member's newest one, with
  /// its messages in the order they were said. Empty when they have never talked
  /// to Cosmo.
  Future<CosmoHistory> loadCosmoHistory({String? conversationId}) async {
    final payload = await _invokeMobileSession(
      action: 'cosmo_history',
      extra: {
        if (conversationId != null && conversationId.trim().isNotEmpty)
          'conversation_id': conversationId.trim(),
      },
    );
    final savedConversationId =
        (payload['conversation_id'] ?? '').toString().trim();
    final raw = payload['messages'];
    final messages = <CosmoStoredMessage>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final map = _asMap(item)!;
        final role = (map['role'] ?? '').toString();
        final text = (map['text'] ?? '').toString();
        if (text.trim().isEmpty) continue;
        if (role != 'user' && role != 'cosmo') continue;
        final meta = map['metadata'];
        messages.add(CosmoStoredMessage(
          fromUser: role == 'user',
          text: text,
          metadata: meta is Map && meta.isNotEmpty
              ? Map<String, dynamic>.from(meta)
              : null,
        ));
      }
    }
    return CosmoHistory(
        conversationId: savedConversationId, messages: messages);
  }

  /// Writes one exchange where the site writes it, and returns the conversation
  /// it landed in.
  Future<String> appendCosmoTurn({
    String? conversationId,
    required List<CosmoStoredMessage> messages,
  }) async {
    if (messages.isEmpty) return conversationId ?? '';
    final payload =
        await _invokeMobileSession(action: 'cosmo_append_turn', extra: {
      if (conversationId != null && conversationId.isNotEmpty)
        'conversation_id': conversationId,
      'messages': messages
          .map((message) => {
                'role': message.fromUser ? 'user' : 'cosmo',
                'text': message.text,
                if (message.metadata != null && message.metadata!.isNotEmpty)
                  'metadata': message.metadata,
              })
          .toList(growable: false),
    });
    final saved = (payload['conversation_id'] ?? '').toString().trim();
    return saved.isEmpty ? (conversationId ?? '') : saved;
  }

  // --- Parity Depth-3A: Cosmo depth, mock exam, duel, analytics depth ---
  //
  // Same door as the earlier packs: typed server codes become Arabic in
  // _invokeParity, `not_available` means the server piece is not switched
  // on yet and the section says so instead of breaking.

  /// The member's Cosmo conversations, newest first, archived included.
  Future<List<CosmoConversation>> loadCosmoConversations() async {
    final payload = await _invokeParity('cosmo_conversations',
        failure: 'تعذر تحميل محادثات Cosmo دلوقتي. حاول مرة أخرى.');
    return _asListOfMaps(payload['conversations'])
        .map(CosmoConversation.fromMap)
        .where((conversation) => conversation.id.isNotEmpty)
        .toList(growable: false);
  }

  Future<CosmoConversation> createCosmoConversation({String title = ''}) async {
    final payload = await _invokeParity('cosmo_conversation_create',
        extra: {if (title.trim().isNotEmpty) 'title': title.trim()},
        failure: 'تعذر بدء محادثة جديدة دلوقتي. حاول مرة أخرى.');
    final conversation = _asMap(payload['conversation']);
    if (conversation == null) {
      throw const MobileSessionException(
          'تعذر بدء محادثة جديدة دلوقتي. حاول مرة أخرى.');
    }
    return CosmoConversation.fromMap(conversation);
  }

  Future<void> renameCosmoConversation(String id, String title) async {
    await _invokeParity('cosmo_conversation_rename',
        extra: {'id': id.trim(), 'title': title.trim()},
        failure: 'تعذر إعادة تسمية المحادثة دلوقتي. حاول مرة أخرى.');
  }

  Future<void> archiveCosmoConversation(String id,
      {required bool archived}) async {
    await _invokeParity('cosmo_conversation_archive',
        extra: {'id': id.trim(), 'archived': archived},
        failure: 'تعذر تحديث أرشيف المحادثة دلوقتي. حاول مرة أخرى.');
  }

  Future<void> deleteCosmoConversation(String id) async {
    await _invokeParity('cosmo_conversation_delete',
        extra: {'id': id.trim()},
        failure: 'تعذر حذف المحادثة دلوقتي. حاول مرة أخرى.');
  }

  /// Search inside the member's own Cosmo messages.
  Future<List<CosmoSearchHit>> searchCosmoContent(String query) async {
    final payload = await _invokeParity('cosmo_search',
        extra: {'query': query.trim()},
        failure: 'تعذر البحث في محادثاتك دلوقتي. حاول مرة أخرى.');
    return _asListOfMaps(payload['results'])
        .map(CosmoSearchHit.fromMap)
        .where((hit) => hit.conversationId.isNotEmpty)
        .toList(growable: false);
  }

  Future<CosmoMemorySettings> loadCosmoMemorySettings() async {
    final payload = await _invokeParity('cosmo_memory_settings_get',
        failure: 'تعذر تحميل إعدادات ذاكرة Cosmo دلوقتي.');
    final settings = _asMap(payload['settings']);
    return settings == null
        ? const CosmoMemorySettings()
        : CosmoMemorySettings.fromMap(settings);
  }

  Future<CosmoMemorySettings> saveCosmoMemorySettings(
      CosmoMemorySettings settings) async {
    final payload = await _invokeParity('cosmo_memory_settings_set',
        extra: settings.toPayload(),
        failure: 'تعذر حفظ إعدادات الذاكرة دلوقتي. حاول مرة أخرى.');
    final saved = _asMap(payload['settings']);
    return saved == null ? settings : CosmoMemorySettings.fromMap(saved);
  }

  Future<List<CosmoMemoryItem>> loadCosmoMemoryItems() async {
    final payload = await _invokeParity('cosmo_memory_items',
        failure: 'تعذر تحميل ذاكرة Cosmo دلوقتي.');
    return _asListOfMaps(payload['items'])
        .map(CosmoMemoryItem.fromMap)
        .where((item) => item.id.isNotEmpty && item.content.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> deleteCosmoMemoryItem(String id) async {
    await _invokeParity('cosmo_memory_item_delete',
        extra: {'id': id.trim()},
        failure: 'تعذر حذف الذاكرة دي دلوقتي. حاول مرة أخرى.');
  }

  /// Subjects the mock exam can draw from, with the all-subjects pool size.
  Future<({List<MockExamSubject> subjects, int allQuestionCount})>
      loadMockExamSubjects() async {
    final payload = await _invokeParity('mock_exam_subjects',
        failure: 'تعذر تحميل مواد الامتحان التجريبي دلوقتي.');
    final all = payload['all_question_count'];
    return (
      subjects: _asListOfMaps(payload['subjects'])
          .map(MockExamSubject.fromMap)
          .where((subject) => subject.subject.isNotEmpty)
          .toList(growable: false),
      allQuestionCount: all is num ? all.round() : 0,
    );
  }

  /// Deals one mock exam on the server; the questions carry no keys.
  Future<MockExamSession> startMockExam({
    required String subject,
    required int count,
  }) async {
    final payload = await _invokeParity('mock_exam_start',
        extra: {'subject': subject, 'count': count},
        failure: 'تعذر تجهيز الامتحان التجريبي دلوقتي. حاول مرة أخرى.');
    final session = MockExamSession.fromPayload(payload);
    if (session.sessionId.isEmpty || session.questions.isEmpty) {
      throw const MobileSessionException(
          'لسه مفيش أسئلة عامة كفاية عشان نعمل امتحان. جرّب مادة تانية.');
    }
    return session;
  }

  /// Scores the dealt exam once and returns the review with the keys.
  Future<MockExamResult> scoreMockExam({
    required String sessionId,
    required List<int> answers,
  }) async {
    final payload = await _invokeParity('mock_exam_score',
        extra: {'session_id': sessionId, 'answers': answers},
        failure:
            'تعذر تصحيح الامتحان دلوقتي. إجاباتك لسه على الشاشة، حاول مرة أخرى.');
    final result = _asMap(payload['result']);
    if (result == null) {
      throw const MobileSessionException(
          'تعذر تصحيح الامتحان دلوقتي. حاول مرة أخرى.');
    }
    return MockExamResult.fromMap(result);
  }

  /// Creates a private duel and returns its invite code. The opponent is
  /// a real member who joins with the code; nothing is simulated.
  Future<({String duelId, String inviteCode})> createKnowledgeDuel() async {
    final payload = await _invokeParity('duel_create',
        failure: 'تعذر إنشاء التحدي دلوقتي. حاول مرة أخرى.');
    final duelId = (payload['duel_id'] ?? '').toString().trim();
    final inviteCode = (payload['invite_code'] ?? '').toString().trim();
    if (duelId.isEmpty || inviteCode.isEmpty) {
      throw const MobileSessionException(
          'تعذر إنشاء التحدي دلوقتي. حاول مرة أخرى.');
    }
    return (duelId: duelId, inviteCode: inviteCode);
  }

  Future<String> joinKnowledgeDuel(String inviteCode) async {
    final payload = await _invokeParity('duel_join',
        extra: {'invite_code': inviteCode.trim().toUpperCase()},
        failure: 'تعذر دخول التحدي دلوقتي. حاول مرة أخرى.');
    final duelId = (payload['duel_id'] ?? '').toString().trim();
    if (duelId.isEmpty) {
      throw const MobileSessionException(
          'تعذر دخول التحدي دلوقتي. حاول مرة أخرى.');
    }
    return duelId;
  }

  Future<DuelState> loadKnowledgeDuelState(String duelId) async {
    final payload = await _invokeParity('duel_state',
        extra: {'duel_id': duelId.trim()},
        failure: 'تعذر تحميل حالة التحدي دلوقتي.');
    return DuelState.fromPayload(payload);
  }

  Future<void> answerKnowledgeDuel({
    required String duelId,
    required int sequence,
    required String answer,
  }) async {
    await _invokeParity('duel_answer',
        extra: {
          'duel_id': duelId.trim(),
          'sequence': sequence,
          'answer': answer.trim(),
        },
        failure: 'تعذر تسجيل إجابتك دلوقتي. حاول مرة أخرى.');
  }

  /// Category breakdown + the full attempts table for the member.
  Future<AnalyticsDepth> loadAnalyticsDepth({int limit = 100}) async {
    final payload = await _invokeParity('analytics_depth',
        extra: {'limit': limit},
        failure: 'تعذر تحميل تحليلاتك بالتفصيل دلوقتي.');
    return AnalyticsDepth.fromPayload(payload);
  }

  /// The member's own quizzes for the teacher picker.
  Future<List<TeacherQuiz>> loadTeacherQuizzes({int offset = 0}) async {
    final payload = await _invokeParity('teacher_quizzes',
        extra: {'offset': offset}, failure: 'تعذر تحميل اختباراتك دلوقتي.');
    return _asListOfMaps(payload['quizzes'])
        .map(TeacherQuiz.fromMap)
        .where((quiz) => quiz.id.isNotEmpty)
        .toList(growable: false);
  }

  /// Per-student progress on one of the member's quizzes (owner or
  /// classroom creator only, checked on the server).
  Future<TeacherQuizProgress> loadTeacherQuizProgress(String quizId) async {
    final payload = await _invokeParity('teacher_quiz_progress',
        extra: {'quiz_id': quizId.trim()},
        failure: 'تعذر تحميل تقدم الطلاب دلوقتي.');
    return TeacherQuizProgress.fromPayload(payload);
  }

  // --- «مذاكرتي» subjects: مادة → محاضرات/سكاشن, each material with
  // its own explanations and quizzes. Caps/retention are the server's;
  // refusals arrive as typed codes on MobileSessionException.code and
  // the screen words them with the exact limits (studyHubErrorMessage).

  /// The month's subjects tree plus limits/usage/month focus. Returns
  /// the raw payload too so the screen can cache exactly what the
  /// server sent for offline viewing.
  Future<({StudyHubData data, Map<String, dynamic> payload})> loadStudyHub({
    String? month,
  }) async {
    final payload = await _invokeParity('study_hub_get',
        extra: {if (month != null) 'month': month},
        failure: 'تعذر تحميل موادك دلوقتي. جرّب تاني.');
    return (data: StudyHubData.fromPayload(payload), payload: payload);
  }

  /// Creates (no [subjectId]) or edits/archives a subject. The whole
  /// row travels every time — the upsert has no partial form — so the
  /// caller passes the subject's current values for what it keeps.
  Future<void> upsertStudySubject({
    String? subjectId,
    required String name,
    required String targetMonth,
    String? examDate,
    String colorKey = 'turquoise',
    String iconKey = 'book',
    int sortOrder = 0,
    bool archived = false,
  }) async {
    await _invokeParity('study_subject_upsert',
        extra: {
          'subject_id': subjectId,
          'name': name.trim(),
          'target_month': targetMonth,
          'exam_date': examDate,
          'color_key': colorKey,
          'icon_key': iconKey,
          'sort_order': sortOrder,
          'archived': archived,
        },
        failure: 'تعذر حفظ المادة دلوقتي. جرّب تاني.');
  }

  Future<void> deleteStudySubject(String subjectId) async {
    await _invokeParity('study_subject_delete',
        extra: {'subject_id': subjectId.trim()},
        failure: 'تعذر حذف المادة دلوقتي. جرّب تاني.');
  }

  /// Adds a محاضرة/سكشن to a subject. [kind] is file|note|link and
  /// [sourceRef] carries the file name or the https link, [note] the
  /// member's own words about it.
  Future<void> addStudyMaterial({
    required String subjectId,
    required StudyMaterialType materialType,
    required String kind,
    required String title,
    String? sourceRef,
    String? note,
  }) async {
    await _invokeParity('study_material_add',
        extra: {
          'subject_id': subjectId.trim(),
          'material_type': materialType.wire,
          'kind': kind,
          'title': title.trim(),
          'source_ref': sourceRef,
          'note': note,
        },
        failure: 'تعذر إضافة العنصر دلوقتي. جرّب تاني.');
  }

  /// Edits a material in place (title/type/kind/ref/note); its
  /// explanations, quiz links and completion tick stay attached.
  Future<void> updateStudyMaterial({
    required String materialId,
    required StudyMaterialType materialType,
    required String kind,
    required String title,
    String? sourceRef,
    String? note,
  }) async {
    await _invokeParity('study_material_update',
        extra: {
          'material_id': materialId.trim(),
          'material_type': materialType.wire,
          'kind': kind,
          'title': title.trim(),
          'source_ref': sourceRef,
          'note': note,
        },
        failure: 'تعذر تعديل العنصر دلوقتي. جرّب تاني.');
  }

  Future<void> deleteStudyMaterial(String materialId) async {
    await _invokeParity('study_material_delete',
        extra: {'material_id': materialId.trim()},
        failure: 'تعذر حذف العنصر دلوقتي. جرّب تاني.');
  }

  /// The مكتمل/غير مكتمل tick. Idempotent — replaying the same value
  /// is a no-op — which is what lets the offline queue retry safely.
  Future<void> setStudyMaterialCompleted({
    required String materialId,
    required bool completed,
  }) async {
    await _invokeParity('study_material_set_completed',
        extra: {
          'material_id': materialId.trim(),
          'completed': completed,
        },
        failure: 'تعذر حفظ علامة الإكمال دلوقتي. جرّب تاني.');
  }

  Future<void> linkStudyMaterialQuiz({
    required String materialId,
    required String quizId,
  }) async {
    await _invokeParity('study_material_quiz_link',
        extra: {
          'material_id': materialId.trim(),
          'quiz_id': quizId.trim(),
        },
        failure: 'تعذر ربط الاختبار دلوقتي. جرّب تاني.');
  }

  Future<void> unlinkStudyMaterialQuiz({
    required String materialId,
    required String quizId,
  }) async {
    await _invokeParity('study_material_quiz_unlink',
        extra: {
          'material_id': materialId.trim(),
          'quiz_id': quizId.trim(),
        },
        failure: 'تعذر فك ارتباط الاختبار دلوقتي. جرّب تاني.');
  }

  // --- Study-hub file upload: the worker reserves a material + signed
  // upload URL, the bytes go straight to storage (chunked PUT, the
  // ExtractionService pattern), then finalize marks the file ready.
  // Auth is the worker door MobileAiService uses: Firebase ID token
  // plus the device handshake headers, over the pinned client.

  static const _studyWorkerUrl = String.fromEnvironment('AI_WORKER_URL');

  Future<StudyFileReservation> reserveStudyFile({
    required String subjectId,
    required StudyMaterialType materialType,
    required String title,
    String? note,
    required String fileName,
    required String mimeType,
    required int sizeBytes,
    String? materialId,
  }) async {
    final payload = await _studyFileWorkerPost('/api/ai/study-file/reserve', {
      'subject_id': subjectId.trim(),
      'material_type': materialType.wire,
      'title': title.trim(),
      'note': note,
      'file_name': fileName,
      'mime_type': mimeType,
      'size_bytes': sizeBytes,
      if (materialId != null && materialId.isNotEmpty)
        'material_id': materialId,
    });
    final reservation = StudyFileReservation.fromMap(payload);
    if (reservation.materialId.isEmpty || reservation.uploadUrl.isEmpty) {
      throw const MobileSessionException(
        'تعذر تجهيز رفع الملف. حاول مرة أخرى.',
      );
    }
    return reservation;
  }

  /// Chunked PUT to the signed URL so the form shows real progress;
  /// x-upsert:false — a reserved path is written once, never replaced
  /// silently (replacing a file reserves a fresh path).
  Future<void> uploadStudyFileBytes({
    required String uploadUrl,
    required List<int> bytes,
    required String mimeType,
    required void Function(double fraction) onProgress,
  }) async {
    AppIntegrityGuard.ensureGenuine();
    final client = createPinnedHttpClient(
      connectionTimeout: const Duration(seconds: 10),
    );
    try {
      final request = await client
          .putUrl(Uri.parse(uploadUrl))
          .timeout(const Duration(seconds: 15));
      request.headers
        ..set(HttpHeaders.contentTypeHeader, mimeType)
        ..set('x-upsert', 'false');
      request.contentLength = bytes.length;
      const chunkSize = 64 * 1024;
      var sent = 0;
      while (sent < bytes.length) {
        final end = math.min(sent + chunkSize, bytes.length);
        request.add(bytes.sublist(sent, end));
        sent = end;
        onProgress(sent / bytes.length);
        await request.flush().catchError((Object _) {});
      }
      final response = await request.close().timeout(
            const Duration(seconds: 120),
          );
      await response.drain<void>();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const MobileSessionException(
          'تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.',
        );
      }
      onProgress(1);
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException('رفع الملف اتأخر. جرّب اتصالًا أفضل.');
    } on SocketException {
      throw const MobileSessionException(
        'تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> finalizeStudyFile(String materialId) async {
    await _studyFileWorkerPost('/api/ai/study-file/finalize', {
      'material_id': materialId.trim(),
    });
  }

  /// Best-effort cleanup of a reservation whose upload/finalize failed,
  /// so no half-saved material or orphan bytes linger.
  Future<void> cancelStudyFile(String materialId) async {
    await _studyFileWorkerPost('/api/ai/study-file/cancel', {
      'material_id': materialId.trim(),
    });
  }

  Future<StudyFileDownloadInfo> studyFileDownloadUrl(String materialId) async {
    final payload = await _studyFileWorkerPost(
      '/api/ai/study-file/download-url',
      {'material_id': materialId.trim()},
    );
    final info = StudyFileDownloadInfo.fromMap(payload);
    if (info.url.isEmpty) {
      throw const MobileSessionException(
        'الملف ده مش محفوظ دلوقتي — يمكن مدة حفظه خلصت. ارفعه تاني من تعديل العنصر.',
        code: 'study_file_missing',
      );
    }
    return info;
  }

  /// The saved bytes themselves, for «اشرحلي» (Cosmo attachment) and
  /// «اعملّي اختبار» (creator initialDocument). Capped at the same
  /// 10 MiB the upload enforced, so a corrupt/oversized object is
  /// refused instead of ballooning memory.
  Future<({StudyFileDownloadInfo info, List<int> bytes})>
      downloadStudyFileBytes(String materialId) async {
    final info = await studyFileDownloadUrl(materialId);
    if (info.sizeBytes > 10 * 1024 * 1024) {
      throw const MobileSessionException(
        'حجم الملف أكبر من 10 ميجابايت، فمش هنقدر نبعته لكوزمو أو الاختبار. افتحه من زرار «افتح».',
      );
    }
    final client = createPinnedHttpClient(
      connectionTimeout: const Duration(seconds: 10),
    );
    try {
      final request = await client
          .getUrl(Uri.parse(info.url))
          .timeout(const Duration(seconds: 15));
      final response = await request.close().timeout(
            const Duration(seconds: 120),
          );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.drain<void>();
        throw const MobileSessionException(
          'الملف ده مش محفوظ دلوقتي — يمكن مدة حفظه خلصت. ارفعه تاني من تعديل العنصر.',
          code: 'study_file_missing',
        );
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        bytes.addAll(chunk);
        if (bytes.length > 10 * 1024 * 1024) {
          throw const MobileSessionException(
            'حجم الملف أكبر من 10 ميجابايت، فمش هنقدر نبعته لكوزمو أو الاختبار. افتحه من زرار «افتح».',
          );
        }
      }
      if (bytes.isEmpty) {
        throw const MobileSessionException(
          'الملف المحفوظ وصل فاضي. ارفعه تاني من تعديل العنصر.',
        );
      }
      return (info: info, bytes: bytes);
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException(
        'تنزيل الملف اتأخر. جرّب اتصالًا أفضل.',
      );
    } on SocketException {
      throw const MobileSessionException(
        'تعذر تنزيل الملف. اتأكد من الاتصال وحاول مرة أخرى.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _studyFileWorkerPost(
    String path,
    Map<String, Object?> body,
  ) async {
    AppIntegrityGuard.ensureGenuine();
    if (_studyWorkerUrl.trim().isEmpty) {
      throw const MobileSessionException(
        'خدمة حفظ الملفات غير مضبوطة في نسخة التطبيق الحالية.',
      );
    }
    final user = currentUser;
    if (user == null) {
      throw const MobileSessionException('سجّل الدخول أولًا لحفظ ملف.');
    }
    final String? token;
    try {
      // Bounded: a hung token refresh used to wedge the outbox
      // flush forever (_flushing never released, no retry timer).
      token = await user.getIdToken(true).timeout(const Duration(seconds: 10));
    } catch (_) {
      throw const MobileSessionException(
        'تعذر تأمين الجلسة. تحقق من الإنترنت وسجّل الدخول مرة أخرى لو استمرت المشكلة.',
        transient: true,
      );
    }
    if (token == null || token.isEmpty) {
      throw const MobileSessionException(
        'تعذر تأمين الجلسة. سجّل الدخول مرة أخرى.',
      );
    }
    final client = createPinnedHttpClient(
      connectionTimeout: const Duration(seconds: 10),
    );
    try {
      final endpoint = Uri.parse(
        '${_studyWorkerUrl.replaceFirst(RegExp(r'/+$'), '')}$path',
      );
      final request =
          await client.postUrl(endpoint).timeout(const Duration(seconds: 10));
      await attachWorkerDeviceHeaders(request.headers);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json');
      request.add(utf8.encode(jsonEncode(body)));
      final response = await request.close().timeout(
            const Duration(seconds: 60),
          );
      final raw = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 10));
      Map<String, dynamic> payload = const {};
      if (raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) payload = Map<String, dynamic>.from(decoded);
        } on FormatException {
          // A non-JSON refusal is mapped by status below.
        }
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final code = (payload['code'] ?? '').toString().trim();
        final serverMessage =
            (payload['message'] ?? payload['error'] ?? '').toString().trim();
        final arabic = RegExp(r'[\u0600-\u06FF]').hasMatch(serverMessage);
        throw MobileSessionException(
          arabic
              ? serverMessage
              : switch (response.statusCode) {
                  401 => 'انتهت الجلسة. سجّل الدخول مرة أخرى.',
                  404 ||
                  410 =>
                    'الملف ده مش محفوظ دلوقتي — يمكن مدة حفظه خلصت. ارفعه تاني من تعديل العنصر.',
                  413 =>
                    'حجم الملف لازم يكون 10 ميجابايت أو أقل. اضغطه أو ارفع جزءًا منه.',
                  429 => 'طلبات كتير في وقت قصير. استنى دقيقة وجرّب تاني.',
                  _ =>
                    'تعذر حفظ الملف دلوقتي. جرّب تاني، ولو استمرت كلّم الدعم.',
                },
          code: code.isEmpty ? null : code,
        );
      }
      return payload;
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException(
        'خدمة حفظ الملفات اتأخرت. حاول مرة أخرى.',
      );
    } on SocketException {
      throw const OfflineNetworkException(
        'تعذر الوصول لخدمة حفظ الملفات. اتأكد من الاتصال.',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Saves an explanation Cosmo already produced (generation stays on
  /// the Cosmo gateway and counts against its daily limit), attached
  /// to its material.
  Future<void> addStudyExplanation({
    required String subjectId,
    String? materialId,
    required String title,
    required String bodyMd,
    String sourceKind = 'cosmo',
  }) async {
    await _invokeParity('study_explanation_add',
        extra: {
          'subject_id': subjectId.trim(),
          'material_id': materialId,
          'title': title.trim(),
          'body_md': bodyMd,
          'source_kind': sourceKind,
        },
        failure: 'تعذر حفظ الشرح دلوقتي. جرّب تاني.');
  }

  Future<void> deleteStudyExplanation(String explanationId) async {
    await _invokeParity('study_explanation_delete',
        extra: {'explanation_id': explanationId.trim()},
        failure: 'تعذر حذف الشرح دلوقتي. جرّب تاني.');
  }

  Future<void> setStudyMonthFocus({
    required String month,
    required String focus,
    int? goalQuizzes,
  }) async {
    await _invokeParity('study_month_focus_set',
        extra: {
          'month': month,
          'focus': focus.trim(),
          'goal_quizzes': goalQuizzes,
        },
        failure: 'تعذر حفظ تركيز الشهر دلوقتي. جرّب تاني.');
  }

  /// One pinned client for every session-function and leaderboard
  /// call in the process, so bursts of reads (shell + home + badges
  /// landing together) reuse the pooled TLS connection instead of
  /// paying a fresh TCP+TLS handshake per request — each call used
  /// to build its own client and force-close it, which also killed
  /// keep-alive for the next call. Recreated when the pinning switch
  /// flips, exactly like the connectivity probe client: a pooled
  /// client keeps the trust store it was born with, so reusing it
  /// across a flip would silently keep the old pinning decision.
  /// The default 15s idle timeout still retires idle sockets, and
  /// no account state rides on the client — every request carries
  /// its own Authorization header — so sharing it crosses no
  /// account boundary.
  static HttpClient? _sessionClient;
  static bool? _sessionClientPinned;

  static HttpClient _sharedSessionClient() {
    final existing = _sessionClient;
    if (existing != null && _sessionClientPinned == pinningAllowed) {
      return existing;
    }
    existing?.close(force: true);
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    _sessionClient = client;
    _sessionClientPinned = pinningAllowed;
    return client;
  }

  /// Test seam for the pooled-client reuse above: identity across
  /// calls, and a fresh client after the pinning switch flips.
  @visibleForTesting
  static HttpClient debugSharedSessionClient() => _sharedSessionClient();

  /// The one door to the session function. Reads on [_readActions]
  /// dedupe while in flight (see [_dedupeRead]); everything else —
  /// writes, payments, claims — always makes its own request.
  Future<Map<String, dynamic>> _invokeMobileSession(
      {String action = 'bootstrap',
      String? quizId,
      Map<String, dynamic>? extra}) {
    final isRead = _readActions.contains(action) && extra?['write'] != true;
    if (!isRead) {
      return _invokeMobileSessionOnce(
          action: action, quizId: quizId, extra: extra);
    }
    final key = _readKey(action, quizId, extra);
    if (key == null) {
      return _invokeMobileSessionOnce(
          action: action, quizId: quizId, extra: extra);
    }
    return _dedupeRead(
        key,
        () => _invokeMobileSessionOnce(
            action: action, quizId: quizId, extra: extra));
  }

  Future<Map<String, dynamic>> _invokeMobileSessionOnce(
      {String action = 'bootstrap',
      String? quizId,
      Map<String, dynamic>? extra}) async {
    AppIntegrityGuard.ensureGenuine();
    final user = currentUser;
    if (user == null) {
      throw const MobileSessionException('يجب تسجيل الدخول أولًا.');
    }
    if (supabaseUrl.trim().isEmpty || supabaseAnonKey.trim().isEmpty) {
      throw const MobileSessionException('إعداد التطبيق غير مكتمل.');
    }

    final String? token;
    try {
      // Bounded: a hung token refresh used to wedge the outbox
      // flush forever (_flushing never released, no retry timer).
      token = await user.getIdToken(true).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      // The token fetch hung and the bound above cut it: nothing
      // was sent, so this is a plain uncounted retry for the
      // outbox, and the flush releases instead of wedging.
      throw const OfflineNetworkException(
          'تعذر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.');
    } on firebase.FirebaseAuthException catch (error) {
      // Forcing a token refresh with no connection fails here, before
      // any request exists. That is an offline failure, not a session
      // failure, and the outbox treats it as one.
      if (error.code == 'network-request-failed') {
        ConnectivityService.instance.reportOffline();
        throw const OfflineNetworkException(
            'تعذر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.');
      }
      // Any other token-fetch refusal (a session that needs its
      // next refresh, a revoked token) is not a judgement on the
      // queued event: transient, so it retries uncounted instead
      // of burning the drop ceiling.
      throw MobileSessionException(
        'تعذر تأمين جلسة الحساب. سجّل الدخول مرة أخرى.',
        transient: true,
        code: error.code,
      );
    }
    if (token == null || token.isEmpty) {
      throw const MobileSessionException(
          'تعذر تأمين جلسة الحساب. سجّل الدخول مرة أخرى.',
          transient: true);
    }

    final endpoint = Uri.parse(
        '${supabaseUrl.replaceFirst(RegExp(r'/+$'), '')}/functions/v1/mobile-firebase-session-v2');
    final httpClient = _sharedSessionClient();
    try {
      final request = await httpClient
          .postUrl(endpoint)
          .timeout(const Duration(seconds: 12));
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set('apikey', supabaseAnonKey)
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
      // Unified 2FA gate: the server refuses app actions from an
      // unverified or revoked installation when two-factor is on.
      final securityApi = AccountSecurityApi.instance;
      // Bounded like the token fetch: a hung secure-storage read
      // here wedged the flush exactly the same way. A timeout
      // lands in the TimeoutException mapping below (uncounted
      // retry), releasing the flush and arming its retry timer.
      final deviceId =
          await securityApi.deviceId().timeout(const Duration(seconds: 5));
      final deviceSessionToken =
          await securityApi.sessionToken().timeout(const Duration(seconds: 5));
      request.add(utf8.encode(jsonEncode({
        'action': action,
        if (quizId != null) 'quiz_id': quizId,
        'device_id': deviceId,
        'device_session_token': deviceSessionToken,
        ...?extra,
      })));

      final httpResponse =
          await request.close().timeout(const Duration(seconds: 18));
      final rawBody = await httpResponse
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      Map<String, dynamic> body = <String, dynamic>{};
      if (rawBody.trim().isNotEmpty) {
        final decoded = jsonDecode(rawBody);
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      }

      // Only a success-class answer proves the API road open. A
      // 401/403/408/429/5xx answer used to report online too, so
      // the connectivity state flapped and force-flushed the
      // outbox into the same failing API every probe cycle.
      if (httpResponse.statusCode >= 200 && httpResponse.statusCode < 300) {
        ConnectivityService.instance.reportOnline();
      }
      if (httpResponse.statusCode < 200 || httpResponse.statusCode >= 300) {
        // The member only ever sees the friendly Arabic line below, so a
        // failed action left no trace of what the server actually said: the
        // parity drive could report "check_answer did not answer" and nothing
        // more (run 51843986119). Debug builds now print the action, the
        // status and the server's own message, which is what tells an expired
        // session from a rate limit from a bad request.
        if (kDebugMode) {
          debugPrint('UAT net: $action -> HTTP ${httpResponse.statusCode} '
              '${rawBody.length > 400 ? rawBody.substring(0, 400) : rawBody}');
        }
        final reason = (body['reason'] ?? '').toString().trim();
        final serverMessage = reason.isNotEmpty
            ? reason
            : (body['error'] ?? '').toString().trim();
        // A stable refusal code (`study_subject_limit`, …) rides along
        // as [MobileSessionException.code] so screens can word it with
        // their exact numbers; it never becomes the member's message.
        final code = RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(serverMessage)
            ? serverMessage
            : null;
        throw MobileSessionException(
          // The server's Arabic sentence when it sent one; a raw
          // English refusal code must never reach the member.
          serverMessage.isNotEmpty &&
                  RegExp(r'[\u0600-\u06FF]').hasMatch(serverMessage)
              ? serverMessage
              : 'تعذر تحميل حسابك الآن. تحقق من الإنترنت وحاول مرة أخرى.',
          transient: isTransientSyncStatusCode(httpResponse.statusCode),
          code: code,
        );
      }
      return body;
    } on MobileSessionException {
      rethrow;
    } on TamperedBuildException {
      throw const MobileSessionException(tamperedBuildMessage);
    } on HandshakeException {
      // A TLS handshake failure is the road, not a verdict:
      // uncounted retry for queued events.
      throw const MobileSessionException(pinnedTransportMessage,
          transient: true);
    } on HttpException {
      throw const MobileSessionException(
          'تعذر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.',
          transient: true);
    } on SocketException {
      ConnectivityService.instance.reportOffline();
      throw const OfflineNetworkException(
          'تعذر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.');
    } on TimeoutException {
      // Ambiguous: the request may have landed. Callers that queue
      // decide from this flag whether a replay is safe. A slow server
      // is not an offline phone, so this only asks for a probe instead
      // of declaring offline and flashing the banner.
      unawaited(ConnectivityService.instance.checkNow());
      throw const OfflineNetworkException(
          'الخادم اتأخر في الرد. حاول مرة أخرى.',
          ambiguous: true);
    } on FormatException {
      // Truncated/unparseable reply: transient, uncounted retry.
      throw const MobileSessionException(
          'وصل رد غير مكتمل من الخادم. حاول مرة أخرى.',
          transient: true);
    } catch (_) {
      throw const MobileSessionException(
          'تعذر تحميل حسابك الآن. تحقق من الإنترنت وحاول مرة أخرى.');
    }
    // No close: the client is the shared pooled one (see
    // [_sharedSessionClient]); closing it here would kill keep-alive
    // for every concurrent and following call.
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    // JSON-decoded payloads already arrive as Map<String, dynamic>;
    // copying one shallowly bought no isolation (nested maps stayed
    // shared, and deduped concurrent readers share the payload map
    // itself) while every list read paid a copy per row. Only a
    // differently-typed map still converts.
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  static List<Map<String, dynamic>> _asListOfMaps(dynamic value) {
    if (value is! List) return const <Map<String, dynamic>>[];
    return [
      for (final item in value)
        if (item is Map) _asMap(item)!,
    ];
  }
}
