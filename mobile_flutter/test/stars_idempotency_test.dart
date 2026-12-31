// Stars pay per completion with no daily cap, so a lost response must not
// pay twice: every award mints its idempotency key before the first send,
// the queued intent carries that same key, and the flush presents it again.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/offline_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the repository mints and forwards a key for stars and secret word',
      () {
    final source =
        File('lib/data/quizspace_repository.dart').readAsStringSync();
    // Both awards mint before sending and queue under the same key.
    expect('client_event_key'.allMatches(source).length,
        greaterThanOrEqualTo(6));
    expect(source, contains("'dedupe_key': clientEventKey"));
    // The flush handlers present the queued key, never a fresh one.
    expect(
        source,
        contains(
            "(event.payload['client_event_key'] ?? event.id).toString()"));
  });

  test('a queued stars award keeps its key across a kill', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final queue = OfflineQueue(prefs: prefs);
    final key = OfflineQueue.newEventId();
    await queue.enqueue(
      type: 'game_stars',
      ownerUid: 'u1',
      payload: {
        'game': 'secret_word',
        'level': 3,
        'stars': 3,
        'client_event_key': key,
        'dedupe_key': key,
      },
      id: key,
    );
    final revived = OfflineQueue(prefs: prefs);
    final pending = await revived.pendingFor('u1');
    expect(pending.length, 1);
    expect(pending.single.id, key);
    expect(pending.single.payload['client_event_key'], key);
  });
}
