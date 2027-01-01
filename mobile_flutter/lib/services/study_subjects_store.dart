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
    final at = DateTime.tryParse((raw['queued_at'] ?? '').toString());
    if (raw['completed'] is! bool || at == null) return null;
    return PendingCompletion(completed: raw['completed'] as bool, queuedAt: at);
  }
}

class StudySubjectsStore {
  StudySubjectsStore({SharedPreferences? prefs}) : _injectedPrefs = prefs;

  final SharedPreferences? _injectedPrefs;

  static String cacheKeyFor(String uid) => 'qs_study_hub_cache_$uid';
  static String pendingKeyFor(String uid) => 'qs_study_pending_toggles_$uid';

  Future<SharedPreferences> _prefs() async =>
      _injectedPrefs ?? await SharedPreferences.getInstance();

  /// The last payload the server actually sent this account, with when.
  Future<({Map<String, dynamic> payload, DateTime savedAt})?> loadCache(
      String uid) async {
    if (uid.trim().isEmpty) return null;
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(cacheKeyFor(uid.trim()));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final payload = decoded['payload'];
      final savedAt = DateTime.tryParse((decoded['saved_at'] ?? '').toString());
      if (payload is! Map || savedAt == null) return null;
      return (
        payload: Map<String, dynamic>.from(payload),
        savedAt: savedAt,
      );
    } catch (_) {
      // A corrupt copy reads as no copy; the next live load replaces it.
      return null;
    }
  }

  Future<void> saveCache(String uid, Map<String, dynamic> payload) async {
    if (uid.trim().isEmpty) return;
    try {
      final prefs = await _prefs();
      await prefs.setString(
        cacheKeyFor(uid.trim()),
        jsonEncode({
          'saved_at': DateTime.now().toIso8601String(),
          'payload': payload,
        }),
      );
    } catch (_) {
      // Best-effort: the live data still shows for this session.
    }
  }

  /// Pending completion toggles by material id.
  Future<Map<String, PendingCompletion>> loadPending(String uid) async {
    if (uid.trim().isEmpty) return const {};
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(pendingKeyFor(uid.trim()));
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final entry in decoded.entries)
          if (PendingCompletion.fromJson(entry.value) != null)
            entry.key.toString(): PendingCompletion.fromJson(entry.value)!,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> savePending(
      String uid, Map<String, PendingCompletion> pending) async {
    if (uid.trim().isEmpty) return;
    try {
      final prefs = await _prefs();
      if (pending.isEmpty) {
        await prefs.remove(pendingKeyFor(uid.trim()));
      } else {
        await prefs.setString(
          pendingKeyFor(uid.trim()),
          jsonEncode({
            for (final entry in pending.entries)
              entry.key: entry.value.toJson(),
          }),
        );
      }
    } catch (_) {
      // Best-effort: the toggle still lives in memory and retries on
      // the next open while this session lasts.
    }
  }
}
