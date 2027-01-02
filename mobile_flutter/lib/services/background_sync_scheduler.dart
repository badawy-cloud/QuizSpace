import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

/// Scheduling half of background sync, kept apart from the worker
/// itself so the repository can ask for a wake-up without importing
/// the code that constructs a repository in the background isolate.
///
/// Android WorkManager is the only honest "sync without the app open"
/// on this platform: periodic work runs at most every ~15 minutes
/// (the platform floor, and Doze/battery saver stretch it further),
/// and an expedited one-off runs as soon as its network constraint is
/// met, subject to the expedited quota. There is no instant,
/// always-on background sync on Android, and this file does not
/// pretend otherwise: enqueueing work asks for the earliest run the
/// system allows, and the foreground triggers (connectivity regain,
/// resume, sign-in) cover everything sooner.
class BackgroundSyncScheduler {
  BackgroundSyncScheduler._();

  static const String periodicUniqueName = 'quizspace-background-sync';
  static const String expeditedUniqueName = 'quizspace-background-sync-now';
  static const String taskName = 'quizspaceSync';

  /// WorkManager itself is up: expedited requests may be made. Kept
  /// apart from [_periodicRegistered] — a periodic registration the
  /// platform refused used to mark the whole scheduler uninitialised,
  /// so every expedited request retried the same failing periodic
  /// registration and never reached its own one-off task.
  static bool _initialized = false;
  static bool _periodicRegistered = false;
  static Future<void>? _initializing;
  static void Function()? _dispatcher;

  /// Bumped synchronously by [cancelExpedited]. A [scheduleExpedited]
  /// asked for before the cancel (sign-out) but still awaiting
  /// initialisation/registration must not land after it: the cancel
  /// used to run first, find nothing registered yet, and the pending
  /// schedule then registered the very pass sign-out meant to kill,
  /// to wake for nobody — or for the next account.
  static int _expeditedEpoch = 0;
  static int _scheduleSeq = 0;
  static int _newestRegisteredSeq = 0;
  static int _newestRegisteredEpoch = 0;

  /// [_scheduleSeq] at the most recent [cancelExpedited]: requests
  /// at or below it are the ones that cancel meant to kill, newer
  /// ones belong to whoever asked after it. Read by the restore
  /// loop in [_cancelExpeditedPlatform] when a further cancel
  /// lands while a restore registration is in flight.
  static int _lastCancelSeqSnapshot = 0;

  /// Last periodic-registration attempt. A platform that refuses
  /// periodic work used to be re-asked on every single enqueue
  /// (each [scheduleExpedited] retried [initialize] first), paying
  /// a platform round-trip per queued event for a refusal that
  /// does not change between events.
  static DateTime? _lastPeriodicAttemptAt;
  static const Duration _periodicRetryInterval = Duration(minutes: 5);

  @visibleForTesting
  static void debugResetForTest() {
    _initialized = false;
    _periodicRegistered = false;
    _initializing = null;
    _dispatcher = null;
    _expeditedEpoch = 0;
    _scheduleSeq = 0;
    _newestRegisteredSeq = 0;
    _newestRegisteredEpoch = 0;
    _lastCancelSeqSnapshot = 0;
    _lastPeriodicAttemptAt = null;
  }

  /// Whether a periodic-registration retry is still throttled.
  /// A wall clock moved backwards (manual time change, a bad
  /// network-time correction) makes the elapsed time negative;
  /// that used to read as "inside the interval" and block the
  /// retry until the clock caught up with the recorded attempt
  /// plus the whole interval — hours, for a large step back.
  /// A negative elapsed time means the record cannot be trusted,
  /// so the retry is allowed and re-stamps the attempt.
  @visibleForTesting
  static bool periodicRetryThrottled(DateTime? lastAttemptAt, DateTime now) {
    if (lastAttemptAt == null) return false;
    final elapsed = now.difference(lastAttemptAt);
    return !elapsed.isNegative && elapsed < _periodicRetryInterval;
  }

  /// Registers the periodic pass (15 minutes is Android's floor for
  /// periodic work) and remembers that expedited requests may be
  /// made. Safe to call on every launch: `keep` leaves the existing
  /// schedule untouched instead of resetting its clock. A later call
  /// after a failed periodic registration retries that registration
  /// only; WorkManager is not initialised twice.
  static Future<void> initialize(void Function() callbackDispatcher) {
    if ((_initialized && _periodicRegistered) || kIsWeb) {
      return Future<void>.value();
    }
    // Coalesce concurrent launches, and let scheduleExpedited wait
    // for this instead of registering work before WorkManager is up
    // (which threw, was swallowed, and lost the expedited pass).
    _dispatcher = callbackDispatcher;
    return _initializing ??= _initialize(callbackDispatcher);
  }

  static Future<void> _initialize(void Function() callbackDispatcher) async {
    try {
      if (!_initialized) {
        await Workmanager().initialize(callbackDispatcher);
        _initialized = true;
      }
      // Throttle re-asking a refusing platform (see
      // [_lastPeriodicAttemptAt]). Only once WorkManager itself is
      // up: expedited work must never wait on this, and the first
      // attempt after a launch that failed earlier still runs.
      final periodicThrottled = _initialized &&
          periodicRetryThrottled(_lastPeriodicAttemptAt, DateTime.now());
      if (!_periodicRegistered && !periodicThrottled) {
        _lastPeriodicAttemptAt = DateTime.now();
        await Workmanager().registerPeriodicTask(
          periodicUniqueName,
          taskName,
          frequency: const Duration(minutes: 15),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
          backoffPolicy: BackoffPolicy.exponential,
          backoffPolicyDelay: const Duration(minutes: 1),
        );
        _periodicRegistered = true;
      }
    } catch (_) {
      // A phone that refuses background work still syncs in the
      // foreground; never let scheduling break a launch. Whichever
      // step failed stays unmarked, so the next attempt retries
      // exactly that step — and a periodic refusal no longer blocks
      // expedited work once WorkManager itself is up.
    } finally {
      _initializing = null;
    }
  }

  /// Asks for one expedited pass as soon as there is a network —
  /// called when something queues, so a result played offline syncs
  /// when connectivity returns even if the app is closed by then.
  static void scheduleExpedited() {
    if (kIsWeb) return;
    // Captured at ask time, not after the awaits below: a cancel
    // that lands while this request is still in flight wins over
    // it, while a request asked for after the cancel (the next
    // account queueing work) carries the new epoch and proceeds.
    final epoch = _expeditedEpoch;
    final seq = ++_scheduleSeq;
    unawaited(() async {
      final initializing = _initializing;
      if (initializing != null) await initializing;
      if (epoch != _expeditedEpoch) return;
      // One failed initialize at launch used to disable background
      // sync for the whole session silently: retry it here, where
      // work is actually being asked for. Only WorkManager itself
      // gates this pass — a refused periodic registration does not,
      // but a failed periodic registration is retried here too, so
      // it does not stay broken until the next cold launch.
      if (!_initialized || !_periodicRegistered) {
        final dispatcher = _dispatcher;
        if (dispatcher != null) await initialize(dispatcher);
        if (!_initialized) return;
        if (epoch != _expeditedEpoch) return;
      }
      try {
        await _registerOneOffPlatform();
        if (seq > _newestRegisteredSeq) {
          _newestRegisteredSeq = seq;
          _newestRegisteredEpoch = epoch;
        }
        // The cancel landed while registration itself was in
        // flight, so it found nothing to cancel and this pass
        // landed behind it. Undo it — unless a newer request has
        // registered since (asked for after the cancel, e.g. by
        // the next account), whose pass must not be killed here.
        // The undo itself goes through the restoring cancel: a
        // newer request registering while the undo is in flight
        // would otherwise be killed by it, since both passes
        // share one unique name.
        if (epoch != _expeditedEpoch && _newestRegisteredSeq == seq) {
          await _cancelExpeditedPlatform(seq);
        }
      } catch (_) {}
    }());
  }

  /// Cancels the pending expedited pass (sign-out): the account
  /// that queued it is leaving, and the pass would wake only to
  /// find nobody — or the next account — signed in. The periodic
  /// pass stays registered; it no-ops signed out and serves
  /// whoever signs in next. Queued events themselves stay in the
  /// outbox for their owner.
  static Future<void> cancelExpedited() async {
    if (kIsWeb) return;
    // Synchronous, before any await: pending schedule requests
    // still awaiting initialisation/registration see the new
    // epoch and abort (or undo a registration that just landed)
    // instead of registering behind this cancel.
    _expeditedEpoch++;
    _lastCancelSeqSnapshot = _scheduleSeq;
    // Scheduling must never trap a sign-out; a stray pass that
    // survives re-checks the signed-in account before sending.
    await _cancelExpeditedPlatform(_scheduleSeq);
  }

  static Future<void> _registerOneOffPlatform() {
    return Workmanager().registerOneOffTask(
      expeditedUniqueName,
      taskName,
      constraints: Constraints(networkType: NetworkType.connected),
      // `update` maps to Android's appendOrReplace: a wake-up
      // asked for while a pass is already running queues one
      // more pass behind it instead of being dropped by `keep`
      // (the running pass may have already read the outbox
      // before this intent queued). A burst still coalesces:
      // appendOrReplace keeps at most one pending successor.
      existingWorkPolicy: ExistingWorkPolicy.update,
      // workmanager 0.9.0+2 has no expedited flag; a one-off task
      // with a network constraint is the closest the pinned API
      // offers, and it still runs while the app is closed.
      backoffPolicy: BackoffPolicy.exponential,
      backoffPolicyDelay: const Duration(seconds: 30),
    );
  }

  /// Platform cancel of the expedited pass, restoring a newer
  /// request the cancel would otherwise take with it.
  ///
  /// The platform call is asynchronous and both accounts' passes
  /// share one unique name, so ordering is not guaranteed by the
  /// epoch alone: sign-out's cancel can still be in flight when
  /// the next account signs in, queues work and registers its
  /// pass — and then the cancel lands and kills that pass, which
  /// nobody re-asks for. Requests at or below [seqSnapshot] are
  /// the ones this cancel meant to kill; if a newer request (in
  /// the current epoch, so not itself cancelled since) has
  /// registered by the time the cancel lands, register its pass
  /// again. A newer request still registering needs no restore:
  /// it lands after the cancel and stands. If another cancel
  /// lands while the restore registration is in flight, loop and
  /// cancel again, restoring only requests asked for after that
  /// cancel. Bounded: a cancel/restore ping-pong gives up and
  /// leaves the periodic pass (and the pass's own account
  /// re-check) as the backstop.
  static Future<void> _cancelExpeditedPlatform(int seqSnapshot) async {
    var snapshot = seqSnapshot;
    for (var attempt = 0; attempt < 3; attempt++) {
      final epochAtCancel = _expeditedEpoch;
      try {
        await Workmanager().cancelByUniqueName(expeditedUniqueName);
      } catch (_) {
        return;
      }
      if (_newestRegisteredSeq <= snapshot ||
          _newestRegisteredEpoch != _expeditedEpoch) {
        return;
      }
      try {
        await _registerOneOffPlatform();
      } catch (_) {
        return;
      }
      if (_expeditedEpoch == epochAtCancel) return;
      if (_lastCancelSeqSnapshot > snapshot) {
        snapshot = _lastCancelSeqSnapshot;
      }
    }
  }
}
