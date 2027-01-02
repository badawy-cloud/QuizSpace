import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mutual exclusion across isolates (foreground, WorkManager, push
/// handler) for load-modify-save cycles over SharedPreferences.
///
/// Per-isolate serialization cannot stop two isolates from each
/// loading the same blob, mutating their own copy, and the second
/// save erasing the first one's change. A POSIX file lock cannot
/// either: Dart's `File.lock` is per-process, and every isolate here
/// lives in the one app process, so a second isolate's lock succeeds
/// instantly. Atomic exclusive creation of a lock file in
/// [Directory.systemTemp] does exclude: the path is the same in every
/// isolate (no plugin registration needed, unlike path_provider) and
/// `O_EXCL` creation has exactly one winner.
///
/// Best effort by design: a holder killed mid-write leaves the file
/// behind, so a lock older than [_staleAfter] may be stolen, and a
/// waiter that cannot get in within [timeout] runs its operation
/// unlocked rather than deadlocking sync forever.
class QsStorageLock {
  static const Duration defaultTimeout = Duration(seconds: 2);
  static const Duration _staleAfter = Duration(seconds: 10);

  /// Tests run the lock only when they ask for it: real file I/O
  /// never completes inside a `testWidgets` fake-async zone, so an
  /// enqueue from a widget test would hang on the lock file. The
  /// app (every isolate) has no FLUTTER_TEST in its environment.
  static bool debugForceEnabled = false;

  static bool get _enabled =>
      debugForceEnabled || !Platform.environment.containsKey('FLUTTER_TEST');

  static File get _lockFile =>
      File('${Directory.systemTemp.path}/qs_storage_v1.lock');

  static Future<T> run<T>(
    Future<T> Function() op, {
    Duration timeout = defaultTimeout,
  }) async {
    if (!_enabled) return op();
    final token =
        '${DateTime.now().microsecondsSinceEpoch}-${math.Random.secure().nextInt(1 << 32)}';
    var acquired = false;
    try {
      acquired = await _acquire(token, timeout);
    } catch (_) {
      // No usable temp dir: proceed unlocked instead of failing sync.
      acquired = false;
    }
    try {
      return await op();
    } finally {
      if (acquired) await _release(token);
    }
  }

  static Future<bool> _acquire(String token, Duration timeout) async {
    final file = _lockFile;
    final deadline = DateTime.now().add(timeout);
    var delayMs = 15;
    while (true) {
      try {
        await file.create(exclusive: true);
        try {
          await file.writeAsString(token);
        } catch (_) {}
        return true;
      } on FileSystemException {
        // Held by another isolate (or a leftover). Steal only a lock
        // old enough that its holder must be gone: holders keep it
        // for one preferences reload+write, well under a second.
        try {
          final stat = await file.stat();
          if (stat.type != FileSystemEntityType.notFound &&
              DateTime.now().difference(stat.modified) > _staleAfter) {
            // Rename, not delete: only one stealer wins the rename,
            // and the winner then races for exclusive creation.
            final trash = File('${file.path}.stale.$token');
            await file.rename(trash.path);
            try {
              await trash.delete();
            } catch (_) {}
            continue;
          }
        } catch (_) {}
        if (!DateTime.now().isBefore(deadline)) return false;
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        if (delayMs < 60) delayMs *= 2;
      }
    }
  }

  static Future<void> _release(String token) async {
    try {
      final file = _lockFile;
      // Only remove our own lock: if it was stolen as stale while we
      // ran long, the file now belongs to the stealer.
      if (await file.readAsString() == token) await file.delete();
    } catch (_) {}
  }
}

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
    final id = _asId(map['id']);
    final type = _asId(map['type']);
    final ownerUid = _asId(map['owner_uid']);
    final payload = map['payload'];
    if (id.isEmpty || type.isEmpty || ownerUid.isEmpty || payload is! Map) {
      return null;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var createdAtMs = _asInt(map['created_at_ms']);
    // A creation time far in the future (clock moved forward, then
    // corrected) would make this row immune to the dedupe removal
    // that spares newer intents, and sort it last forever. It was
    // queued by *some* clock reading; the honest bound is now.
    if (createdAtMs < 0) createdAtMs = 0;
    if (createdAtMs > nowMs + const Duration(days: 1).inMilliseconds) {
      createdAtMs = nowMs;
    }
    var nextAttemptAtMs = _asInt(map['next_attempt_at_ms']);
    // The longest backoff this queue ever sets is ~18 minutes. A
    // retry time days or years out is clock skew, not a schedule:
    // left alone, a timer flush would never reach the event again
    // (and the retry timer would arm for that far-off date). Clamp
    // it to the longest real backoff instead of dropping the event.
    if (nextAttemptAtMs < 0) nextAttemptAtMs = 0;
    if (nextAttemptAtMs > nowMs + const Duration(days: 1).inMilliseconds) {
      nextAttemptAtMs = nowMs + 15 * 60 * 1000;
    }
    return OfflineEvent(
      id: id,
      type: type,
      ownerUid: ownerUid,
      // Stringify keys instead of casting: one non-string key must
      // not lose an otherwise readable result.
      payload: {
        for (final entry in payload.entries) '${entry.key}': entry.value,
      },
      createdAtMs: createdAtMs,
      // A negative counter would stretch the drop ceiling by that
      // many extra retries; an absurd one is tampering, not history.
      attempts: _asInt(map['attempts']).clamp(0, 100000),
      failures: _asInt(map['failures']).clamp(0, 100000),
      nextAttemptAtMs: nextAttemptAtMs,
    );
  }

  /// An identifier from a persisted row: text, trimmed. A list/map/
  /// bool is not an id — its `toString()` ("[u1]", "true") must not
  /// become an owner no account will ever flush for. An integral
  /// number reads as its integer form ("123", never "123.0").
  static String _asId(Object? value) {
    if (value is String) return value.trim();
    if (value is num &&
        value.isFinite &&
        value.abs() < 9007199254740992 &&
        value == value.truncate()) {
      return '${value.toInt()}';
    }
    return '';
  }

  /// A counter stored as a string (an older build, a hand-edited row)
  /// must not throw and take the whole outbox down with it. NaN and
  /// infinity have no integer form (`toInt` throws on them), and a
  /// huge finite value must clamp instead of overflowing the row
  /// away; "12.0" from a JSON round-trip still reads as 12.
  static int _asInt(Object? value) {
    final parsed = value is num
        ? value.toDouble()
        : value is String
            ? double.tryParse(value.trim())
            : null;
    if (parsed == null || !parsed.isFinite) return 0;
    if (parsed >= 9007199254740992.0) return 9007199254740992;
    if (parsed <= -9007199254740992.0) return -9007199254740992;
    return parsed.toInt();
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
  static const String _backupKey = '${_storageKey}_backup';
  static const String _backupAtKey = '${_storageKey}_backup_at_ms';

  /// The corrupt-queue backup is for inspection, not forever: it
  /// leaves after a week, and what is stored is capped so a bloated
  /// corrupt blob cannot double the preferences file permanently.
  static const Duration _backupMaxAge = Duration(days: 7);
  static const int _backupMaxChars = 128 * 1024;

  /// A hard ceiling so a phone left offline for weeks cannot grow the
  /// outbox without bound; the oldest intent drops first.
  static const int maxEvents = 500;

  /// A non-network failure (the server refusing the shape of the event)
  /// retries this many reconnects before the event is dropped, so a
  /// server that is still being set up gets its chance without an
  /// immortal poison event blocking the queue.
  static const int maxAttempts = 12;

  /// Largest encoded payload one intent may carry. Real payloads are
  /// scores, answers and preferences — kilobytes even with long essay
  /// answers. An unbounded payload (a base64 blob queued by mistake)
  /// would bloat the preferences file and be re-read and re-written
  /// on every load, enqueue and outcome, wedging all sync behind it.
  static const int maxPayloadChars = 1024 * 1024;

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

  /// Events whose handler is sending right now, by (owner, type, id):
  /// ids are only unique per account and kind (a caller-supplied key
  /// can repeat across accounts, or across kinds for one account, on
  /// one phone), so keying by id alone reported one send as another's
  /// conflict. A dedupe removal that meets one of these cannot stop
  /// the stale send, so it reports the conflict and the caller
  /// re-queues the newer intent to land after it.
  final Set<(String, String, String)> _inFlight = {};

  /// Flushes asked for while a pass was already running, by owner,
  /// with whether any of them forced. A single "again" flag used to
  /// drop the second account's flush entirely when it signed in
  /// mid-pass (its events then waited for the next reconnect/resume),
  /// and dropped the force of a reconnect that landed mid-pass.
  final Map<String, bool> _pendingFlushes = {};
  Timer? _retryTimer;

  /// While the circuit breaker is open (see [_flushPass]), the retry
  /// timer must not re-arm near-immediately for the due events the
  /// pass deliberately skipped, or it just continues the pass in
  /// slices. Epoch ms before which the timer may not fire.
  int _circuitOpenUntilMs = 0;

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
    final trimmed = ownerUid?.trim();
    _activeOwnerUid = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    final events = _events;
    if (events != null) pendingCount.value = _countPending(events);
    // The newly signed-in account's waiting events get a retry clock
    // even if nobody force-flushes on this path; signing out cancels
    // a timer armed for the previous account instead of letting it
    // fire a flush that can only bounce off the owner guard.
    _scheduleRetryTimer();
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
    // Enqueue trims the type it stores, so an untrimmed registration
    // would never match and its events would burn the unknown-type
    // ceiling despite a handler existing.
    final trimmed = type.trim();
    if (trimmed.isEmpty) return;
    _handlers[trimmed] = handler;
    // A type claimed after its events were queued (registration
    // order at startup, a handler installed late) had no retry timer
    // armed for it — the timer skips handler-less types — so due
    // events waited for an unrelated reconnect or resume.
    _scheduleRetryTimer();
  }

  /// The dedupe key a payload carries, or null when it carries none
  /// that can name an intent. Only a non-empty string (or an integral
  /// number, read as its integer form) is a key: stringifying any
  /// value made a list `['a']` collide with the string `'[a]'`, so
  /// one intent's enqueue could silently remove another's.
  static String? _dedupeKeyOf(Map<String, dynamic> payload) {
    final value = payload['dedupe_key'];
    if (value is String) return value.isEmpty ? null : value;
    if (value is num &&
        value.isFinite &&
        value.abs() < 9007199254740992 &&
        value == value.truncate()) {
      return '${value.toInt()}';
    }
    return null;
  }

  Future<SharedPreferences> _prefs() async {
    final injected = _injectedPrefs;
    if (injected != null) return injected;
    return SharedPreferences.getInstance();
  }

  /// A stored value of the wrong type (a tampered or legacy row)
  /// makes the typed getters throw, which would wedge every load,
  /// enqueue and flush on the same row forever. Read untyped and
  /// check: a wrong-typed queue reads as corrupt/empty and the next
  /// save overwrites it; a wrong-typed backup reads as absent.
  static String? _stringPref(SharedPreferences prefs, String key) {
    final value = prefs.get(key);
    return value is String ? value : null;
  }

  static int? _intPref(SharedPreferences prefs, String key) {
    final value = prefs.get(key);
    return value is int ? value : null;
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
    final raw = _stringPref(prefs, _storageKey);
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
      // A stored queue can hold the same (owner, type, id) twice —
      // queued by a build before enqueue replaced by id, or a blob
      // merged by hand. Flushing both sends the intent twice under
      // one idempotency key; keep the last copy, the newest word.
      final seen = <(String, String, String)>{};
      for (var i = events.length - 1; i >= 0; i--) {
        final event = events[i];
        if (!seen.add((event.ownerUid, event.type, event.id))) {
          events.removeAt(i);
          droppedRows = true;
        }
      }
      // The cap binds on load too, not only on enqueue: a stored
      // queue past it (an older build, a tampered blob) would
      // otherwise flush and re-persist unbounded on a phone that
      // never enqueues again. Least important, then oldest, goes.
      while (events.length > maxEvents) {
        var victim = 0;
        for (var i = 1; i < events.length; i++) {
          final candidate = events[i];
          if (candidate.priority > events[victim].priority ||
              (candidate.priority == events[victim].priority &&
                  candidate.createdAtMs < events[victim].createdAtMs)) {
            victim = i;
          }
        }
        events.removeAt(victim);
        droppedRows = true;
      }
      if (droppedRows) {
        // Keep the unreadable original beside the queue before the
        // next save overwrites it, so what was lost stays inspectable
        // instead of vanishing silently. A young backup already there
        // is the first corrupt original and wins; an expired one is
        // replaced. Stored capped, with its birth time beside it.
        try {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final existingAt = _intPref(prefs, _backupAtKey);
          final existingYoung = _stringPref(prefs, _backupKey) != null &&
              existingAt != null &&
              nowMs - existingAt <= _backupMaxAge.inMilliseconds;
          if (!existingYoung) {
            final capped = raw.length > _backupMaxChars
                ? raw.substring(0, _backupMaxChars)
                : raw;
            if (await prefs.setString(_backupKey, capped)) {
              await prefs.setInt(_backupAtKey, nowMs);
            }
          }
        } catch (_) {}
      } else {
        await _expireBackup(prefs);
      }
    } else {
      await _expireBackup(prefs);
    }
    _events = events;
    pendingCount.value = _countPending(events);
    return events;
  }

  /// A load that read the queue cleanly retires an old corrupt
  /// backup. A legacy backup with no birth time is stamped now
  /// instead of deleted on sight, so it still gets its week.
  Future<void> _expireBackup(SharedPreferences prefs) async {
    try {
      if (_stringPref(prefs, _backupKey) == null) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final backupAt = _intPref(prefs, _backupAtKey);
      if (backupAt == null) {
        await prefs.setInt(_backupAtKey, nowMs);
      } else if (nowMs - backupAt > _backupMaxAge.inMilliseconds) {
        await prefs.remove(_backupKey);
        await prefs.remove(_backupAtKey);
      }
    } catch (_) {}
  }

  /// False when the platform refused the write: callers that promised
  /// the member «محفوظة» must hear about it instead of the banner
  /// counting an event that never reached the disk.
  Future<bool> _save() async {
    final events = _events ?? const <OfflineEvent>[];
    final prefs = await _prefs();
    // A platform write can throw as well as return false; both mean
    // "not on disk", and callers' restore paths key off the false.
    // Letting it throw left memory mutated (dedupe victims removed,
    // the new event counted) over a disk that never changed.
    bool stored;
    try {
      stored = await prefs.setString(
          _storageKey, jsonEncode([for (final e in events) e.toMap()]));
    } catch (_) {
      return false;
    }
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
      _serialized(
          () => QsStorageLock.run(() => _enqueue(type, ownerUid, payload, id)));

  Future<OfflineEvent?> _enqueue(
    String type,
    String ownerUid,
    Map<String, dynamic> payload,
    String? id,
  ) async {
    type = type.trim();
    ownerUid = ownerUid.trim();
    // An unnamed or unowned intent can never be flushed (flush
    // refuses an empty owner) yet would occupy the outbox and evict
    // real results. Refuse it before touching anything.
    if (type.isEmpty || ownerUid.isEmpty) return null;
    // Snapshot the payload through JSON before any mutation: a
    // payload that cannot be encoded (NaN, a live object) must be
    // refused here, not throw out of the save after the dedupe
    // removal already mutated memory; and the queued intent must
    // not change when the caller later mutates its map.
    final Map<String, dynamic> snapshotPayload;
    try {
      final encoded = jsonEncode(payload);
      if (encoded.length > maxPayloadChars) return null;
      snapshotPayload = Map<String, dynamic>.from(jsonDecode(encoded) as Map);
    } catch (_) {
      return null;
    }
    payload = snapshotPayload;
    // Always reload: the background isolate may have flushed or
    // queued since this isolate cached the outbox, and saving the
    // stale cache would resurrect judged events (a bookmark re-added
    // after removal) or erase ones the background pass just queued.
    // A flush in this isolate no longer blocks this — its outcome
    // bookkeeping reloads and merges the same way.
    final events = await _load(reload: true);
    // Snapshot so a refused enqueue (full, or write refused) leaves
    // memory matching disk, dedupe removal included.
    final snapshot = List<OfflineEvent>.of(events);
    void restore() {
      events
        ..clear()
        ..addAll(snapshot);
      pendingCount.value = _countPending(events);
    }

    // A caller that already tried (and may have landed) queues the
    // retry under the very key the first attempt presented. Queueing
    // that key again — a double tap, a retry after an ambiguous
    // save — replaces the waiting row instead of adding a twin that
    // would send the same intent twice; the replaced row's failure
    // counters and backoff carry over, so re-queueing cannot reset
    // a poison event's drop ceiling or its retry clock.
    final eventId = (id == null || id.trim().isEmpty) ? _newId() : id.trim();
    OfflineEvent? replaced;
    events.removeWhere((event) {
      final same = event.ownerUid == ownerUid &&
          event.type == type &&
          event.id == eventId;
      if (same) replaced = event;
      return same;
    });
    final dedupeKey = _dedupeKeyOf(payload);
    if (dedupeKey != null) {
      events.removeWhere((event) =>
          event.ownerUid == ownerUid &&
          event.type == type &&
          _dedupeKeyOf(event.payload) == dedupeKey);
    }
    final event = OfflineEvent(
      id: eventId,
      type: type,
      ownerUid: ownerUid,
      payload: payload,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      attempts: replaced?.attempts ?? 0,
      failures: replaced?.failures ?? 0,
      nextAttemptAtMs: replaced?.nextAttemptAtMs ?? 0,
    );
    events.add(event);
    while (events.length > maxEvents) {
      // Victim order: this account's own same-or-less-important
      // intents first (least important, oldest among those), then
      // another account's strictly less important intents. Another
      // account's same-or-more-important intent is never evicted for
      // this one — one account's flood must not eat the other
      // account's quiz result waiting on the same phone.
      var victim = -1;
      for (var pass = 0; pass < 2 && victim < 0; pass++) {
        for (var i = 0; i < events.length; i++) {
          final candidate = events[i];
          if (identical(candidate, event)) continue;
          final eligible = pass == 0
              ? candidate.ownerUid == ownerUid &&
                  candidate.priority >= event.priority
              : candidate.ownerUid != ownerUid &&
                  candidate.priority > event.priority;
          if (!eligible) continue;
          // Least important first, oldest among those — by creation
          // time, not list position: a restored or clamped queue is
          // not guaranteed chronological, and list order evicted the
          // newest housekeeping while the oldest survived.
          if (victim < 0 ||
              candidate.priority > events[victim].priority ||
              (candidate.priority == events[victim].priority &&
                  candidate.createdAtMs < events[victim].createdAtMs)) {
            victim = i;
          }
        }
      }
      if (victim < 0) {
        // Nothing may be evicted for this intent: refuse it honestly
        // instead of evicting a result — or silently evicting the
        // intent itself while reporting it saved.
        restore();
        return null;
      }
      events.removeAt(victim);
    }
    if (!await _save()) {
      restore();
      return null;
    }
    return event;
  }

  /// Mints an idempotency key for a send that may need queueing.
  static String newEventId() => _newId();

  Future<List<OfflineEvent>> pendingFor(String ownerUid) {
    // Enqueue stores the owner trimmed; every reader trims the same
    // way or a padded uid reads as a different, empty account.
    final owner = ownerUid.trim();
    return _serialized(() => QsStorageLock.run(() async {
          final events = await _load(reload: true);
          return events.where((event) => event.ownerUid == owner).toList();
        }));
  }

  /// Drops a waiting intent that a successful online send just made
  /// stale (the same dedupe key): without this, an old queued
  /// bookmark/preference change flushes later and overwrites the
  /// newer choice the server already accepted.
  /// True when a matching stale intent is already sending: removing
  /// its row cannot recall it, so the caller re-queues the newer
  /// intent to land after the stale one. Also true when the removal
  /// could not be persisted: the stale intent is still on disk and
  /// will flush later, so the caller must re-queue the newer intent
  /// behind it exactly as for an in-flight conflict, instead of
  /// believing the stale copy is gone. [enqueuedBeforeMs] limits
  /// the removal to intents queued before the caller's send began —
  /// a newer intent queued while that send was in flight (the member
  /// changed their mind again) must survive it.
  Future<bool> removeByDedupeKey(String ownerUid, String dedupeKey,
      {int? enqueuedBeforeMs}) async {
    final owner = ownerUid.trim();
    if (owner.isEmpty || dedupeKey.isEmpty) return false;
    return _serialized(() => QsStorageLock.run(() async {
          final events = await _load(reload: true);
          bool matches(OfflineEvent event) =>
              event.ownerUid == owner &&
              _dedupeKeyOf(event.payload) == dedupeKey &&
              (enqueuedBeforeMs == null ||
                  event.createdAtMs <= enqueuedBeforeMs);
          final conflict = events.any((event) =>
              matches(event) &&
              _inFlight.contains((event.ownerUid, event.type, event.id)));
          final snapshot = List<OfflineEvent>.of(events);
          events.removeWhere(matches);
          if (events.length != snapshot.length && !await _save()) {
            events
              ..clear()
              ..addAll(snapshot);
            pendingCount.value = _countPending(events);
            return true;
          }
          return conflict;
        }));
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
    final owner = ownerUid.trim();
    if (owner.isEmpty) return 0;
    if (_flushing) {
      _pendingFlushes[owner] = (_pendingFlushes[owner] ?? false) || force;
      return 0;
    }
    _flushing = true;
    try {
      final pass = await _flushPass(owner, force: force);
      var judged = pass.judged;
      // Drain flushes asked for mid-pass, each for its own owner
      // and with its own force, instead of repeating this pass. A
      // same-owner repeat after the breaker tripped is dropped
      // unless it forced (the road changed): the retry timer owns
      // the skipped events now.
      var trippedOwner = pass.breakerTripped ? owner : null;
      while (_pendingFlushes.isNotEmpty) {
        final next = _pendingFlushes.entries.first;
        _pendingFlushes.remove(next.key);
        if (next.key == trippedOwner && !next.value) continue;
        final drained = await _flushPass(next.key, force: next.value);
        // A drained repeat for this same owner judged events this
        // call caused to land; reporting only the first pass read
        // as "nothing judged" to callers deciding whether to retry.
        if (next.key == owner) judged += drained.judged;
        if (drained.breakerTripped) trippedOwner = next.key;
      }
      return judged;
    } finally {
      _flushing = false;
      _scheduleRetryTimer();
    }
  }

  Future<({int judged, bool breakerTripped})> _flushPass(String ownerUid,
      {required bool force}) async {
    var judged = 0;
    var consecutiveNetworkFailures = 0;
    var breakerTripped = false;
    final due = await _serialized(() => QsStorageLock.run(() async {
          final events = await _load(reload: true);
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          // Stored position breaks the final tie: events queued in
          // the same millisecond (or clamped to the same creation
          // time on load) must keep queue order — Dart's sort is not
          // stable, so equal keys could flush a later intent first.
          final indexed = events
              .where((event) =>
                  event.ownerUid == ownerUid &&
                  (force || event.nextAttemptAtMs <= nowMs))
              .toList()
              .asMap()
              .entries
              .toList()
            ..sort((a, b) {
              final byPriority = a.value.priority.compareTo(b.value.priority);
              if (byPriority != 0) return byPriority;
              final byCreated =
                  a.value.createdAtMs.compareTo(b.value.createdAtMs);
              return byCreated != 0 ? byCreated : a.key.compareTo(b.key);
            });
          return [for (final entry in indexed) entry.value];
        }));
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
        if (event.nextAttemptAtMs > DateTime.now().millisecondsSinceEpoch) {
          continue;
        }
        await _applyOutcome(event, OfflineFlushOutcome.retryLaterCounted,
            dropAfterAttempts: 50);
        continue;
      }
      // The due list is a snapshot from the start of the pass. An
      // event removed since (a newer choice landed online and
      // dropped this stale copy) or replaced by a newer intent must
      // not send from the snapshot: that stale send would land
      // after the newer choice and overwrite it, with the removal
      // having reported no conflict because this event was not yet
      // in flight when it was removed.
      if (!await _isStillQueued(event)) continue;
      OfflineFlushOutcome outcome;
      _inFlight.add((event.ownerUid, event.type, event.id));
      try {
        outcome = await handler(event);
      } catch (_) {
        // A handler that throws outside its own mapping (a payload
        // whose shape drifted) is a poison event, not a closed road:
        // count it so it eventually drops instead of retrying forever.
        outcome = OfflineFlushOutcome.retryLaterCounted;
      } finally {
        _inFlight.remove((event.ownerUid, event.type, event.id));
      }
      if (await _applyOutcome(event, outcome) &&
          outcome == OfflineFlushOutcome.done) {
        judged++;
      }
      // Circuit breaker: two network-class failures in a row mean
      // the road is closed, not that each event is bad. Stop the
      // pass instead of burning a full send timeout on every due
      // event; the skipped events stay due and the retry timer
      // (held back by [_circuitOpenUntilMs]) resumes them. Any
      // server answer — done, drop, counted retry — proves the
      // road is open and resets the count.
      if (outcome == OfflineFlushOutcome.retryLater) {
        consecutiveNetworkFailures++;
        if (consecutiveNetworkFailures >= 2) {
          breakerTripped = true;
          _circuitOpenUntilMs = DateTime.now().millisecondsSinceEpoch +
              OfflineQueue.backoffDelayMs(consecutiveNetworkFailures);
          break;
        }
      } else {
        consecutiveNetworkFailures = 0;
      }
    }
    return (judged: judged, breakerTripped: breakerTripped);
  }

  /// Whether [event] is still the stored row the due snapshot took:
  /// same owner, type and creation time under its id, with its
  /// counters untouched. A row another isolate already retried
  /// (counters moved) is not re-sent by this pass either — it just
  /// failed there and is backing off.
  Future<bool> _isStillQueued(OfflineEvent event) {
    return _serialized(() => QsStorageLock.run(() async {
          final current = await _load(reload: true);
          return current.any((e) =>
              e.id == event.id &&
              e.ownerUid == event.ownerUid &&
              e.type == event.type &&
              e.createdAtMs == event.createdAtMs &&
              e.attempts == event.attempts &&
              e.failures == event.failures &&
              e.nextAttemptAtMs == event.nextAttemptAtMs);
        }));
  }

  /// Applies one event's outcome to the stored outbox, reloading and
  /// merging first: events queued by the other isolate (or this one)
  /// while the handler was sending survive the save, and an event
  /// removed or replaced meanwhile is left alone. Returns whether the
  /// outcome was persisted: a refused write returns false (the event
  /// replays next pass; handlers are idempotent) instead of counting
  /// a judged event that is still on disk.
  Future<bool> _applyOutcome(OfflineEvent event, OfflineFlushOutcome outcome,
      {int dropAfterAttempts = maxAttempts}) {
    return _serialized(() => QsStorageLock.run(() async {
          final current = await _load(reload: true);
          // Match the row that was sent, not just its id: ids repeat
          // across accounts, and a newer intent can replace this one
          // under the same id while the handler runs. Removing by id
          // alone deleted the other account's (or the newer) row
          // and left the judged one queued to replay.
          final index = current.indexWhere((e) =>
              e.id == event.id &&
              e.ownerUid == event.ownerUid &&
              e.type == event.type &&
              e.createdAtMs == event.createdAtMs);
          if (index < 0) return false;
          final snapshot = List<OfflineEvent>.of(current);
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
          if (!await _save()) {
            current
              ..clear()
              ..addAll(snapshot);
            pendingCount.value = _countPending(current);
            return false;
          }
          return true;
        }));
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
      // Once the app has named the signed-in account, only that
      // account's events arm the timer: another account's due event
      // firing a flush under this session can only bounce off the
      // owner guard, and signed out nothing arms at all.
      if (_hasActiveOwner && event.ownerUid != _activeOwnerUid) continue;
      if (next == null || event.nextAttemptAtMs < next.nextAttemptAtMs) {
        next = event;
      }
    }
    if (next == null) return;
    var waitMs = next.nextAttemptAtMs - nowMs;
    // The breaker only ever opens for one backoff (~18 minutes at
    // most). A longer remainder means the clock moved backwards
    // after it tripped; honouring it would park due events for
    // however far the clock had jumped, timer wake after timer
    // wake. Treat it as closed.
    if (_circuitOpenUntilMs - nowMs > 30 * 60 * 1000) {
      _circuitOpenUntilMs = 0;
    }
    final circuitWaitMs = _circuitOpenUntilMs - nowMs;
    if (circuitWaitMs > waitMs) waitMs = circuitWaitMs;
    // Never arm a timer for a far-off date: no real wait here
    // exceeds the backoff ceiling, and a huge duration is a clock
    // artifact. Waking in half an hour re-checks honestly.
    if (waitMs > 30 * 60 * 1000) waitMs = 30 * 60 * 1000;
    final ownerUid = next.ownerUid;
    _retryTimer = Timer(
      Duration(milliseconds: waitMs < 1000 ? 1000 : waitMs),
      () => unawaited(flush(ownerUid)),
    );
  }

  /// Sign-out keeps the outbox (the runs were really played) but the
  /// next account never sees them counted as its own; they flush when
  /// their owner signs back in.
  Future<void> refreshCount() =>
      _serialized(() => QsStorageLock.run(() => _load(reload: true)));

  static String _newId() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    return 'off-${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }
}
