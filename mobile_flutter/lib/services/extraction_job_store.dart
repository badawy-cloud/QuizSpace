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
  });

  final String id;
  final String fileName;

  /// Which door started the job (`literal` | `generate`), so a resumed job
  /// is labelled by what it actually did. The worker's job view does not
  /// carry the mode yet; jobs stored before this field read as literal,
  /// which is the only door those versions had.
  final String extractionMode;

  bool get isUsable => id.trim().isNotEmpty;
}

class ExtractionJobStore {
  const ExtractionJobStore();

  /// Versioned so a later shape can be read side by side with this one instead
  /// of guessing what an old string meant.
  static const String keyPrefix = 'extraction.job.v1.';

  String keyFor(String memberId) =>
      '$keyPrefix${memberId.trim().isEmpty ? 'local' : memberId.trim()}';

  Future<void> save({
    required String memberId,
    required String jobId,
    String fileName = '',
    String extractionMode = 'literal',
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
          'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }

  /// The stored job, or null when there is none or what is stored cannot be
  /// read. A broken value is not worth an error on the member's screen.
  Future<StoredExtractionJob?> read(String memberId) async {
    if (memberId.trim().isEmpty) return null;
    final String? raw;
    try {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(keyFor(memberId));
    } catch (_) {
      return null;
    }
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final id = (decoded['id'] ?? '').toString().trim();
      if (id.isEmpty) return null;
      // The worker keeps creation files for at most 3 hours; a job
      // older than that (plus slack) is dead, and resuming it only
      // sends the member to a failure. Jobs stored before the
      // timestamp existed read as fresh once, then age out.
      final savedAtMs = decoded['saved_at_ms'];
      if (savedAtMs is num &&
          DateTime.now().millisecondsSinceEpoch - savedAtMs >
              const Duration(hours: 4).inMilliseconds) {
        return null;
      }
      return StoredExtractionJob(
        id: id,
        fileName: (decoded['name'] ?? '').toString(),
        extractionMode: (decoded['mode'] ?? '').toString() == 'generate'
            ? 'generate'
            : 'literal',
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> clear(String memberId) async {
    if (memberId.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(keyFor(memberId));
    } catch (_) {}
  }
}
