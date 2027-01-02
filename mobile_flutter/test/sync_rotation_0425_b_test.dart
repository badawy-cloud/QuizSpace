// Sync rotation 04:25 (agent B): error classification, connectivity
// probe-vs-traffic, and the background pass retry decision.
//
// The rules under test: transient/transport failures (401/403/408/
// 429/5xx, handshake, truncated reply, token-fetch failures) retry
// uncounted and never burn the outbox drop ceiling; only a stable
// server validation refusal counts. A site probe answering does not
// confirm the API road, so it must not earn a force-flush. A
// background pass whose refresh reads all failed asks for a retry,
// while backing-off events do not force one.
import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/services/background_sync.dart';
import 'package:quizspace_mobile/services/connectivity_service.dart';
import 'package:quizspace_mobile/services/offline_queue.dart';

void main() {
  group('isTransientSyncStatusCode', () {
    test('session/rate/timeout/server statuses are transient', () {
      for (final status in [401, 403, 408, 429, 500, 502, 503]) {
        expect(isTransientSyncStatusCode(status), isTrue, reason: '$status');
      }
    });

    test('stable validation refusals are not transient', () {
      for (final status in [200, 400, 404, 409, 410, 413, 422]) {
        expect(isTransientSyncStatusCode(status), isFalse, reason: '$status');
      }
    });
  });

  group('syncFlushOutcomeForError', () {
    test('transport-shaped failures retry uncounted', () {
      const uncounted = OfflineFlushOutcome.retryLater;
      expect(
          syncFlushOutcomeForError(
              const OfflineNetworkException('offline')),
          uncounted);
      expect(
          syncFlushOutcomeForError(
              const MobileSessionException('stumble', transient: true)),
          uncounted);
      expect(syncFlushOutcomeForError(const HandshakeException('tls')),
          uncounted);
      expect(syncFlushOutcomeForError(const FormatException('truncated')),
          uncounted);
      expect(syncFlushOutcomeForError(TimeoutException('hung')), uncounted);
      expect(
          syncFlushOutcomeForError(
              const SocketException('no route')),
          uncounted);
      expect(
          syncFlushOutcomeForError(
              firebase.FirebaseAuthException(code: 'user-token-expired')),
          uncounted);
    });

    test('judged refusals and unknown errors count toward the ceiling', () {
      expect(
          syncFlushOutcomeForError(
              const MobileSessionException('refused', code: 'not_allowed')),
          OfflineFlushOutcome.retryLaterCounted);
      expect(syncFlushOutcomeForError(StateError('poison')),
          OfflineFlushOutcome.retryLaterCounted);
    });
  });

  group('backgroundPassShouldRetry', () {
    test('queue empty but every refresh read failed: retry', () {
      expect(
          backgroundPassShouldRetry(
              remainingCount: 0, dueRemainingCount: 0, refreshedCount: 0),
          isTrue);
    });

    test('queue empty and something refreshed: success', () {
      expect(
          backgroundPassShouldRetry(
              remainingCount: 0, dueRemainingCount: 0, refreshedCount: 3),
          isFalse);
    });

    test('backing-off events do not force a retry', () {
      expect(
          backgroundPassShouldRetry(
              remainingCount: 2, dueRemainingCount: 0, refreshedCount: 0),
          isFalse);
    });

    test('due events remaining: retry', () {
      expect(
          backgroundPassShouldRetry(
              remainingCount: 2, dueRemainingCount: 1, refreshedCount: 5),
          isTrue);
    });
  });

  group('ConnectivityService probe vs traffic', () {
    test('probe online does not confirm the API road', () async {
      final service = ConnectivityService(probe: () async => true);
      addTearDown(service.stop);
      service.start();
      await service.checkNow();
      expect(service.isOnline, isTrue);
      expect(service.trafficConfirmedOnline, isFalse);
      expect(service.trafficOnlineTick.value, 0);
    });

    test('real traffic confirms once; probe after failure does not',
        () async {
      var probeAnswer = true;
      final service = ConnectivityService(probe: () async => probeAnswer);
      addTearDown(service.stop);
      service.start();
      await service.checkNow();

      service.reportOnline();
      expect(service.trafficConfirmedOnline, isTrue);
      expect(service.trafficOnlineTick.value, 1);
      // Repeated successes do not tick again.
      service.reportOnline();
      expect(service.trafficOnlineTick.value, 1);

      // API down, site up: the probe flips the banner back online
      // but must not confirm the road or tick a force-flush.
      service.reportOffline();
      expect(service.isOffline, isTrue);
      expect(service.trafficConfirmedOnline, isFalse);
      probeAnswer = true;
      await service.checkNow();
      expect(service.isOnline, isTrue);
      expect(service.trafficConfirmedOnline, isFalse);
      expect(service.trafficOnlineTick.value, 1);

      // The next real success confirms and ticks exactly once.
      service.reportOnline();
      expect(service.trafficConfirmedOnline, isTrue);
      expect(service.trafficOnlineTick.value, 2);
    });

    test('probe failure clears a traffic confirmation', () async {
      var probeAnswer = true;
      final service = ConnectivityService(probe: () async => probeAnswer);
      addTearDown(service.stop);
      service.start();
      await service.checkNow();
      service.reportOnline();
      expect(service.trafficConfirmedOnline, isTrue);
      probeAnswer = false;
      await service.checkNow();
      expect(service.isOffline, isTrue);
      expect(service.trafficConfirmedOnline, isFalse);
    });
  });
}
