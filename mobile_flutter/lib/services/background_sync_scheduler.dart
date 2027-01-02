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
      if (!_periodicRegistered) {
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
    unawaited(() async {
      final initializing = _initializing;
      if (initializing != null) await initializing;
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
      }
      try {
        await Workmanager().registerOneOffTask(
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
    try {
      await Workmanager().cancelByUniqueName(expeditedUniqueName);
    } catch (_) {
      // Scheduling must never trap a sign-out; a stray pass that
      // survives re-checks the signed-in account before sending.
    }
  }
}
