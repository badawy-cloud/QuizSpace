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

  /// A stored field as text, or '' for a container: `{"id": {...}}` must
  /// not read back as the literal string `"{...}"` posing as a job id.
  static String _scalarText(Object? value) {
    if (value is String) return value;
    if (value is num && value.isFinite) return value.toString();
    return '';
  }

  static bool _isExpired(Object? savedAtMs) {
    // String stamps count (an older/hand-edited copy), but NaN
    // fails every comparison below, so without the finiteness
    // check a NaN stamp read as fresh forever.
    final stamp = savedAtMs is num
        ? savedAtMs.toDouble()
        : double.tryParse(savedAtMs?.toString().trim() ?? '');
    if (stamp == null || !stamp.isFinite || stamp <= 0) return true;
    final ageMs = DateTime.now().millisecondsSinceEpoch - stamp;
    // A stamp far in the future (clock wound back, hand-edited
    // value) would otherwise stay "fresh" for as long as it is
    // ahead, so it expires; a few minutes of clock skew between
    // save and read must not kill a job the member just paid for.
    return ageMs < -const Duration(minutes: 5).inMilliseconds ||
        ageMs > maxAge.inMilliseconds;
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
    // read() drops an id past 512 as corrupt, so storing one only
    // writes a slot the next opening deletes unread.
    if (jobId.trim().isEmpty ||
        jobId.trim().length > 512 ||
        memberId.trim().isEmpty) {
      return;
    }
    // Never throw into the flow that just paid for the job: a storage
    // failure here is exactly the loss this store exists to prevent,
    // and crashing the caller on top of it helps nobody.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        keyFor(memberId),
        jsonEncode({
          'id': jobId.trim(),
          // The name is a label, not identity: cap it (by runes, so a
          // surrogate pair is never split) instead of letting an absurd
          // name bloat the shared preferences file.
          'name': fileName.runes.length > 255
              ? String.fromCharCodes(fileName.runes.take(255))
              : fileName,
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
      final id = _scalarText(decoded['id']).trim();
      // An id/key far beyond any the worker mints is corrupt;
      // truncating it would resume nothing, so the slot is dropped
      // whole instead of handing a megabyte "id" to the resume UI.
      if (id.isEmpty ||
          id.length > 512 ||
          _scalarText(decoded['idempotency_key']).trim().length > 512 ||
          _isExpired(decoded['saved_at_ms'])) {
        await prefs.remove(keyFor(memberId));
        return null;
      }
      final storedName = _scalarText(decoded['name']);
      return StoredExtractionJob(
        id: id,
        fileName: storedName.runes.length > 255
            ? String.fromCharCodes(storedName.runes.take(255))
            : storedName,
        extractionMode: _scalarText(decoded['mode']).trim() == 'generate'
            ? 'generate'
            : 'literal',
        idempotencyKey: _scalarText(decoded['idempotency_key']).trim(),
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
              decoded is Map ? _scalarText(decoded['id']).trim() : '';
          if (storedId != jobId.trim()) return;
        } catch (_) {
          // A corrupt slot holds no resumable job, newer or otherwise;
          // leaving it only re-fails on every opening. Fall through and
          // delete it, as read() does.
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
    // An empty fingerprint names no file: storing it would make every
    // unnamed attempt share one key across different files. An empty
    // candidate is not a key worth storing either.
    if (memberId.trim().isEmpty ||
        fingerprint.trim().isEmpty ||
        fingerprint.length > 4096 ||
        candidate.trim().isEmpty) {
      return candidate.trim();
    }
    // Store and return the same spelling: the stored copy was
    // trimmed on read-back, so an untrimmed candidate came back
    // as a different key than the one first handed out.
    candidate = candidate.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(attemptKeyFor(memberId));
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map &&
              _scalarText(decoded['fingerprint']) == fingerprint &&
              !_isExpired(decoded['saved_at_ms'])) {
            final key = _scalarText(decoded['key']).trim();
            // A key far beyond any this app mints is corrupt; the
            // worker never accepted it, so replacing it cannot
            // duplicate a job that exists.
            if (key.isNotEmpty && key.length <= 512) return key;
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
    if (memberId.trim().isEmpty ||
        jobId.trim().isEmpty ||
        jobId.trim().length > 512) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(attemptKeyFor(memberId));
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map ||
          _scalarText(decoded['key']).trim() != idempotencyKey.trim() ||
          // Rewriting a slot whose fingerprint/timestamp no longer
          // reads would destroy the very identity a retry matches
          // on, minting a second paid job for the same file. Leave
          // such a slot exactly as found instead.
          _scalarText(decoded['fingerprint']).isEmpty ||
          _isExpired(decoded['saved_at_ms'])) {
        return;
      }
      // Rebuild from the known fields only: spreading the stored
      // map carried any corrupt/oversized extra fields forward
      // into every later rewrite of the attempt slot.
      await prefs.setString(
        attemptKeyFor(memberId),
        jsonEncode({
          'key': _scalarText(decoded['key']).trim(),
          'fingerprint': _scalarText(decoded['fingerprint']),
          'saved_at_ms': decoded['saved_at_ms'],
          'job_id': jobId.trim(),
        }),
      );
    } catch (_) {}
  }

  /// The job this attempt already created, when the stored attempt
  /// for exactly this file is fresh and bound to one.
  ///
  /// A retry that finds a bound job must watch that job, not upload
  /// the file again: the upload is a second file use for work the
  /// member already paid for, even when the worker dedupes the
  /// create behind the same idempotency key.
  Future<String?> boundAttemptJobId({
    required String memberId,
    required String fingerprint,
  }) =>
      _serialized(() => _boundAttemptJobId(
            memberId: memberId,
            fingerprint: fingerprint,
          ));

  Future<String?> _boundAttemptJobId({
    required String memberId,
    required String fingerprint,
  }) async {
    if (memberId.trim().isEmpty || fingerprint.trim().isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(attemptKeyFor(memberId));
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map ||
          _scalarText(decoded['fingerprint']) != fingerprint ||
          _isExpired(decoded['saved_at_ms'])) {
        return null;
      }
      final jobId = _scalarText(decoded['job_id']).trim();
      return jobId.isEmpty || jobId.length > 512 ? null : jobId;
    } catch (_) {
      return null;
    }
  }

  /// Retires an attempt that never created a job, matched by its key.
  ///
  /// A definitive create refusal (the day's uses spent, a validation
  /// refusal, an ended session) created nothing, so keeping its key
  /// only risks the worker replaying that refusal under the same
  /// idempotency key when the member retries after upgrading or the
  /// limit resets. A bound attempt is never touched here: its job
  /// exists and a retry must reuse it.
  Future<void> clearUnboundAttempt({
    required String memberId,
    required String idempotencyKey,
  }) =>
      _serialized(() => _clearUnboundAttempt(
            memberId: memberId,
            idempotencyKey: idempotencyKey,
          ));

  Future<void> _clearUnboundAttempt({
    required String memberId,
    required String idempotencyKey,
  }) async {
    if (memberId.trim().isEmpty || idempotencyKey.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(attemptKeyFor(memberId));
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map ||
          _scalarText(decoded['key']).trim() != idempotencyKey.trim() ||
          _scalarText(decoded['job_id']).trim().isNotEmpty) {
        return;
      }
      await prefs.remove(attemptKeyFor(memberId));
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
              decoded is Map ? _scalarText(decoded['job_id']).trim() : '';
          if (bound != jobId.trim()) return;
        } catch (_) {
          // Corrupt attempt: nothing resumable to protect; delete below.
        }
      }
      await prefs.remove(attemptKeyFor(memberId));
    } catch (_) {}
  }
}
