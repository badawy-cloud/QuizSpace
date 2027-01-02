// On-device memory for «مذاكرتي» subjects: the last study_hub_get
// payload (so the subjects open offline, labelled as the last copy)
// and the completion toggles made without a connection, waiting to be
// sent. Both are per account — an empty uid reads and writes nothing,
// so one member's subjects can never surface under another's sign-in.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A مكتمل/غير مكتمل tick that has not reached the server yet.
class PendingCompletion {
  const PendingCompletion({required this.completed, required this.queuedAt});

  final bool completed;
  final DateTime queuedAt;

  Map<String, dynamic> toJson() => {
        'completed': completed,
        'queued_at': queuedAt.toIso8601String(),
      };

  static PendingCompletion? fromJson(Object? raw) {
    if (raw is! Map) return null;
    // Salvage the strict spellings a hand-edited or older copy might
    // carry (string/number booleans, epoch-millisecond stamps)
    // instead of dropping a tick the member already made; anything
    // looser still reads as no tick.
    final completed = switch (raw['completed']) {
      final bool value => value,
      'true' || 1 => true,
      'false' || 0 => false,
      _ => null,
    };
    final stamp = raw['queued_at'];
    final at = switch (stamp) {
      final num ms when ms.isFinite =>
        DateTime.fromMillisecondsSinceEpoch(ms.round()),
      final String text => DateTime.tryParse(text) ??
          switch (int.tryParse(text.trim())) {
            final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
            null => null,
          },
      _ => null,
    };
    if (completed == null || at == null) return null;
    return PendingCompletion(completed: completed, queuedAt: at);
  }
}

class StudySubjectsStore {
  StudySubjectsStore({SharedPreferences? prefs}) : _injectedPrefs = prefs;

  final SharedPreferences? _injectedPrefs;

  static String cacheKeyFor(String uid) => 'qs_study_hub_cache_${uid.trim()}';
  static String pendingKeyFor(String uid) =>
      'qs_study_pending_toggles_${uid.trim()}';

  /// The diamond plan caps materials at 1,000, so a longer queue is
  /// corrupt, not thorough; the newest ticks are the ones kept.
  static const int maxPending = 1000;

  Future<SharedPreferences> _prefs() async =>
      _injectedPrefs ?? await SharedPreferences.getInstance();

  /// Every operation runs one at a time, in the order it was asked
  /// for, like the draft/extraction stores. Unserialized, the
  /// controller's unawaited queue saves raced each other through
  /// their preference reads, so an older snapshot could land after
  /// a newer tick and silently un-queue it.
  static Future<void> _chain = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() operation) {
    final run = _chain.then((_) => operation());
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// The last payload the server actually sent this account, with when.
  /// When [month] is given the copy must be that month's: last month's
  /// subjects drawn as this month's (offline, at a month boundary)
  /// would tick materials that are not on screen anymore. A copy
  /// saved before months were stamped cannot prove its month and is
  /// ignored the same way.
  Future<({Map<String, dynamic> payload, DateTime savedAt})?> loadCache(
          String uid,
          {String? month}) =>
      _serialized(() => _loadCache(uid, month: month));

  Future<({Map<String, dynamic> payload, DateTime savedAt})?> _loadCache(
      String uid,
      {String? month}) async {
    if (uid.trim().isEmpty) return null;
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(cacheKeyFor(uid));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      if (month != null && decoded['month']?.toString() != month) {
        return null;
      }
      final payload = decoded['payload'];
      final savedAt = DateTime.tryParse((decoded['saved_at'] ?? '').toString());
      // A copy stamped far in the future (clock wound back, edited
      // value) cannot prove it is the last copy; drawing it as
      // "saved tomorrow" would also mislabel its age on screen.
      if (payload is! Map ||
          savedAt == null ||
          savedAt.isAfter(DateTime.now().add(const Duration(days: 1)))) {
        return null;
      }
      return (
        payload: Map<String, dynamic>.from(payload),
        savedAt: savedAt,
      );
    } catch (_) {
      // A corrupt copy reads as no copy; the next live load replaces it.
      return null;
    }
  }

  Future<void> saveCache(String uid, Map<String, dynamic> payload,
      {String? month}) {
    if (uid.trim().isEmpty) return Future<void>.value();
    // Encode now, from the payload as handed over: the caller keeps
    // (and may mutate) the map while this save waits its turn.
    final String encoded;
    try {
      encoded = jsonEncode({
        'saved_at': DateTime.now().toIso8601String(),
        if (month != null) 'month': month,
        'payload': payload,
      });
    } catch (_) {
      return Future<void>.value();
    }
    return _serialized(() async {
      try {
        final prefs = await _prefs();
        await prefs.setString(cacheKeyFor(uid), encoded);
      } catch (_) {
        // Best-effort: the live data still shows for this session.
      }
    });
  }

  /// A queued tick older than this is dead: the material has long
  /// since been settled some other way, and landing a month-old tick
  /// on a fresh open would flip a state the member no longer means.
  static const Duration pendingMaxAge = Duration(days: 30);

  /// Pending completion toggles by material id, expired ones dropped.
  Future<Map<String, PendingCompletion>> loadPending(String uid) =>
      _serialized(() => _loadPending(uid));

  Future<Map<String, PendingCompletion>> _loadPending(String uid) async {
    if (uid.trim().isEmpty) return const {};
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(pendingKeyFor(uid));
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final now = DateTime.now();
      final kept = <String, PendingCompletion>{
        for (final entry in decoded.entries)
          if (entry.key.toString().trim().isNotEmpty)
            if (PendingCompletion.fromJson(entry.value) case final pending?
                when now.difference(pending.queuedAt) <= pendingMaxAge &&
                    !pending.queuedAt
                        .isAfter(now.add(const Duration(days: 1))))
              entry.key.toString(): pending,
      };
      final capped = _capPending(kept);
      if (capped.length != decoded.length) {
        // Prune what was dropped (expired, future, blank-id, over
        // cap) instead of re-filtering the same dead entries — and
        // re-reading an unbounded corrupt queue — on every open.
        try {
          if (capped.isEmpty) {
            await prefs.remove(pendingKeyFor(uid));
          } else {
            await prefs.setString(
              pendingKeyFor(uid),
              jsonEncode({
                for (final entry in capped.entries)
                  entry.key: entry.value.toJson(),
              }),
            );
          }
        } catch (_) {}
      }
      return capped;
    } catch (_) {
      return const {};
    }
  }

  static Map<String, PendingCompletion> _capPending(
      Map<String, PendingCompletion> pending) {
    final clean = <String, PendingCompletion>{
      for (final entry in pending.entries)
        if (entry.key.trim().isNotEmpty) entry.key: entry.value,
    };
    if (clean.length <= maxPending) return clean;
    final newestFirst = clean.entries.toList()
      ..sort((a, b) => b.value.queuedAt.compareTo(a.value.queuedAt));
    return Map.fromEntries(newestFirst.take(maxPending));
  }

  Future<void> savePending(
      String uid, Map<String, PendingCompletion> pending) {
    if (uid.trim().isEmpty) return Future<void>.value();
    // Snapshot-encode synchronously: callers pass their live queue
    // map and keep mutating it while this save waits its turn, so
    // encoding after an await could persist a state nobody asked
    // for (or miss the tick this save was for).
    final capped = _capPending(Map.of(pending));
    final encoded = capped.isEmpty
        ? null
        : jsonEncode({
            for (final entry in capped.entries)
              entry.key: entry.value.toJson(),
          });
    return _serialized(() async {
      try {
        final prefs = await _prefs();
        if (encoded == null) {
          await prefs.remove(pendingKeyFor(uid));
        } else {
          await prefs.setString(pendingKeyFor(uid), encoded);
        }
      } catch (_) {
        // Best-effort: the toggle still lives in memory and retries on
        // the next open while this session lasts.
      }
    });
  }
}
