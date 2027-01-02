import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import '../data/quizspace_repository.dart';
import '../security/app_integrity.dart';
import 'background_sync_scheduler.dart';
import 'offline_queue.dart';

/// The background half of sync: what runs when the app is closed and
/// Android grants the periodic/expedited pass (see
/// [BackgroundSyncScheduler] for the platform's honest limits).
///
/// One pass does both directions for the signed-in account:
///   1. flush the durable outbox — quiz results, game runs, stars,
///      secret-word clears, notification/bookmark housekeeping — each
///      under its stable idempotency key, so a pass that dies halfway
///      and reruns cannot double-credit anything;
///   2. refresh the read caches (profile with plan, my quizzes and
///      completions, game progress, balances, unread counts, Cosmo
///      history) so opening the app finds state already synced
///      instead of starting to sync then.
///
/// Signed out, the pass is a no-op success: queued events belong to
/// their owner and flush when that account signs back in.

/// WorkManager entry point. Must stay a top-level function: the
/// platform starts a fresh isolate and calls it by name.
@pragma('vm:entry-point')
void quizSpaceBackgroundSyncDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      return await runBackgroundSyncPass();
    } catch (_) {
      // Returning false asks WorkManager to retry with its backoff;
      // the outbox itself is durable either way.
      return false;
    }
  });
}

/// One sync pass. Also callable from the foreground (resume/sign-in)
/// so both paths run exactly the same work.
Future<bool> runBackgroundSyncPass() async {
  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  if (supabaseUrl.isEmpty || supabaseAnonKey.isEmpty) return true;

  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Already initialized in this isolate.
  }
  // The background isolate never ran main()'s integrity inspection.
  // Run it here so a modified build cannot use background sync as a
  // quieter door to the backend; an unverifiable platform side does
  // not block, exactly as at launch.
  final integrity = await inspectAppIntegrity();
  AppIntegrityGuard.record(integrity);
  if (integrity.blocksApp) return true;

  final user = firebase.FirebaseAuth.instance.currentUser;
  if (user == null) return true;

  final repository = QuizSpaceRepository(
    supabaseUrl: supabaseUrl,
    supabaseAnonKey: supabaseAnonKey,
  );
  // The queue re-checks its owner before every event (the
  // repository's ownerStillActive guard, plus each handler's own
  // expected-uid guard), so an account switch mid-pass stops the
  // flush instead of sending the old account's events under the
  // new token. Re-check here too before the refresh reads, which
  // answer for whoever is signed in now.
  final judged = await OfflineQueue.instance.flush(user.uid, force: true);
  if (firebase.FirebaseAuth.instance.currentUser?.uid != user.uid) {
    return true;
  }
  final refreshed = await repository.refreshReadStateCaches();
  if (kDebugMode) {
    debugPrint('background sync: judged=$judged refreshed=$refreshed');
  }
  if (firebase.FirebaseAuth.instance.currentUser?.uid != user.uid) {
    return true;
  }
  final remaining = await OfflineQueue.instance.pendingFor(user.uid);
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  return !backgroundPassShouldRetry(
    remainingCount: remaining.length,
    dueRemainingCount:
        remaining.where((event) => event.nextAttemptAtMs <= nowMs).length,
    refreshedCount: refreshed,
  );
}

/// Whether a finished pass should ask WorkManager to retry it.
///
/// - Events still due (queued during the pass, or never attempted):
///   retry, they can land now.
/// - Queue empty but every refresh read failed: retry — the pass
///   proved nothing about the road, and reporting success used to
///   leave the caches stale until the next periodic pass.
/// - Events remain but all are backing off until a future time:
///   do not force-retry. The retry would re-run the pass with a
///   forced flush and defeat the very backoff those events are
///   serving; the periodic pass (and their own clocks) cover them.
@visibleForTesting
bool backgroundPassShouldRetry({
  required int remainingCount,
  required int dueRemainingCount,
  required int refreshedCount,
}) {
  if (dueRemainingCount > 0) return true;
  if (remainingCount > 0) return false;
  return refreshedCount == 0;
}
