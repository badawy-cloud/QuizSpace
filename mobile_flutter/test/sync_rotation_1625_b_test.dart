// Sync rotation 16:25 (agent B), second pass over background
// sync scheduling + the pass coordinator.
//
// Defects pinned here:
// - A caller arriving in the microtask window after the final
//   pass finished but before the chain's completer delivered
//   still joined the dead chain; its rerun request was recorded
//   against a loop that would never read it, so the work waited
//   for the periodic pass.
// - A chain cap below one reported success without running a
//   single pass.
// - Sign-out's platform cancel, still in flight while the next
//   account registered its expedited pass under the same unique
//   name, landed afterwards and killed that pass; nobody
//   re-asked for it. Same for the undo-cancel of a registration
//   that landed behind a cancel.
// - The periodic-registration retry throttle read a wall clock
//   moved backwards as "inside the interval", blocking the
//   retry until the clock caught up plus the whole interval.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/background_sync.dart';
import 'package:quizspace_mobile/services/background_sync_scheduler.dart';
import 'package:workmanager/workmanager.dart';

class _FakeWorkmanager extends WorkmanagerPlatform {
  int oneOffCalls = 0;
  int cancelCalls = 0;

  /// When set, the first one-off registration waits on it.
  Completer<void>? firstOneOffGate;

  /// Cancel call number (1-based) that waits on [cancelGate].
  int? gatedCancelCall;
  Completer<void>? cancelGate;

  @override
  Future<void> initialize(Function callbackDispatcher,
      {@Deprecated(
          'Use WorkmanagerDebug handlers instead. This parameter has no effect.')
      bool isInDebugMode = false}) async {}

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
  }) async {}

  @override
  Future<void> registerOneOffTask(
    String uniqueName,
    String taskName, {
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    OutOfQuotaPolicy? outOfQuotaPolicy,
  }) async {
    oneOffCalls++;
    if (oneOffCalls == 1) await firstOneOffGate?.future;
  }

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {
    cancelCalls++;
    if (cancelCalls == gatedCancelCall) await cancelGate?.future;
  }
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  group('BackgroundPassCoordinator completion window', () {
    test('caller arriving as the chain ends starts a fresh chain',
        () async {
      var calls = 0;
      final coordinator = BackgroundPassCoordinator(() async {
        calls++;
        return true;
      });

      final first = coordinator.run();
      // Queued behind the chain's resumption after its only pass:
      // the final pass has finished, but the result has not been
      // delivered yet. This caller must not join the dead chain.
      late Future<bool> joined;
      scheduleMicrotask(() => joined = coordinator.run());

      expect(await first, isTrue);
      await _settle();
      expect(await joined, isTrue);
      expect(calls, 2,
          reason: 'the late caller runs its own pass instead of '
              'joining a finished chain and losing its rerun');
    });

    test('a cap below one still runs the asked-for pass', () async {
      var calls = 0;
      final coordinator = BackgroundPassCoordinator(
        () async {
          calls++;
          return true;
        },
        maxPassesPerChain: 0,
      );

      expect(await coordinator.run(), isTrue);
      expect(calls, 1);
    });

    test('a rerun dropped by the cap does not haunt the next chain',
        () async {
      var calls = 0;
      late BackgroundPassCoordinator coordinator;
      var reask = true;
      coordinator = BackgroundPassCoordinator(
        () async {
          calls++;
          if (reask) unawaited(coordinator.run());
          return true;
        },
        maxPassesPerChain: 1,
      );

      expect(await coordinator.run(), isTrue);
      expect(calls, 1, reason: 'cap of one: the re-ask is dropped');

      reask = false;
      expect(await coordinator.run(), isTrue);
      expect(calls, 2,
          reason: 'no phantom follow-up from the dropped re-ask');
    });
  });

  group('BackgroundSyncScheduler cancel landing late', () {
    late _FakeWorkmanager fake;

    setUp(() {
      BackgroundSyncScheduler.debugResetForTest();
      fake = _FakeWorkmanager();
      WorkmanagerPlatform.instance = fake;
    });

    test('cancel in flight does not kill the next account pass',
        () async {
      await BackgroundSyncScheduler.initialize(() {});
      BackgroundSyncScheduler.scheduleExpedited();
      await _settle();
      expect(fake.oneOffCalls, 1);

      // Sign-out: the platform cancel is in flight, gated.
      fake.gatedCancelCall = 1;
      fake.cancelGate = Completer<void>();
      final cancelling = BackgroundSyncScheduler.cancelExpedited();
      await _settle();
      expect(fake.cancelCalls, 1);

      // The next account queues work and registers its pass while
      // the cancel is still in flight.
      BackgroundSyncScheduler.scheduleExpedited();
      await _settle();
      expect(fake.oneOffCalls, 2);

      // The cancel lands now, on the shared unique name: the
      // newer pass must be restored, not silently dropped.
      fake.cancelGate!.complete();
      await cancelling;
      await _settle();
      expect(fake.oneOffCalls, 3,
          reason: 'the newer pass is re-registered after the '
              'late cancel lands on it');
      expect(fake.cancelCalls, 1);
    });

    test('undo-cancel in flight does not kill a newer pass', () async {
      await BackgroundSyncScheduler.initialize(() {});
      fake.firstOneOffGate = Completer<void>();
      BackgroundSyncScheduler.scheduleExpedited(); // older, gated
      await _settle();
      await BackgroundSyncScheduler.cancelExpedited();
      expect(fake.cancelCalls, 1);

      // The older registration lands behind the cancel; its undo
      // cancel is gated in flight.
      fake.gatedCancelCall = 2;
      fake.cancelGate = Completer<void>();
      fake.firstOneOffGate!.complete();
      await _settle();
      expect(fake.cancelCalls, 2, reason: 'undo cancel is in flight');

      // A newer request registers while the undo is in flight.
      BackgroundSyncScheduler.scheduleExpedited();
      await _settle();
      expect(fake.oneOffCalls, 2);

      fake.cancelGate!.complete();
      await _settle();
      expect(fake.oneOffCalls, 3,
          reason: 'the newer pass is restored after the undo '
              'cancel lands on the shared unique name');
    });

    test('plain cancel restores nothing', () async {
      await BackgroundSyncScheduler.initialize(() {});
      BackgroundSyncScheduler.scheduleExpedited();
      await _settle();
      expect(fake.oneOffCalls, 1);

      await BackgroundSyncScheduler.cancelExpedited();
      await _settle();
      expect(fake.cancelCalls, 1);
      expect(fake.oneOffCalls, 1,
          reason: 'no newer request, no spurious re-register');
    });
  });

  group('periodicRetryThrottled', () {
    final attempt = DateTime(2027, 1, 2, 16, 0);

    test('no previous attempt is never throttled', () {
      expect(
          BackgroundSyncScheduler.periodicRetryThrottled(null, attempt),
          isFalse);
    });

    test('inside the interval is throttled, at it is not', () {
      expect(
          BackgroundSyncScheduler.periodicRetryThrottled(
              attempt, attempt.add(const Duration(minutes: 4, seconds: 59))),
          isTrue);
      expect(
          BackgroundSyncScheduler.periodicRetryThrottled(
              attempt, attempt.add(const Duration(minutes: 5))),
          isFalse);
    });

    test('a wall clock moved backwards does not wedge the retry', () {
      expect(
          BackgroundSyncScheduler.periodicRetryThrottled(
              attempt, attempt.subtract(const Duration(hours: 2))),
          isFalse);
    });
  });
}
