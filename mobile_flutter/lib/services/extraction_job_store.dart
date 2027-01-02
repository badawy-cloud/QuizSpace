import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The extraction job the member last started, kept on the device.
///
/// The job runs on the worker whether or not the app is open, but the app used
/// to hold its id in a local variable inside one function: closing the app lost
/// the id, and the questions the member had already paid for were never read.
/// The id is written the moment the job is created and cleared only when the
/// questions are in the form or the job has failed for good.
class StoredExtractionJob {
  const StoredExtractionJob({
    required this.id,
    this.fileName = '',
    this.extractionMode = 'literal',
    this.idempotencyKey = '',
  });

  final String id;
  final String fileName;

  /// Which door started the job (`literal` | `generate`), so a resumed job
  /// is labelled by what it actually did. The worker's job view does not
  /// carry the mode yet; jobs stored before this field read as literal,
  /// which is the only door those versions had.
  final String extractionMode;

  /// The key the job was created with. A retry of the same file reuses it,
  /// so the worker answers with the job that already exists instead of
  /// minting a second one and burning a second file use.
  final String idempotencyKey;

  bool get isUsable => id.trim().isNotEmpty;
}

class ExtractionJobStore {
  const ExtractionJobStore();

  /// Versioned so a later shape can be read side by side with this one instead
  /// of guessing what an old string meant.
  static const String keyPrefix = 'extraction.job.v1.';

  /// The in-flight attempt for one member: the idempotency key minted for a
  /// file before its job exists, so a retry after a dropped connection (the
  /// create may or may not have landed) reuses the same key.
  static const String attemptKeyPrefix = 'extraction.attempt.v1.';

  /// The worker keeps creation files for at most 3 hours; a stored job or
  /// attempt older than that (plus slack) is dead. An entry with no usable
  /// timestamp is legacy and just as dead: its age cannot be proven inside
  /// the window, so it expires instead of resuming forever.
  static const Duration maxAge = Duration(hours: 4);

  String keyFor(String memberId) =>
      '$keyPrefix${memberId.trim().isEmpty ? 'local' : memberId.trim()}';

  String attemptKeyFor(String memberId) =>
      '$attemptKeyPrefix${memberId.trim().isEmpty ? 'local' : memberId.trim()}';

  static bool _isExpired(Object? savedAtMs) {
    if (savedAtMs is! num || savedAtMs <= 0) return true;
    final ageMs = DateTime.now().millisecondsSinceEpoch - savedAtMs;
    // A future stamp (clock wound back, hand-edited value) would
    // otherwise stay "fresh" for as long as it is ahead; its age
    // cannot be proven inside the window, so it expires.
    return ageMs < 0 || ageMs > maxAge.inMilliseconds;
  }

  /// Every operation runs one at a time, in the order it was asked
  /// for, like ProfileStore. Unserialized, a clear racing a save (or
  /// two claims for one file) interleaved their preference reads and
  /// writes, so the older operation could land last and resurrect a
  /// finished job or mint a second idempotency key.
  static Future<void> _chain = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() operation) {
    final run = _chain.then((_) => operation());
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<void> save({
    required String memberId,
    required String jobId,
    String fileName = '',
    String extractionMode = 'literal',
    String idempotencyKey = '',
  }) =>
      _serialized(() => _save(
            memberId: memberId,
            jobId: jobId,
            fileName: fileName,
            extractionMode: extractionMode,
            idempotencyKey: idempotencyKey,
          ));

  Future<void> _save({
    required String memberId,
    required String jobId,
    String fileName = '',
    String extractionMode = 'literal',
    String idempotencyKey = '',
  }) async {
    if (jobId.trim().isEmpty || memberId.trim().isEmpty) return;
    // Never throw into the flow that just paid for the job: a storage
    // failure here is exactly the loss this store exists to prevent,
    // and crashing the caller on top of it helps nobody.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        keyFor(memberId),
        jsonEncode({
          'id': jobId.trim(),
          'name': fileName,
          'mode': extractionMode == 'generate' ? 'generate' : 'literal',
          if (idempotencyKey.trim().isNotEmpty)
            'idempotency_key': idempotencyKey.trim(),
          'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }

  /// The stored job, or null when there is none or what is stored cannot be
  /// read. A broken, legacy (timestamp-less) or expired value is deleted on
  /// the spot, not left to be re-read — and re-failed — on every opening.
  Future<StoredExtractionJob?> read(String memberId) =>
      _serialized(() => _read(memberId));

  Future<StoredExtractionJob?> _read(String memberId) async {
    if (memberId.trim().isEmpty) return null;
    final SharedPreferences prefs;
    final String? raw;
    try {
      prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(keyFor(memberId));
    } catch (_) {
      return null;
    }
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        await prefs.remove(keyFor(memberId));
        return null;
      }
      final id = (decoded['id'] ?? '').toString().trim();
      if (id.isEmpty || _isExpired(decoded['saved_at_ms'])) {
        await prefs.remove(keyFor(memberId));
        return null;
      }
      return StoredExtractionJob(
        id: id,
        fileName: (decoded['name'] ?? '').toString(),
        extractionMode: (decoded['mode'] ?? '').toString() == 'generate'
            ? 'generate'
            : 'literal',
        idempotencyKey: (decoded['idempotency_key'] ?? '').toString().trim(),
      );
    } catch (_) {
      try {
        await prefs.remove(keyFor(memberId));
      } catch (_) {}
      return null;
    }
  }

  /// Clears the stored job. When [jobId] is given the slot is only emptied
  /// if it still holds that job: a late clear for a finished job must never
  /// delete the newer job another run already stored in the single slot.
  /// Callers that know which job they finished should always pass it.
  Future<void> clear(String memberId, {String? jobId}) =>
      _serialized(() => _clear(memberId, jobId: jobId));

  Future<void> _clear(String memberId, {String? jobId}) async {
    if (memberId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (jobId != null && jobId.trim().isNotEmpty) {
        final raw = prefs.getString(keyFor(memberId));
        if (raw == null) return;
        try {
          final decoded = jsonDecode(raw);
          final storedId =
              decoded is Map ? (decoded['id'] ?? '').toString().trim() : '';
          if (storedId != jobId.trim()) return;
        } catch (_) {
          return;
        }
      }
      await prefs.remove(keyFor(memberId));
    } catch (_) {}
  }

  /// The idempotency key for one file attempt, reused across retries.
  ///
  /// [fingerprint] names the attempt (file content, name, mode, count). A
  /// fresh stored attempt with the same fingerprint answers its key, so a
  /// retry whose first create may already have landed re-asks for the same
  /// job instead of paying for a duplicate. A different file, or an attempt
  /// past the retention window, stores [candidate] as the new key.
  Future<String> claimIdempotencyKey({
    required String memberId,
    required String fingerprint,
    required String candidate,
  }) =>
      _serialized(() => _claimIdempotencyKey(
            memberId: memberId,
            fingerprint: fingerprint,
            candidate: candidate,
          ));

  Future<String> _claimIdempotencyKey({
    required String memberId,
    required String fingerprint,
    required String candidate,
  }) async {
    if (memberId.trim().isEmpty) return candidate;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(attemptKeyFor(memberId));
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map &&
              (decoded['fingerprint'] ?? '').toString() == fingerprint &&
              !_isExpired(decoded['saved_at_ms'])) {
            final key = (decoded['key'] ?? '').toString().trim();
            if (key.isNotEmpty) return key;
          }
        } catch (_) {
          // A broken attempt is replaced below, never trusted.
        }
      }
      await prefs.setString(
        attemptKeyFor(memberId),
        jsonEncode({
          'key': candidate,
          'fingerprint': fingerprint,
          'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
        }),
      );
      return candidate;
    } catch (_) {
      return candidate;
    }
  }

  /// Ties the stored attempt to the job it created, so the attempt is only
  /// retired when that job reaches a terminal state.
  Future<void> bindAttemptJob({
    required String memberId,
    required String idempotencyKey,
    required String jobId,
  }) =>
      _serialized(() => _bindAttemptJob(
            memberId: memberId,
            idempotencyKey: idempotencyKey,
            jobId: jobId,
          ));

  Future<void> _bindAttemptJob({
    required String memberId,
    required String idempotencyKey,
    required String jobId,
  }) async {
    if (memberId.trim().isEmpty || jobId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(attemptKeyFor(memberId));
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map ||
          (decoded['key'] ?? '').toString().trim() != idempotencyKey.trim()) {
        return;
      }
      await prefs.setString(
        attemptKeyFor(memberId),
        jsonEncode({
          ...Map<String, dynamic>.from(decoded),
          'job_id': jobId.trim(),
        }),
      );
    } catch (_) {}
  }

  /// Retires the stored attempt once its job is finished for good, so
  /// deliberately running the same file again is a new job, not the old
  /// one's questions handed back. A [jobId] that does not match the bound
  /// job leaves a newer attempt untouched.
  Future<void> clearAttempt(String memberId, {String? jobId}) =>
      _serialized(() => _clearAttempt(memberId, jobId: jobId));

  Future<void> _clearAttempt(String memberId, {String? jobId}) async {
    if (memberId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (jobId != null && jobId.trim().isNotEmpty) {
        final raw = prefs.getString(attemptKeyFor(memberId));
        if (raw == null) return;
        try {
          final decoded = jsonDecode(raw);
          final bound =
              decoded is Map ? (decoded['job_id'] ?? '').toString().trim() : '';
          if (bound != jobId.trim()) return;
        } catch (_) {
          return;
        }
      }
      await prefs.remove(attemptKeyFor(memberId));
    } catch (_) {}
  }
}
