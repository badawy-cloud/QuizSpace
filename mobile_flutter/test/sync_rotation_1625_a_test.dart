// Sync rotation 16:25 (agent A), second pass over the offline queue:
// duplicate explicit-id enqueue, stored duplicates and the load cap,
// stable flush order for equal timestamps, non-scalar dedupe keys,
// the payload size cap, owner/type trimming at the API boundary,
// oldest-first eviction, drained-flush judged counts, and the retry
// timer arming when a handler registers late.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/offline_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SharedPreferences> freshPrefs(
    [Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  return SharedPreferences.getInstance();
}

Map<String, dynamic> row({
  required String id,
  String type = 'notification_read',
  String owner = 'u1',
  Map<String, dynamic> payload = const {},
  int createdAtMs = 1000,
}) =>
    {
      'id': id,
      'type': type,
      'owner_uid': owner,
      'payload': payload,
      'created_at_ms': createdAtMs,
      'attempts': 0,
      'failures': 0,
      'next_attempt_at_ms': 0,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('re-enqueueing an explicit id replaces the row, counters kept',
      () async {
    final queue = OfflineQueue(prefs: await freshPrefs());
    var outcome = OfflineFlushOutcome.retryLaterCounted;
    queue.registerHandler('game_stars', (_) async => outcome);
    await queue.enqueue(
        type: 'game_stars', ownerUid: 'u1', payload: {'stars': 1}, id: 'key-1');
    await queue.flush('u1', force: true); // counted failure: attempts 1
    final again = await queue.enqueue(
        type: 'game_stars', ownerUid: 'u1', payload: {'stars': 3}, id: 'key-1');
    final pending = await queue.pendingFor('u1');
    expect(pending.length, 1, reason: 'no twin row for one idempotency key');
    expect(pending.single.payload['stars'], 3);
    expect(pending.single.attempts, 1,
        reason: 're-queueing must not reset the drop ceiling');
    expect(pending.single.failures, 1);
    expect(pending.single.nextAttemptAtMs, greaterThan(0),
        reason: 'backoff clock carries over');
    expect(again?.id, 'key-1');
    outcome = OfflineFlushOutcome.done;
    await queue.flush('u1', force: true);
    expect(await queue.pendingFor('u1'), isEmpty);
  });

  test('same id under another type or owner is a different intent', () async {
    final queue = OfflineQueue(prefs: await freshPrefs());
    await queue.enqueue(
        type: 'game_stars', ownerUid: 'u1', payload: {}, id: 'k');
    await queue.enqueue(
        type: 'secret_word_clear', ownerUid: 'u1', payload: {}, id: 'k');
    await queue.enqueue(
        type: 'game_stars', ownerUid: 'u2', payload: {}, id: 'k');
    expect((await queue.pendingFor('u1')).length, 2);
    expect((await queue.pendingFor('u2')).length, 1);
  });

  test('stored duplicate rows load once, keeping the last copy', () async {
    final stored = jsonEncode([
      row(id: 'k', payload: {'v': 1}),
      row(id: 'other', payload: {'v': 9}),
      row(id: 'k', payload: {'v': 2}),
    ]);
    final queue =
        OfflineQueue(prefs: await freshPrefs({'qs_offline_queue_v1': stored}));
    final pending = await queue.pendingFor('u1');
    expect(pending.length, 2);
    expect(pending.firstWhere((e) => e.id == 'k').payload['v'], 2);
  });

  test('a stored queue past the cap trims housekeeping, keeps the quiz',
      () async {
    final stored = jsonEncode([
      row(id: 'quiz', type: 'quiz_attempt', createdAtMs: 1),
      for (var i = 0; i < OfflineQueue.maxEvents; i++)
        row(id: 'h$i', createdAtMs: 1000 + i),
    ]);
    final queue =
        OfflineQueue(prefs: await freshPrefs({'qs_offline_queue_v1': stored}));
    final pending = await queue.pendingFor('u1');
    expect(pending.length, OfflineQueue.maxEvents);
    expect(pending.any((e) => e.id == 'quiz'), isTrue);
    expect(pending.any((e) => e.id == 'h0'), isFalse,
        reason: 'oldest housekeeping is the victim');
  });

  test('equal priority and timestamp flush in stored queue order', () async {
    final stored = jsonEncode([
      for (var i = 0; i < 30; i++) row(id: 'e$i', createdAtMs: 5000),
    ]);
    final queue =
        OfflineQueue(prefs: await freshPrefs({'qs_offline_queue_v1': stored}));
    final sent = <String>[];
    queue.registerHandler('notification_read', (event) async {
      sent.add(event.id);
      return OfflineFlushOutcome.done;
    });
    await queue.flush('u1', force: true);
    expect(sent, [for (var i = 0; i < 30; i++) 'e$i']);
  });

  test('non-scalar dedupe keys never collide with a string key', () async {
    final queue = OfflineQueue(prefs: await freshPrefs());
    await queue.enqueue(type: 'bookmark_add', ownerUid: 'u1', payload: {
      'dedupe_key': ['a']
    });
    await queue.enqueue(
        type: 'bookmark_add', ownerUid: 'u1', payload: {'dedupe_key': '[a]'});
    expect((await queue.pendingFor('u1')).length, 2,
        reason: "['a'] stringified must not remove the '[a]' intent");
    // An integral numeric key and its string form are the same key.
    await queue.enqueue(
        type: 'bookmark_add', ownerUid: 'u1', payload: {'dedupe_key': 123});
    await queue.enqueue(
        type: 'bookmark_add',
        ownerUid: 'u1',
        payload: {'dedupe_key': '123', 'v': 2});
    final pending = await queue.pendingFor('u1');
    expect(pending.length, 3);
    expect(pending.last.payload['v'], 2);
  });

  test('an oversized payload is refused, nothing queued', () async {
    final queue = OfflineQueue(prefs: await freshPrefs());
    final queued = await queue.enqueue(
      type: 'quiz_attempt',
      ownerUid: 'u1',
      payload: {'blob': 'x' * (OfflineQueue.maxPayloadChars + 1)},
    );
    expect(queued, isNull);
    expect(await queue.pendingFor('u1'), isEmpty);
  });

  test('owner and type padding is trimmed at every boundary', () async {
    final queue = OfflineQueue(prefs: await freshPrefs());
    final sent = <String>[];
    queue.registerHandler(' game_stars ', (event) async {
      sent.add(event.id);
      return OfflineFlushOutcome.done;
    });
    await queue.enqueue(
        type: ' game_stars ', ownerUid: ' u1 ', payload: {}, id: 'k');
    expect((await queue.pendingFor(' u1 ')).length, 1);
    queue.setActiveOwner(' u1 ');
    expect(queue.pendingCount.value, 1);
    expect(await queue.flush(' u1 ', force: true), 1);
    expect(sent, ['k']);
    expect(queue.pendingCount.value, 0);
  });

  test('eviction takes the oldest, not the first in list order', () async {
    // Full queue stored newest-first: list order and age disagree.
    final stored = jsonEncode([
      for (var i = 0; i < OfflineQueue.maxEvents; i++)
        row(id: 'h$i', createdAtMs: 100000 - i),
    ]);
    final queue =
        OfflineQueue(prefs: await freshPrefs({'qs_offline_queue_v1': stored}));
    await queue.enqueue(
        type: 'notification_read', ownerUid: 'u1', payload: {}, id: 'new');
    final pending = await queue.pendingFor('u1');
    expect(pending.length, OfflineQueue.maxEvents);
    expect(pending.any((e) => e.id == 'new'), isTrue);
    expect(
        pending.any((e) => e.id == 'h${OfflineQueue.maxEvents - 1}'), isFalse,
        reason: 'the oldest row is last in the list and must go first');
    expect(pending.any((e) => e.id == 'h0'), isTrue);
  });

  test('judged count includes a drained same-owner repeat pass', () async {
    final queue = OfflineQueue(prefs: await freshPrefs());
    var first = true;
    queue.registerHandler('game_stars', (event) async {
      if (first) {
        first = false;
        await queue.enqueue(
            type: 'game_stars', ownerUid: 'u1', payload: {}, id: 'late');
        // Asked mid-pass: registers a pending repeat for this owner.
        await queue.flush('u1', force: true);
      }
      return OfflineFlushOutcome.done;
    });
    await queue.enqueue(
        type: 'game_stars', ownerUid: 'u1', payload: {}, id: 'early');
    final judged = await queue.flush('u1', force: true);
    expect(judged, 2, reason: 'early judged in pass one, late in the drain');
    expect(await queue.pendingFor('u1'), isEmpty);
  });

  test('registering a handler late arms the retry timer for due events',
      () async {
    final stored = jsonEncode([row(id: 'k', type: 'late_type')]);
    final queue =
        OfflineQueue(prefs: await freshPrefs({'qs_offline_queue_v1': stored}));
    expect((await queue.pendingFor('u1')).length, 1);
    var sent = 0;
    queue.registerHandler('late_type', (event) async {
      sent++;
      return OfflineFlushOutcome.done;
    });
    // The timer's minimum wait is one second.
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    expect(sent, 1);
    expect(await queue.pendingFor('u1'), isEmpty);
  });
}
