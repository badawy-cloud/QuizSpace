// Sync rotation 10:55 (agent B), second adversarial pass over
// background sync + connectivity.
//
// Defects pinned here:
// - Sign-out's cancelExpedited lost to a scheduleExpedited still
//   awaiting initialisation/registration: the cancel found nothing
//   registered yet, then the pending schedule registered the pass
//   sign-out meant to kill. A request asked for after the cancel
//   (next account) must still work and must not be killed by the
//   older request landing behind it.
// - A platform refusing periodic work was re-asked on every enqueue.
// - ConnectivityService.checkNow joined a probe that a real-traffic
//   report had already made stale, so the explicit check silently
//   checked nothing; stop() left a stale online=true behind.
// - Overlapping background passes in one isolate ran concurrently
//   (duplicate cache refreshes, snapshot merges overwriting each
//   other) instead of joining + one fresh follow-up.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/background_sync.dart';
import 'package:quizspace_mobile/services/background_sync_scheduler.dart';
import 'package:quizspace_mobile/services/connectivity_service.dart';
import 'package:workmanager/workmanager.dart';

class _FakeWorkmanager extends WorkmanagerPlatform {
  int initializeCalls = 0;
  int periodicCalls = 0;
  int oneOffCalls = 0;
  int cancelCalls = 0;

  bool refusePeriodic = false;
  Completer<void>? initializeGate;

  /// When set, only the first one-off registration waits on it.
  Completer<void>? firstOneOffGate;

  @override
  Future<void> initialize(Function callbackDispatcher,
      {@Deprecated(
          'Use WorkmanagerDebug handlers instead. This parameter has no effect.')
      bool isInDebugMode = false}) async {
    initializeCalls++;
    await initializeGate?.future;
  }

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
  }) async {
    periodicCalls++;
    if (refusePeriodic) throw Exception('periodic registration refused');
  }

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
  }
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  group('BackgroundSyncScheduler cancel race', () {
    late _FakeWorkmanager fake;

    setUp(() {
      BackgroundSyncScheduler.debugResetForTest();
      fake = _FakeWorkmanager();
      WorkmanagerPlatform.instance = fake;
    });

    test('cancel during initialisation stops the pending schedule',
        () async {
      fake.initializeGate = Completer<void>();
      unawaited(BackgroundSyncScheduler.initialize(() {}));
      BackgroundSyncScheduler.scheduleExpedited();
      await BackgroundSyncScheduler.cancelExpedited();
      fake.initializeGate!.complete();
      await _settle();
      expect(fake.oneOffCalls, 0,
          reason: 'the pre-cancel request must not register behind '
              'the cancel');

      // A request asked for after the cancel (next account) works.
      BackgroundSyncScheduler.scheduleExpedited();
      await _settle();
      expect(fake.oneOffCalls, 1);
    });

    test('cancel during registration undoes the landed pass', () async {
      await BackgroundSyncScheduler.initialize(() {});
      fake.firstOneOffGate = Completer<void>();
      BackgroundSyncScheduler.scheduleExpedited();
      await _settle();
      expect(fake.oneOffCalls, 1, reason: 'registration is in flight');

      await BackgroundSyncScheduler.cancelExpedited();
      fake.firstOneOffGate!.complete();
      await _settle();
      expect(fake.cancelCalls, 2,
          reason: 'explicit cancel plus the undo of the pass that '
              'landed behind it');
    });

    test('older request landing late does not kill the newer pass',
        () async {
      await BackgroundSyncScheduler.initialize(() {});
      fake.firstOneOffGate = Completer<void>();
      BackgroundSyncScheduler.scheduleExpedited(); // older, gated
      await _settle();
      await BackgroundSyncScheduler.cancelExpedited();
      BackgroundSyncScheduler.scheduleExpedited(); // newer, lands now
      await _settle();
      expect(fake.oneOffCalls, 2);

      fake.firstOneOffGate!.complete();
      await _settle();
      expect(fake.cancelCalls, 1,
          reason: 'only the explicit cancel; the newer pass stands');
    });

    test('refused periodic work is not re-asked on every enqueue',
        () async {
      fake.refusePeriodic = true;
      await BackgroundSyncScheduler.initialize(() {});
      expect(fake.periodicCalls, 1);

      for (var i = 0; i < 3; i++) {
        BackgroundSyncScheduler.scheduleExpedited();
        await _settle();
      }
      expect(fake.oneOffCalls, 3,
          reason: 'expedited work is never blocked by the refusal');
      expect(fake.periodicCalls, 1,
          reason: 'periodic retry is throttled, not per-enqueue');
    });
  });

  group('ConnectivityService stale probe', () {
    test('checkNow after a traffic report runs a fresh probe', () async {
      final gates = <Completer<bool>>[];
      final service = ConnectivityService(probe: () {
        final gate = Completer<bool>();
        gates.add(gate);
        return gate.future;
      });
      addTearDown(service.stop);

      service.start();
      expect(gates, hasLength(1));
      // Real traffic fails while probe 1 is out: probe 1 is stale.
      service.reportOffline();
      final checked = service.checkNow();

      gates[0].complete(true); // stale answer, must be discarded
      await _settle();
      expect(service.isOffline, isTrue,
          reason: 'the stale probe must not flip the banner');
      expect(gates, hasLength(2),
          reason: 'the explicit check queued one fresh probe');

      gates[1].complete(true);
      expect(await checked, isTrue);
      expect(service.isOnline, isTrue);
      expect(service.trafficConfirmedOnline, isFalse,
          reason: 'a probe still does not confirm the API road');
    });

    test('concurrent checks in one generation share one probe', () async {
      final gate = Completer<bool>();
      var calls = 0;
      final service = ConnectivityService(probe: () {
        calls++;
        return gate.future;
      });
      addTearDown(service.stop);

      service.start();
      final a = service.checkNow();
      final b = service.checkNow();
      expect(calls, 1);
      gate.complete(false);
      expect(await a, isFalse);
      expect(await b, isFalse);
      expect(calls, 1);
    });

    test('stop forgets the last answer; restart probes again', () async {
      var calls = 0;
      final service = ConnectivityService(probe: () async {
        calls++;
        return true;
      });
      addTearDown(service.stop);

      service.start();
      await service.checkNow();
      expect(service.isOnline, isTrue);

      service.stop();
      expect(service.online.value, isNull);
      expect(service.isOnline, isFalse);
      expect(service.isOffline, isFalse);

      service.start();
      await service.checkNow();
      expect(calls, 2);
      expect(service.isOnline, isTrue);
    });
  });

  group('BackgroundPassCoordinator', () {
    test('overlapping callers join and queue one follow-up', () async {
      final gate = Completer<void>();
      var calls = 0;
      final coordinator = BackgroundPassCoordinator(() async {
        calls++;
        if (calls == 1) await gate.future;
        return calls == 2;
      });

      final a = coordinator.run();
      final b = coordinator.run();
      final c = coordinator.run();
      gate.complete();

      expect(await a, isTrue);
      expect(await b, isTrue);
      expect(await c, isTrue);
      expect(calls, 2,
          reason: 'three overlapping asks, one pass + one follow-up');
    });

    test('follow-up chain is capped', () async {
      var calls = 0;
      late BackgroundPassCoordinator coordinator;
      coordinator = BackgroundPassCoordinator(() async {
        calls++;
        // Every pass asks for another, as a push burst would.
        unawaited(coordinator.run());
        return true;
      });

      expect(await coordinator.run(), isTrue);
      expect(calls, 3);
    });

    test('a throwing pass does not wedge later runs', () async {
      var calls = 0;
      final coordinator = BackgroundPassCoordinator(() async {
        calls++;
        if (calls == 1) throw StateError('boom');
        return true;
      });

      await expectLater(coordinator.run(), throwsStateError);
      expect(await coordinator.run(), isTrue);
      expect(calls, 2);
    });
  });
}
