import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One thing the member did offline that the server still has to judge:
/// a finished game run, its stars, a cleared secret-word stage, a quiz
/// attempt. The queue only carries the intent (game + score, answers +
/// attempt key); coins, stars and scores are still decided by the server
/// when the event finally lands, never invented on the phone.
class OfflineEvent {
  const OfflineEvent({
    required this.id,
    required this.type,
    required this.ownerUid,
    required this.payload,
    required this.createdAtMs,
    this.attempts = 0,
  });

  final String id;
  final String type;

  /// Events belong to the account that made them. A different account
  /// signing in on the same phone never flushes (or earns) them.
  final String ownerUid;
  final Map<String, dynamic> payload;
  final int createdAtMs;
  final int attempts;

  OfflineEvent retried() => OfflineEvent(
        id: id,
        type: type,
        ownerUid: ownerUid,
        payload: payload,
        createdAtMs: createdAtMs,
        attempts: attempts + 1,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'type': type,
        'owner_uid': ownerUid,
        'payload': payload,
        'created_at_ms': createdAtMs,
        'attempts': attempts,
      };

  static OfflineEvent? fromMap(Map<String, dynamic> map) {
    final id = (map['id'] ?? '').toString();
    final type = (map['type'] ?? '').toString();
    final ownerUid = (map['owner_uid'] ?? '').toString();
    final payload = map['payload'];
    if (id.isEmpty || type.isEmpty || ownerUid.isEmpty || payload is! Map) {
      return null;
    }
    return OfflineEvent(
      id: id,
      type: type,
      ownerUid: ownerUid,
      payload: Map<String, dynamic>.from(payload),
      createdAtMs: (map['created_at_ms'] as num?)?.toInt() ?? 0,
      attempts: (map['attempts'] as num?)?.toInt() ?? 0,
    );
  }
}

/// What a flush attempt decided about one event.
enum OfflineFlushOutcome {
  /// The server judged it (paid or refused): the event is finished.
  done,

  /// The road is still closed: keep it for the next reconnect. Network
  /// retries never count toward the drop ceiling — a long offline
  /// stretch with a flapping connection must not eat real results.
  retryLater,

  /// The server answered but could not take it yet (for example a game
  /// it has not learned). Counts toward the drop ceiling.
  retryLaterCounted,

  /// It can never land as written: drop it instead of retrying forever.
  drop,
}

typedef OfflineEventHandler = Future<OfflineFlushOutcome> Function(
    OfflineEvent event);

/// The on-device outbox. Persisted in SharedPreferences so a run played
/// on a plane survives the app being killed, flushed in order whenever
/// the connection returns. One-shot stations (lucky wheel, mystery box)
/// are deliberately never queued: the server rolls their prize once a
/// day, and a queued claim would let an offline tap spend tomorrow's
/// spin. Those stay online-only and say so.
class OfflineQueue {
  OfflineQueue({SharedPreferences? prefs}) : _injectedPrefs = prefs;

  static final OfflineQueue instance = OfflineQueue();

  static const String _storageKey = 'qs_offline_queue_v1';

  /// A hard ceiling so a phone left offline for weeks cannot grow the
  /// outbox without bound; the oldest intent drops first.
  static const int maxEvents = 500;

  /// A non-network failure (the server refusing the shape of the event)
  /// retries this many reconnects before the event is dropped, so a
  /// server that is still being set up gets its chance without an
  /// immortal poison event blocking the queue.
  static const int maxAttempts = 12;

  final SharedPreferences? _injectedPrefs;
  final Map<String, OfflineEventHandler> _handlers = {};
  List<OfflineEvent>? _events;
  bool _flushing = false;

  /// How many events are waiting, for the offline banner. Counts every
  /// account's events on this phone; flushing is still per-account.
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);

  void registerHandler(String type, OfflineEventHandler handler) {
    _handlers[type] = handler;
  }

  Future<SharedPreferences> _prefs() async {
    final injected = _injectedPrefs;
    if (injected != null) return injected;
    return SharedPreferences.getInstance();
  }

  Future<List<OfflineEvent>> _load() async {
    final cached = _events;
    if (cached != null) return cached;
    final prefs = await _prefs();
    final raw = prefs.getString(_storageKey);
    final events = <OfflineEvent>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final row in decoded) {
            if (row is Map) {
              final event =
                  OfflineEvent.fromMap(Map<String, dynamic>.from(row));
              if (event != null) events.add(event);
            }
          }
        }
      } catch (_) {
        // A corrupted outbox must not take the app down with it; the
        // runs it held are lost, which is the same place they were
        // before offline mode existed.
      }
    }
    _events = events;
    pendingCount.value = events.length;
    return events;
  }

  Future<void> _save() async {
    final events = _events ?? const <OfflineEvent>[];
    pendingCount.value = events.length;
    final prefs = await _prefs();
    await prefs.setString(
        _storageKey, jsonEncode([for (final e in events) e.toMap()]));
  }

  /// Queues one intent. A payload carrying a `dedupe_key` replaces any
  /// waiting event with the same key for the same account, so re-saving
  /// one quiz attempt offline never queues it twice.
  Future<OfflineEvent> enqueue({
    required String type,
    required String ownerUid,
    required Map<String, dynamic> payload,
  }) async {
    final events = await _load();
    final dedupeKey = (payload['dedupe_key'] ?? '').toString();
    if (dedupeKey.isNotEmpty) {
      events.removeWhere((event) =>
          event.ownerUid == ownerUid &&
          event.type == type &&
          (event.payload['dedupe_key'] ?? '').toString() == dedupeKey);
    }
    final event = OfflineEvent(
      id: _newId(),
      type: type,
      ownerUid: ownerUid,
      payload: payload,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    events.add(event);
    while (events.length > maxEvents) {
      events.removeAt(0);
    }
    await _save();
    return event;
  }

  Future<List<OfflineEvent>> pendingFor(String ownerUid) async {
    final events = await _load();
    return events.where((event) => event.ownerUid == ownerUid).toList();
  }

  /// Sends every waiting event for [ownerUid], oldest first. Stops at
  /// the first event that says the road is still closed, so order is
  /// kept and a dead connection is not hammered once per event.
  /// Returns how many events the server judged in this pass.
  Future<int> flush(String ownerUid) async {
    if (_flushing || ownerUid.isEmpty) return 0;
    _flushing = true;
    var judged = 0;
    try {
      final events = await _load();
      // Iterate a snapshot: handlers may enqueue (they should not, but
      // a handler that fails soft into the queue must not loop here).
      for (final event in List<OfflineEvent>.of(events)) {
        if (event.ownerUid != ownerUid) continue;
        final handler = _handlers[event.type];
        if (handler == null) continue;
        OfflineFlushOutcome outcome;
        try {
          outcome = await handler(event);
        } catch (_) {
          outcome = OfflineFlushOutcome.retryLater;
        }
        final current = _events;
        if (current == null) break;
        switch (outcome) {
          case OfflineFlushOutcome.done:
            current.removeWhere((e) => e.id == event.id);
            judged++;
          case OfflineFlushOutcome.drop:
            current.removeWhere((e) => e.id == event.id);
          case OfflineFlushOutcome.retryLater:
            await _save();
            return judged;
          case OfflineFlushOutcome.retryLaterCounted:
            final index = current.indexWhere((e) => e.id == event.id);
            if (index >= 0) {
              final retried = current[index].retried();
              if (retried.attempts > maxAttempts) {
                current.removeAt(index);
              } else {
                current[index] = retried;
              }
            }
            await _save();
            return judged;
        }
        await _save();
      }
      return judged;
    } finally {
      _flushing = false;
    }
  }

  /// Sign-out keeps the outbox (the runs were really played) but the
  /// next account never sees them counted as its own; they flush when
  /// their owner signs back in.
  Future<void> refreshCount() async {
    await _load();
  }

  static String _newId() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return 'off-${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }
}
