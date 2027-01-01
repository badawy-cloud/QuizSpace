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

  static bool _initialized = false;
  static Future<void>? _initializing;
  static void Function()? _dispatcher;

  /// Registers the periodic pass (15 minutes is Android's floor for
  /// periodic work) and remembers that expedited requests may be
  /// made. Safe to call on every launch: `keep` leaves the existing
  /// schedule untouched instead of resetting its clock.
  static Future<void> initialize(void Function() callbackDispatcher) {
    if (_initialized || kIsWeb) return Future<void>.value();
    // Coalesce concurrent launches, and let scheduleExpedited wait
    // for this instead of registering work before WorkManager is up
    // (which threw, was swallowed, and lost the expedited pass).
    _dispatcher = callbackDispatcher;
    return _initializing ??= _initialize(callbackDispatcher);
  }

  static Future<void> _initialize(void Function() callbackDispatcher) async {
    try {
      await Workmanager().initialize(callbackDispatcher);
      await Workmanager().registerPeriodicTask(
        periodicUniqueName,
        taskName,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        backoffPolicy: BackoffPolicy.exponential,
        backoffPolicyDelay: const Duration(minutes: 1),
      );
      _initialized = true;
    } catch (_) {
      // A phone that refuses background work still syncs in the
      // foreground; never let scheduling break a launch.
      _initialized = false;
    } finally {
      _initializing = null;
    }
  }

  /// Asks for one expedited pass as soon as there is a network —
  /// called when something queues, so a result played offline syncs
  /// when connectivity returns even if the app is closed by then.
  /// `keep` coalesces a burst of enqueues into the pending pass.
  static void scheduleExpedited() {
    if (kIsWeb) return;
    unawaited(() async {
      final initializing = _initializing;
      if (initializing != null) await initializing;
      // One failed initialize at launch used to disable background
      // sync for the whole session silently: retry it here, where
      // work is actually being asked for.
      if (!_initialized) {
        final dispatcher = _dispatcher;
        if (dispatcher == null) return;
        await initialize(dispatcher);
        if (!_initialized) return;
      }
      try {
        await Workmanager().registerOneOffTask(
          expeditedUniqueName,
          taskName,
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingWorkPolicy.keep,
          // workmanager 0.9.0+2 has no expedited flag; a one-off task
          // with a network constraint is the closest the pinned API
          // offers, and it still runs while the app is closed.
          backoffPolicy: BackoffPolicy.exponential,
          backoffPolicyDelay: const Duration(seconds: 30),
        );
      } catch (_) {}
    }());
  }
}
