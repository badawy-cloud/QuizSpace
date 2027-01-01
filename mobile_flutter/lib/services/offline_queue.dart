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
    this.failures = 0,
    this.nextAttemptAtMs = 0,
  });

  final String id;
  final String type;

  /// Events belong to the account that made them. A different account
  /// signing in on the same phone never flushes (or earns) them.
  final String ownerUid;
  final Map<String, dynamic> payload;
  final int createdAtMs;
  final int attempts;

  /// Every failed send, counted or not; drives the backoff clock.
  final int failures;

  /// Epoch ms before which a timer flush must not retry this event.
  final int nextAttemptAtMs;

  /// Lower flushes first: quiz results, then rewards, then housekeeping.
  int get priority => OfflineQueue.priorityFor(type);

  OfflineEvent retried({required bool counted, required int nowMs}) =>
      OfflineEvent(
        id: id,
        type: type,
        ownerUid: ownerUid,
        payload: payload,
        createdAtMs: createdAtMs,
        attempts: attempts + (counted ? 1 : 0),
        failures: failures + 1,
        nextAttemptAtMs: nowMs + OfflineQueue.backoffDelayMs(failures + 1),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'type': type,
        'owner_uid': ownerUid,
        'payload': payload,
        'created_at_ms': createdAtMs,
        'attempts': attempts,
        'failures': failures,
        'next_attempt_at_ms': nextAttemptAtMs,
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
      createdAtMs: _asInt(map['created_at_ms']),
      attempts: _asInt(map['attempts']),
      failures: _asInt(map['failures']),
      nextAttemptAtMs: _asInt(map['next_attempt_at_ms']),
    );
  }

  /// A counter stored as a string (an older build, a hand-edited row)
  /// must not throw and take the whole outbox down with it.
  static int _asInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse('${value ?? ''}') ?? 0;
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

  /// Serializes every load-modify-save of the outbox in this isolate.
  /// Two concurrent enqueues used to each load their own copy of the
  /// list, append, and save the whole thing — the second save erased
  /// the first event. Handler sends stay outside the lock; only the
  /// bookkeeping around them is serialized.
  Future<void> _mutationChain = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() op) {
    final result = _mutationChain.then((_) => op());
    _mutationChain = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Events whose handler is sending right now, by id. A dedupe
  /// removal that meets one of these cannot stop the stale send, so
  /// it reports the conflict and the caller re-queues the newer
  /// intent to land after it.
  final Set<String> _inFlightIds = {};

  /// Flushes asked for while a pass was already running, by owner,
  /// with whether any of them forced. A single "again" flag used to
  /// drop the second account's flush entirely when it signed in
  /// mid-pass (its events then waited for the next reconnect/resume),
  /// and dropped the force of a reconnect that landed mid-pass.
  final Map<String, bool> _pendingFlushes = {};
  Timer? _retryTimer;

  /// Whether [ownerUid] is still the signed-in account. Handlers send
  /// with whoever is signed in *now*, so a flush that keeps going
  /// after a sign-out/account switch would land the previous
  /// account's results under the new account's token. The repository
  /// installs this guard; null (tests, no auth) allows every flush.
  bool Function(String ownerUid)? ownerStillActive;

  String? _activeOwnerUid;
  bool _hasActiveOwner = false;

  /// Flush order by kind: a quiz result the member is waiting on
  /// before game rewards, rewards before notification housekeeping.
  static int priorityFor(String type) => switch (type) {
        'quiz_attempt' => 0,
        'mini_game_play' || 'game_stars' || 'secret_word_clear' => 1,
        _ => 2,
      };

  /// Delay before retry number [failures] (1-based): 5s doubling to a
  /// 15-minute ceiling, with jitter so a fleet of phones reconnecting
  /// together does not arrive in one wave.
  static int backoffDelayMs(int failures, {math.Random? random}) {
    final grown = 5000 << math.max(0, failures - 1).clamp(0, 8).toInt();
    final capped = math.min(grown, 15 * 60 * 1000);
    final jitter = 0.8 + (random ?? math.Random()).nextDouble() * 0.4;
    return (capped * jitter).round();
  }

  /// How many events are waiting, for the offline banner. Once the
  /// app names the signed-in account via [setActiveOwner], this
  /// counts only that account's events: the next account on this
  /// phone must not see the previous one's results counted as its
  /// own, and signed out it counts none. Before any account is named
  /// (tests) it counts everything queued.
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);

  /// Names the signed-in account (null when signed out) for
  /// [pendingCount]. The events themselves stay queued either way.
  void setActiveOwner(String? ownerUid) {
    _hasActiveOwner = true;
    _activeOwnerUid = (ownerUid == null || ownerUid.isEmpty) ? null : ownerUid;
    final events = _events;
    if (events != null) pendingCount.value = _countPending(events);
  }

  int _countPending(List<OfflineEvent> events) {
    if (!_hasActiveOwner) return events.length;
    final active = _activeOwnerUid;
    if (active == null) return 0;
    return events.where((event) => event.ownerUid == active).length;
  }

  bool _ownerActive(String ownerUid) {
    final guard = ownerStillActive;
    if (guard == null) return true;
    try {
      return guard(ownerUid);
    } catch (_) {
      return false;
    }
  }

  void registerHandler(String type, OfflineEventHandler handler) {
    _handlers[type] = handler;
  }

  Future<SharedPreferences> _prefs() async {
    final injected = _injectedPrefs;
    if (injected != null) return injected;
    return SharedPreferences.getInstance();
  }

  Future<List<OfflineEvent>> _load({bool reload = false}) async {
    final cached = _events;
    if (cached != null && !reload) return cached;
    final prefs = await _prefs();
    if (reload) {
      // SharedPreferences caches per isolate: the background sync
      // isolate may have flushed (or queued) while this one slept,
      // and its writes are invisible until the cache is dropped.
      try {
        await prefs.reload();
      } catch (_) {}
    }
    final raw = prefs.getString(_storageKey);
    final events = <OfflineEvent>[];
    if (raw != null && raw.isNotEmpty) {
      var droppedRows = false;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final row in decoded) {
            // One malformed row loses only itself, never the whole
            // outbox queued behind it.
            try {
              if (row is Map) {
                final event =
                    OfflineEvent.fromMap(Map<String, dynamic>.from(row));
                if (event != null) {
                  events.add(event);
                  continue;
                }
              }
              droppedRows = true;
            } catch (_) {
              droppedRows = true;
            }
          }
        } else {
          droppedRows = true;
        }
      } catch (_) {
        droppedRows = true;
      }
      if (droppedRows) {
        // Keep the unreadable original beside the queue before the
        // next save overwrites it, so what was lost stays inspectable
        // instead of vanishing silently.
        try {
          await prefs.setString('${_storageKey}_backup', raw);
        } catch (_) {}
      }
    }
    _events = events;
    pendingCount.value = _countPending(events);
    return events;
  }

  /// False when the platform refused the write: callers that promised
  /// the member «محفوظة» must hear about it instead of the banner
  /// counting an event that never reached the disk.
  Future<bool> _save() async {
    final events = _events ?? const <OfflineEvent>[];
    final prefs = await _prefs();
    final stored = await prefs.setString(
        _storageKey, jsonEncode([for (final e in events) e.toMap()]));
    if (stored) pendingCount.value = _countPending(events);
    return stored;
  }

  /// Queues one intent. A payload carrying a `dedupe_key` replaces any
  /// waiting event with the same key for the same account, so re-saving
  /// one quiz attempt offline never queues it twice.
  /// Null when the event could not be kept (the outbox is full of
  /// more important results, or the write was refused): the caller
  /// must surface that instead of telling the member it saved.
  Future<OfflineEvent?> enqueue({
    required String type,
    required String ownerUid,
    required Map<String, dynamic> payload,
    String? id,
  }) =>
      _serialized(() => _enqueue(type, ownerUid, payload, id));

  Future<OfflineEvent?> _enqueue(
    String type,
    String ownerUid,
    Map<String, dynamic> payload,
    String? id,
  ) async {
    // Always reload: the background isolate may have flushed or
    // queued since this isolate cached the outbox, and saving the
    // stale cache would resurrect judged events (a bookmark re-added
    // after removal) or erase ones the background pass just queued.
    // A flush in this isolate no longer blocks this — its outcome
    // bookkeeping reloads and merges the same way.
    final events = await _load(reload: true);
    final dedupeKey = (payload['dedupe_key'] ?? '').toString();
    if (dedupeKey.isNotEmpty) {
      events.removeWhere((event) =>
          event.ownerUid == ownerUid &&
          event.type == type &&
          (event.payload['dedupe_key'] ?? '').toString() == dedupeKey);
    }
    final event = OfflineEvent(
      // A caller that already tried (and may have landed) queues the
      // retry under the very key the first attempt presented.
      id: (id == null || id.isEmpty) ? _newId() : id,
      type: type,
      ownerUid: ownerUid,
      payload: payload,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    events.add(event);
    while (events.length > maxEvents) {
      // The least important intent drops first, oldest among those,
      // and one account's flood evicts its own intents before another
      // account's: a housekeeping burst must not evict a quiz result
      // the member is waiting on, whoever queued it.
      var victim = -1;
      for (var i = 0; i < events.length; i++) {
        if (identical(events[i], event)) continue;
        if (victim < 0 ||
            events[i].priority > events[victim].priority ||
            (events[i].priority == events[victim].priority &&
                events[victim].ownerUid != ownerUid &&
                events[i].ownerUid == ownerUid)) {
          victim = i;
        }
      }
      if (victim < 0 || events[victim].priority < event.priority) {
        // Everything waiting matters more than this intent: refuse it
        // honestly instead of evicting a result — or silently
        // evicting the intent itself while reporting it saved.
        events.remove(event);
        return null;
      }
      events.removeAt(victim);
    }
    if (!await _save()) {
      events.remove(event);
      pendingCount.value = _countPending(events);
      return null;
    }
    return event;
  }

  /// Mints an idempotency key for a send that may need queueing.
  static String newEventId() => _newId();

  Future<List<OfflineEvent>> pendingFor(String ownerUid) =>
      _serialized(() async {
        final events = await _load(reload: true);
        return events.where((event) => event.ownerUid == ownerUid).toList();
      });

  /// Drops a waiting intent that a successful online send just made
  /// stale (the same dedupe key): without this, an old queued
  /// bookmark/preference change flushes later and overwrites the
  /// newer choice the server already accepted.
  /// True when a matching stale intent is already sending: removing
  /// its row cannot recall it, so the caller re-queues the newer
  /// intent to land after the stale one. [enqueuedBeforeMs] limits
  /// the removal to intents queued before the caller's send began —
  /// a newer intent queued while that send was in flight (the member
  /// changed their mind again) must survive it.
  Future<bool> removeByDedupeKey(String ownerUid, String dedupeKey,
      {int? enqueuedBeforeMs}) async {
    if (ownerUid.isEmpty || dedupeKey.isEmpty) return false;
    return _serialized(() async {
      final events = await _load(reload: true);
      bool matches(OfflineEvent event) =>
          event.ownerUid == ownerUid &&
          (event.payload['dedupe_key'] ?? '').toString() == dedupeKey &&
          (enqueuedBeforeMs == null ||
              event.createdAtMs <= enqueuedBeforeMs);
      final conflict = events.any(
          (event) => matches(event) && _inFlightIds.contains(event.id));
      final before = events.length;
      events.removeWhere(matches);
      if (events.length != before) await _save();
      return conflict;
    });
  }

  /// Sends every due event for [ownerUid], highest priority then
  /// oldest first. One event that cannot land backs off on its own
  /// clock and the rest still go: a single poisoned result used to
  /// block everything queued behind it until the next reconnect,
  /// which read as "sync barely works". [force] (reconnect, resume,
  /// fresh enqueue, background wake) ignores the backoff clock
  /// because the road itself just changed. Returns how many events
  /// the server judged in this pass.
  Future<int> flush(String ownerUid, {bool force = false}) async {
    if (ownerUid.isEmpty) return 0;
    if (_flushing) {
      _pendingFlushes[ownerUid] = (_pendingFlushes[ownerUid] ?? false) || force;
      return 0;
    }
    _flushing = true;
    try {
      final judged = await _flushPass(ownerUid, force: force);
      // Drain flushes asked for mid-pass, each for its own owner
      // and with its own force, instead of repeating this pass.
      while (_pendingFlushes.isNotEmpty) {
        final next = _pendingFlushes.entries.first;
        _pendingFlushes.remove(next.key);
        await _flushPass(next.key, force: next.value);
      }
      return judged;
    } finally {
      _flushing = false;
      _scheduleRetryTimer();
    }
  }

  Future<int> _flushPass(String ownerUid, {required bool force}) async {
    var judged = 0;
    final due = await _serialized(() async {
      final events = await _load(reload: true);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      return events
          .where((event) =>
              event.ownerUid == ownerUid &&
              (force || event.nextAttemptAtMs <= nowMs))
          .toList()
        ..sort((a, b) {
          final byPriority = a.priority.compareTo(b.priority);
          return byPriority != 0
              ? byPriority
              : a.createdAtMs.compareTo(b.createdAtMs);
        });
    });
    for (final event in due) {
      // Signed out or switched account mid-pass: stop here, leaving
      // the rest untouched and uncounted. Sending on would present
      // the new account's token for the old account's results.
      if (!_ownerActive(ownerUid)) break;
      final handler = _handlers[event.type];
      if (handler == null) {
        // A type this build does not know (queued by a newer build
        // before a downgrade) must not pin the badge and the
        // background retry loop forever: it backs off on its own
        // clock — force flushes do not burn it — and drops after a
        // long ceiling if no build ever claims it.
        if (event.nextAttemptAtMs >
            DateTime.now().millisecondsSinceEpoch) {
          continue;
        }
        await _applyOutcome(event, OfflineFlushOutcome.retryLaterCounted,
            dropAfterAttempts: 50);
        continue;
      }
      OfflineFlushOutcome outcome;
      _inFlightIds.add(event.id);
      try {
        outcome = await handler(event);
      } catch (_) {
        // A handler that throws outside its own mapping (a payload
        // whose shape drifted) is a poison event, not a closed road:
        // count it so it eventually drops instead of retrying forever.
        outcome = OfflineFlushOutcome.retryLaterCounted;
      } finally {
        _inFlightIds.remove(event.id);
      }
      if (await _applyOutcome(event, outcome) &&
          outcome == OfflineFlushOutcome.done) {
        judged++;
      }
    }
    return judged;
  }

  /// Applies one event's outcome to the stored outbox, reloading and
  /// merging first: events queued by the other isolate (or this one)
  /// while the handler was sending survive the save, and an event
  /// removed or replaced meanwhile is left alone. Returns whether the
  /// event was still there to judge.
  Future<bool> _applyOutcome(OfflineEvent event, OfflineFlushOutcome outcome,
      {int dropAfterAttempts = maxAttempts}) {
    return _serialized(() async {
      final current = await _load(reload: true);
      final index = current.indexWhere((e) => e.id == event.id);
      if (index < 0) return false;
      // The backoff clock starts when this event actually failed,
      // not when the pass began: a long pass used to leave the
      // first failures already due with no timer armed for them.
      final failedAtMs = DateTime.now().millisecondsSinceEpoch;
      switch (outcome) {
        case OfflineFlushOutcome.done:
        case OfflineFlushOutcome.drop:
          current.removeAt(index);
        case OfflineFlushOutcome.retryLater:
          current[index] =
              current[index].retried(counted: false, nowMs: failedAtMs);
        case OfflineFlushOutcome.retryLaterCounted:
          final retried =
              current[index].retried(counted: true, nowMs: failedAtMs);
          if (retried.attempts > dropAfterAttempts) {
            current.removeAt(index);
          } else {
            current[index] = retried;
          }
      }
      // A refused write here replays the event next pass; every
      // handler is idempotent, so that costs a resend, not a result.
      await _save();
      return true;
    });
  }

  /// Arms one foreground timer for the earliest event that can
  /// still land: it has a handler and its owner is signed in. The
  /// background worker is the app-closed counterpart; this covers a
  /// member sitting in the app while the server recovers. An event
  /// that became due during a long pass (or queued mid-pass) arms a
  /// near-immediate retry instead of being skipped as already past.
  void _scheduleRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = null;
    final events = _events;
    if (events == null) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    OfflineEvent? next;
    for (final event in events) {
      if (!_handlers.containsKey(event.type)) continue;
      if (!_ownerActive(event.ownerUid)) continue;
      if (next == null || event.nextAttemptAtMs < next.nextAttemptAtMs) {
        next = event;
      }
    }
    if (next == null) return;
    final waitMs = next.nextAttemptAtMs - nowMs;
    final ownerUid = next.ownerUid;
    _retryTimer = Timer(
      Duration(milliseconds: waitMs < 1000 ? 1000 : waitMs),
      () => unawaited(flush(ownerUid)),
    );
  }

  /// Sign-out keeps the outbox (the runs were really played) but the
  /// next account never sees them counted as its own; they flush when
  /// their owner signs back in.
  Future<void> refreshCount() => _serialized(() => _load(reload: true));

  static String _newId() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return 'off-${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }
}
