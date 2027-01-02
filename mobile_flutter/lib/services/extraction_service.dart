import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart' as firebase;

import '../data/quizspace_repository.dart';
import '../security/app_integrity.dart';
import '../security/pinned_http.dart';
import 'account_security_api.dart';
import 'extraction_errors.dart';
import 'extraction_job_store.dart';

/// The job is still running and the phone stopped watching it.
///
/// This is not a failure. The worker keeps reading whether or not the app is
/// open, so the screen keeps the job's id and picks the work back up when the
/// member returns instead of paying to read the same file twice.
class ExtractionStillRunning implements Exception {
  const ExtractionStillRunning({required this.jobId, this.fileName = ''});

  final String jobId;
  final String fileName;

  @override
  String toString() => 'ExtractionStillRunning($jobId)';
}

/// What a retry does with the job its attempt already created.
enum BoundExtractionJobAction {
  /// The job exists and is not finished failing: watch it. Uploading
  /// the file again would spend a second file use on paid work.
  watch,

  /// The job finished failing: retire the attempt and start fresh,
  /// so a deliberate retry is a new attempt instead of the same
  /// failure handed back after a pointless re-upload.
  restart,
}

/// The retry decision for a bound job, kept pure so it is provable
/// without a worker: only a terminal failure restarts.
BoundExtractionJobAction boundExtractionJobAction(ExtractionJob job) =>
    job.isFailed
        ? BoundExtractionJobAction.restart
        : BoundExtractionJobAction.watch;

/// One extraction job as the worker reports it.
class ExtractionJob {
  const ExtractionJob({
    required this.id,
    required this.status,
    required this.progress,
    required this.message,
    required this.error,
    required this.title,
    required this.questions,
    this.fileName = '',
    this.warnings = const <String>[],
    this.createdAt,
    this.extractionMode = 'literal',
  });

  final String id;
  final String status;
  final int progress;
  final String? message;
  final String? error;
  final String? title;
  final List<Map<String, dynamic>> questions;

  /// The name of the file this job is reading, as it was uploaded.
  final String fileName;

  /// What the member should know about how the file was read, in their own
  /// words. Empty when there was nothing to say.
  final List<String> warnings;

  /// When the job was created, as the worker reports it. The uploaded file is
  /// kept for [ExtractionService.retention] and no longer, so a job older than
  /// that can never finish and must not be resumed.
  final DateTime? createdAt;

  /// Which door made this job: `literal` reads the questions already in the
  /// file (answers from the file only), `generate` writes new questions from
  /// the file's explanation. The two never fall back into each other, so the
  /// screen labels the result by this. The worker's job view does not carry
  /// it yet, so a resumed job's mode comes from the device store and this
  /// parse only picks it up once the worker sends it.
  final String extractionMode;

  bool get isGenerate => extractionMode == 'generate';
  bool get isComplete => status == 'complete';
  bool get isFailed => status == 'error' || status == 'cancelled';

  /// A scalar field as text, or null for a container: a malformed payload
  /// carrying `{"id": {...}}` must read as no id, never as the string
  /// `"{...}"` posing as a resumable job.
  static String? _scalarText(Object? value) {
    if (value is String) return value;
    if (value is num && value.isFinite) return value.toString();
    return null;
  }

  static int _progress(Object? value) {
    // A string number is still a number; NaN/Infinity (which `.round()`
    // throws on) and anything else read as no progress reported.
    final parsed = value is num
        ? value.toDouble()
        : value is String
            ? double.tryParse(value.trim())
            : null;
    if (parsed == null || !parsed.isFinite) return 0;
    return parsed.round().clamp(0, 100);
  }

  static DateTime? _createdAt(Object? value) {
    if (value is num && value.isFinite && value > 0) {
      // Epoch milliseconds, the other shape a worker may send.
      // Range-checked first: a huge-but-finite stamp (1e20) threw
      // inside fromMillisecondsSinceEpoch, crashing the parse of
      // an otherwise readable job.
      if (value < 946684800000 || value > 4102444800000) return null;
      return DateTime.fromMillisecondsSinceEpoch(value.round(), isUtc: true);
    }
    final text = _scalarText(value);
    return text == null ? null : DateTime.tryParse(text.trim());
  }

  factory ExtractionJob.fromMap(Map<String, dynamic> map) {
    final quiz = map['quiz'];
    final quizMap = quiz is Map
        ? <String, dynamic>{
            for (final entry in quiz.entries)
              if (entry.key is String) entry.key as String: entry.value,
          }
        : const <String, dynamic>{};
    final rawQuestions = quizMap['questions'];
    final status = (_scalarText(map['status']) ?? '').trim().toLowerCase();
    String capped(String? value, int runes) {
      final text = value ?? '';
      return text.runes.length > runes
          ? String.fromCharCodes(text.runes.take(runes))
          : text;
    }

    final rawId = (_scalarText(map['id']) ?? '').trim();
    return ExtractionJob(
      // An id past any the worker mints is corrupt, not resumable:
      // it reads as no id instead of being stored and polled.
      id: rawId.length > 512 ? '' : rawId,
      status: status.isEmpty ? 'pending' : status,
      progress: _progress(map['progressPercentage']),
      // Progress words are shown raw by at least one screen, so
      // they are gated here: member Arabic or nothing.
      message:
          memberFacingExtractionWarning(_scalarText(map['progressMessage'])),
      error: capped(_scalarText(map['errorMessage']), 2000).isEmpty
          ? null
          : capped(_scalarText(map['errorMessage']), 2000),
      title: capped(_scalarText(quizMap['title']), 300).isEmpty
          ? null
          : capped(_scalarText(quizMap['title']), 300),
      fileName: capped(_scalarText(map['sourceFileName']), 255),
      createdAt: _createdAt(map['createdAt']),
      extractionMode:
          (_scalarText(map['extractionMode']) ?? '').trim().toLowerCase() ==
                  'generate'
              ? 'generate'
              : 'literal',
      // Gated, deduped and capped at the parse: warnings are joined
      // raw into a member note downstream, so a code, a link, an
      // English sentence or five hundred repeats must not ride in.
      warnings: (map['warnings'] is List)
          ? (map['warnings'] as List)
              .whereType<String>()
              .map(memberFacingExtractionWarning)
              .whereType<String>()
              .toSet()
              .take(5)
              .toList(growable: false)
          : const <String>[],
      questions: rawQuestions is List
          ? rawQuestions
              .whereType<Map>()
              .map((item) => <String, dynamic>{
                    for (final entry in item.entries)
                      if (entry.key is String) entry.key as String: entry.value,
                  })
              .toList(growable: false)
          : const <Map<String, dynamic>>[],
    );
  }
}

/// File to quiz extraction on the phone.
///
/// The file's bytes go up exactly as picked - never re-encoded, never reduced
/// to plain text on the phone - so the answer evidence printed in the file
/// (a bold or red option) reaches the worker's normalization intact.
///
/// The bytes go straight to storage through a signed URL the server hands this
/// account (the app has no Supabase session, so it cannot write to the bucket
/// itself), and the worker creates and runs the job as the same user. The
/// server keeps doing the reading: the same bucket, the same 12 MB cap, the
/// same document types and the same extraction code the web create flow uses.
class ExtractionService {
  ExtractionService({
    required this.repository,
    this.jobStore = const ExtractionJobStore(),
    String? workerUrl,
    this.pollInterval = const Duration(seconds: 3),
    this.uploadDeadline = const Duration(minutes: 10),
  }) : _workerUrl = workerUrl ?? ExtractionService.workerUrl;

  final QuizSpaceRepository repository;

  /// Where the job id and the attempt's idempotency key live between
  /// openings, per account.
  final ExtractionJobStore jobStore;

  /// How often a watched job is polled before backoff stretches it.
  final Duration pollInterval;

  /// The whole upload's ceiling, however steadily it dribbles: a chunk
  /// timeout alone lets a stalled-but-alive connection hold the screen
  /// (and the signed URL) forever.
  final Duration uploadDeadline;

  final String _workerUrl;

  static const workerUrl = String.fromEnvironment('AI_WORKER_URL');

  /// Runs and watches already in flight, keyed by owner + attempt/job.
  /// Static because the creator builds a fresh service per access: an
  /// instance guard would guard nothing. A second call for the same file
  /// joins the first instead of uploading and paying again.
  static final Map<String, Future<ExtractionJob>> _inFlight =
      <String, Future<ExtractionJob>>{};

  static Future<ExtractionJob> _joinInFlight(
      String key, Future<ExtractionJob> Function() start) {
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = start();
    _inFlight[key] = future;
    // The cleanup branch swallows its own copy of the outcome; the caller
    // still receives the original future, error and all.
    future.then((_) {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    }, onError: (Object _) {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    });
    return future;
  }

  void _ensureWorkerConfigured() {
    if (_workerUrl.trim().isEmpty) {
      throw const MobileSessionException(
          'خدمة الاستخراج غير مضبوطة في نسخة التطبيق الحالية.');
    }
  }

  /// The account that started the work, checked again before anything is
  /// created or handed back: an account switch mid-flight must not create
  /// a job (or land questions) under the new holder with the old token.
  void _ensureSameOwner(String owner) {
    if (owner.isEmpty) return;
    if (memberId != owner) {
      throw const MobileSessionException(
          'الحساب اتغير أثناء قراءة الملف، فوقفنا العملية. ارفع الملف تاني من الحساب الحالي.');
    }
  }

  /// How long the worker keeps an uploaded file: three hours at most, then
  /// it is deleted. A job older than this cannot finish, because its source
  /// is gone - so the app states the window where the member picks a file,
  /// and refuses to resume past it.
  static const Duration retention = Duration(hours: 3);
  static const maxBytes = 12 * 1024 * 1024;

  /// The web's accepted document types, in the order its picker offers them.
  static const mimeTypes = <String, String>{
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx':
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'txt': 'text/plain',
    'md': 'text/markdown',
  };

  static List<String> get allowedExtensions =>
      mimeTypes.keys.toList(growable: false);

  /// The body `POST /api/ai/extraction-jobs` reads, the web client's shape.
  /// The mode travels exactly as chosen: `literal` extracts the file's own
  /// questions and `generate` writes new ones from its explanation (the
  /// worker routes that through the gateway's generate-questions job). A
  /// count only rides along for generation; literal extraction takes every
  /// question the file holds, so sending one would cap the paper.
  static Map<String, dynamic> jobRequestBody({
    required String idempotencyKey,
    required String storagePath,
    required String mimeType,
    required String fileName,
    String extractionMode = 'literal',
    int requestedQuestionCount = 0,
  }) {
    final mode = extractionMode == 'generate' ? 'generate' : 'literal';
    return {
      'idempotencyKey': idempotencyKey,
      'fileStoragePath': storagePath,
      'mimeType': mimeType,
      // By runes, not code units: a substring cut can split a surrogate
      // pair (an emoji in the name) and send a lone surrogate upstream.
      'sourceFileName': fileName.runes.length > 255
          ? String.fromCharCodes(fileName.runes.take(255))
          : fileName,
      'extractionMode': mode,
      if (mode == 'generate' && requestedQuestionCount > 0)
        'requestedQuestionCount': requestedQuestionCount.clamp(1, 500),
    };
  }

  /// The signed upload the server handed back, or null when it is not
  /// one: container values read as absent (never their `"{...}"`
  /// spelling sent as a storage path), and the URL must be https —
  /// the member's file bytes never travel to a plaintext or relative
  /// address a malformed reply named.
  static ({String signedUrl, String storagePath})? usableSignedUpload(
      Map<String, dynamic> upload) {
    final signedUrl = upload['signed_url'];
    final storagePath = upload['path'];
    if (signedUrl is! String || storagePath is! String) return null;
    final url = signedUrl.trim();
    final path = storagePath.trim();
    if (url.isEmpty || path.isEmpty || path.length > 1024) return null;
    final uri = Uri.tryParse(url);
    // https everywhere the bytes could leave the phone; plain http
    // only to this device itself (a local worker in tests/dev).
    final loopback = uri != null &&
        (uri.host == '127.0.0.1' ||
            uri.host == 'localhost' ||
            uri.host == '::1');
    if (uri == null ||
        (uri.scheme != 'https' && !(uri.scheme == 'http' && loopback)) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return (signedUrl: url, storagePath: path);
  }

  /// Ceiling on a worker reply body. A job carrying 200 questions is
  /// well under this; an unbounded join let a malformed or hostile
  /// reply grow in memory until the phone killed the app mid-job.
  static const int maxResponseBytes = 16 * 1024 * 1024;

  /// Reads a worker reply as text, refusing past [maxBytes] instead
  /// of buffering without limit. The refusal is transient: the job
  /// itself is untouched and a later poll may read cleanly.
  static Future<String> readBoundedWorkerBody(
    Stream<List<int>> body, {
    int maxBytes = maxResponseBytes,
  }) async {
    final bytes = <int>[];
    await for (final chunk in body) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) {
        throw const MobileSessionException(
            'وصل رد كبير زيادة من خدمة الاستخراج. حاول مرة أخرى.',
            transient: true);
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static String? mimeFor(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return null;
    return mimeTypes[fileName.substring(dot + 1).toLowerCase()];
  }

  /// Names one attempt at one file: content, name, door and count. The
  /// same file retried is the same attempt (same idempotency key); a
  /// different file, door or count is a new one.
  static String attemptFingerprint({
    required String fileName,
    required Uint8List bytes,
    required String extractionMode,
    required int requestedQuestionCount,
  }) {
    // Two 32-bit FNV-1a passes with different seeds; enough to tell files
    // apart on one device without hashing 12 MB through a crypto package.
    var hashA = 0x811c9dc5;
    var hashB = 0x01000193;
    for (final byte in bytes) {
      hashA = ((hashA ^ byte) * 0x01000193) & 0xffffffff;
      hashB = ((hashB * 0x85ebca6b) ^ byte) & 0xffffffff;
    }
    final mode = extractionMode == 'generate' ? 'generate' : 'literal';
    // The count the request body will actually carry: literal sends none
    // and generate clamps, so counts that produce the identical request
    // must name the identical attempt — otherwise a retry whose count
    // field merely drifted mints a second paid job for the same file.
    final effectiveCount = mode == 'generate' && requestedQuestionCount > 0
        ? requestedQuestionCount.clamp(1, 500)
        : 0;
    return '$mode|$effectiveCount|${bytes.length}|'
        '${hashA.toRadixString(16)}-${hashB.toRadixString(16)}|$fileName';
  }

  /// Picks nothing itself: the screen chooses the file, this runs the upload,
  /// the job and the polling, and reports progress as it goes.
  ///
  /// A second call for the same file while the first is still in flight
  /// joins it instead of uploading again, and a retry after a failure
  /// reuses the attempt's stored idempotency key, so the worker answers
  /// with the job that already exists rather than minting a duplicate and
  /// burning a second file use.
  Future<ExtractionJob> run({
    required String fileName,
    required Uint8List bytes,
    required void Function(double fraction) onUploadProgress,
    required void Function(ExtractionJob job) onJob,
    void Function(ExtractionJob job)? onCreated,
    String extractionMode = 'literal',
    int requestedQuestionCount = 0,
  }) {
    final fingerprint = attemptFingerprint(
      fileName: fileName,
      bytes: bytes,
      extractionMode: extractionMode,
      requestedQuestionCount: requestedQuestionCount,
    );
    return _joinInFlight(
        'run|$memberId|$fingerprint',
        () => _runOnce(
              fileName: fileName,
              bytes: bytes,
              fingerprint: fingerprint,
              onUploadProgress: onUploadProgress,
              onJob: onJob,
              onCreated: onCreated,
              extractionMode: extractionMode,
              requestedQuestionCount: requestedQuestionCount,
            ));
  }

  Future<ExtractionJob> _runOnce({
    required String fileName,
    required Uint8List bytes,
    required String fingerprint,
    required void Function(double fraction) onUploadProgress,
    required void Function(ExtractionJob job) onJob,
    void Function(ExtractionJob job)? onCreated,
    required String extractionMode,
    required int requestedQuestionCount,
  }) async {
    AppIntegrityGuard.ensureGenuine();
    if (bytes.isEmpty) {
      throw const MobileSessionException('الملف فاضي. اختر ملفًا فيه أسئلة.');
    }
    if (bytes.length > maxBytes) {
      throw const MobileSessionException(
          'حجم الملف لازم يكون أقل من 12 ميجابايت.');
    }
    final mimeType = mimeFor(fileName);
    if (mimeType == null) {
      throw const MobileSessionException(
          'الملفات المدعومة: PDF أو Word أو نص.');
    }
    _ensureWorkerConfigured();

    // The owner is captured before any await that could outlive an account
    // switch, and re-checked before the job is created and before its
    // questions are handed back.
    final owner = memberId;
    final token = await sessionToken();
    _ensureSameOwner(owner);

    // A retry of an attempt that already created its job watches
    // that job instead of uploading (and spending a file use) again.
    // This is the path after the app was closed mid-job: the
    // creator's in-memory guard is gone, but the bound attempt on
    // the device still names the paid job. A fetch failure rethrows
    // rather than starting a duplicate behind a dropped connection;
    // only a job the worker says is gone (404/410) restarts fresh.
    final boundJobId = owner.isEmpty
        ? null
        : await jobStore.boundAttemptJobId(
            memberId: owner, fingerprint: fingerprint);
    if (boundJobId != null) {
      _ensureSameOwner(owner);
      ExtractionJob? bound;
      try {
        bound = await fetchJob(boundJobId, token: token);
      } on MobileSessionException catch (error) {
        if (error.code != 'http_404' && error.code != 'http_410') rethrow;
        await jobStore.clearAttempt(owner, jobId: boundJobId);
        await jobStore.clear(owner, jobId: boundJobId);
      }
      if (bound != null) {
        _ensureSameOwner(owner);
        if (boundExtractionJobAction(bound) == BoundExtractionJobAction.watch) {
          onCreated?.call(bound);
          onJob(bound);
          return watch(job: bound, onJob: onJob);
        }
        // Terminal failure: retire it so the fresh attempt below
        // mints a new key instead of replaying this failure.
        await jobStore.clearAttempt(owner, jobId: bound.id);
        await jobStore.clear(owner, jobId: bound.id);
        _ensureSameOwner(owner);
      }
    }

    final upload = await repository.requestExtractionUpload(
      fileName: fileName,
      mimeType: mimeType,
      byteSize: bytes.length,
    );
    final usableUpload = usableSignedUpload(upload);
    if (usableUpload == null) {
      throw const MobileSessionException(
          'تعذر تجهيز رفع الملف. حاول مرة أخرى.');
    }
    final signedUrl = usableUpload.signedUrl;
    final storagePath = usableUpload.storagePath;
    _ensureSameOwner(owner);

    await _putBytes(
        signedUrl: signedUrl,
        bytes: bytes,
        mimeType: mimeType,
        onProgress: onUploadProgress);
    _ensureSameOwner(owner);

    // The stored key, not a fresh mint: if the first create landed and its
    // answer was lost, this re-asks for that same job.
    final idempotencyKey = await jobStore.claimIdempotencyKey(
      memberId: owner,
      fingerprint: fingerprint,
      candidate: _newIdempotencyKey(),
    );
    final Map<String, dynamic> created;
    try {
      created = await _request(
        token: token,
        method: 'POST',
        path: '/api/ai/extraction-jobs',
        body: jobRequestBody(
          idempotencyKey: idempotencyKey,
          storagePath: storagePath,
          mimeType: mimeType,
          fileName: fileName,
          extractionMode: extractionMode,
          requestedQuestionCount: requestedQuestionCount,
        ),
      );
    } on MobileSessionException catch (error) {
      // A definitive refusal created no job (the day's uses spent, a
      // validation refusal, an ended session): retire the unbound
      // key so a retry after upgrading, the limit resetting or
      // signing in again is a fresh attempt, not this refusal
      // replayed under the same idempotency key. A transient
      // failure may have landed, and a 409 names an existing job,
      // so both keep the key.
      if (!error.transient && error.code != 'http_409') {
        await jobStore.clearUnboundAttempt(
            memberId: owner, idempotencyKey: idempotencyKey);
      }
      rethrow;
    }
    final jobMap = created['job'];
    final job = ExtractionJob.fromMap(jobMap is Map
        ? Map<String, dynamic>.from(jobMap)
        : const <String, dynamic>{});
    if (job.id.isEmpty) {
      throw const MobileSessionException('تعذر بدء الاستخراج. حاول مرة أخرى.');
    }
    // Written down under the captured owner the moment the job exists, so
    // it outlives the app even if the screen's own save never runs.
    await jobStore.save(
      memberId: owner,
      jobId: job.id,
      fileName: fileName,
      extractionMode: extractionMode,
      idempotencyKey: idempotencyKey,
    );
    await jobStore.bindAttemptJob(
        memberId: owner, idempotencyKey: idempotencyKey, jobId: job.id);
    // The id is handed back before anything else can go wrong, so the screen can
    // write it down: from here the job exists on the worker and outlives the app.
    // But not across an account switch during the saves above: the screen
    // would write this job down under whoever holds the phone now.
    _ensureSameOwner(owner);
    onCreated?.call(job);
    onJob(job);
    return watch(job: job, onJob: onJob);
  }

  /// Follows a job that already exists until it ends, then answers what it read.
  ///
  /// Shared by a fresh extraction and a resumed one, so a job picked back up
  /// after the app was closed takes exactly the path a watched one takes. When
  /// the watch budget runs out the job is not thrown away: [ExtractionStillRunning]
  /// carries its id, and the screen keeps it for next time.
  ///
  /// One transient poll failure (a dropped connection, a 5xx, a truncated
  /// reply) does not kill the watch: it backs off and polls again until the
  /// budget ends. Only a terminal refusal — the session, the job gone, the
  /// account switched — stops it early.
  Future<ExtractionJob> watch({
    required ExtractionJob job,
    required void Function(ExtractionJob job) onJob,
    Duration budget = const Duration(minutes: 6),
  }) {
    return _joinInFlight('watch|$memberId|${job.id}',
        () => _watchOnce(job: job, onJob: onJob, budget: budget));
  }

  Future<ExtractionJob> _watchOnce({
    required ExtractionJob job,
    required void Function(ExtractionJob job) onJob,
    required Duration budget,
  }) async {
    _ensureWorkerConfigured();
    final owner = memberId;
    var token = await sessionToken();
    _ensureSameOwner(owner);
    var current = job;
    var refreshedToken = false;
    // A zero/negative interval would poll in a tight loop against the
    // worker for the whole budget.
    final baseInterval = pollInterval <= Duration.zero
        ? const Duration(seconds: 3)
        : pollInterval;
    var backoff = baseInterval;
    final deadline = DateTime.now().add(budget);
    while (!current.isComplete && !current.isFailed) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        throw ExtractionStillRunning(
            jobId: current.id, fileName: current.fileName);
      }
      await Future<void>.delayed(backoff < remaining ? backoff : remaining);
      _ensureSameOwner(owner);
      try {
        current = await fetchJob(current.id, token: token);
      } on MobileSessionException catch (error) {
        // A token that aged out mid-watch is refreshed once, for the same
        // owner, before the watch gives up on the session.
        if (error.code == 'http_401' && !refreshedToken) {
          refreshedToken = true;
          _ensureSameOwner(owner);
          token = await sessionToken(forceRefresh: true);
          _ensureSameOwner(owner);
          continue;
        }
        if (!error.transient) rethrow;
        // Transient: the job is still running on the worker whether or
        // not this poll landed. Back off and ask again; the budget, not
        // one bad poll, decides when the phone stops watching.
        final doubled = backoff * 2;
        const cap = Duration(seconds: 30);
        backoff = doubled > cap ? cap : doubled;
        if (!DateTime.now().isBefore(deadline)) {
          throw ExtractionStillRunning(
              jobId: current.id, fileName: current.fileName);
        }
        continue;
      }
      backoff = baseInterval;
      // The fetch ran on the captured owner's token; if the account
      // switched while it was in flight, its questions must not be
      // handed to the screen the new holder is looking at.
      _ensureSameOwner(owner);
      onJob(current);
    }
    _ensureSameOwner(owner);
    // Terminal either way: retire the attempt so deliberately running the
    // same file again is a new job. A still-running job keeps its attempt.
    await jobStore.clearAttempt(owner, jobId: current.id);
    // The clear awaited storage; an account switch inside it must
    // not let the old owner's questions land on the new holder.
    _ensureSameOwner(owner);
    if (current.isFailed) {
      // The worker's own words, filtered: a code like PDF_TEXT_LAYER_REJECTED
      // reached the screen as-is before this, and a member should never see our
      // vocabulary. An empty error keeps the plain extraction line.
      final reported = (current.error ?? '').trim();
      throw MobileSessionException(reported.isEmpty
          ? 'تعذر استخراج الأسئلة من الملف. جرّب ملفًا آخر.'
          : memberFacingExtractionError(reported));
    }
    if (current.questions.isEmpty) {
      throw const MobileSessionException('مفيش أسئلة اتقرأت من الملف ده.');
    }
    return current;
  }

  /// One job as the worker holds it now. The read also revives an expired job
  /// and reschedules a pending one server-side, which is why resuming is a GET
  /// and not a re-upload.
  Future<ExtractionJob> fetchJob(String jobId, {String? token}) async {
    _ensureWorkerConfigured();
    final owner = memberId;
    final auth = token ?? await sessionToken();
    final polled = await _request(
      token: auth,
      method: 'GET',
      path: '/api/ai/extraction-jobs/${Uri.encodeComponent(jobId)}',
    );
    _ensureSameOwner(owner);
    final map = polled['job'] is Map
        ? Map<String, dynamic>.from(polled['job'] as Map)
        : polled;
    final job = ExtractionJob.fromMap(map);
    // A reply that names no job — or a different one — is a truncated or
    // crossed answer, not this job still running. Reading it as a pending
    // job with an empty id made the watch poll `/extraction-jobs/` until
    // its budget died and then report a still-running job with no id.
    if (job.id.isEmpty || job.id != jobId.trim()) {
      throw const MobileSessionException(
          'وصل رد غير مكتمل من خدمة الاستخراج. حاول مرة أخرى.',
          transient: true);
    }
    return job;
  }

  /// The member's unfinished jobs, newest first, as the worker reports them.
  Future<List<ExtractionJob>> listJobs() async {
    _ensureWorkerConfigured();
    final owner = memberId;
    final token = await sessionToken();
    _ensureSameOwner(owner);
    final payload = await _request(
        token: token, method: 'GET', path: '/api/ai/extraction-jobs');
    _ensureSameOwner(owner);
    final raw = payload['jobs'];
    if (raw is! List) return const <ExtractionJob>[];
    // One entry per job id, first (newest) wins: a duplicated row would
    // offer the same job twice and resume it under two list keys.
    final seen = <String>{};
    return raw
        .whereType<Map>()
        .map((item) => ExtractionJob.fromMap(Map<String, dynamic>.from(item)))
        .where((job) => job.id.isNotEmpty && seen.add(job.id))
        .toList(growable: false);
  }

  /// The signed-in member's id, so the stored job is kept per account and one
  /// member never resumes another's file.
  String get memberId {
    try {
      return firebase.FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      // Firebase is not initialised in a test, and a screen that opens without
      // one has no jobs to resume rather than an error to show.
      return '';
    }
  }

  /// The worker authenticates the member with their Firebase id token.
  Future<String> sessionToken({bool forceRefresh = false}) async {
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const MobileSessionException(
          'سجّل الدخول أولًا لاستخراج الأسئلة من ملف.');
    }
    // Cached unless a 401 proved it stale: forcing a refresh on
    // every fetch added a network round-trip (and an offline
    // failure mode) to reads a still-valid token already covers.
    final token = await user.getIdToken(forceRefresh);
    if (token == null || token.isEmpty) {
      throw const MobileSessionException(
          'تعذر تأمين جلسة الاستخراج. سجّل الدخول مرة أخرى.');
    }
    return token;
  }

  /// Uploads the bytes in chunks so the screen can show real progress instead
  /// of a spinner that lies about a 10 MB upload on a phone connection.
  ///
  /// Every step is bounded by what is left of [uploadDeadline], not by its
  /// own fresh timeout: a connection that dribbles one chunk per timeout
  /// window used to hold the upload open indefinitely.
  Future<void> _putBytes({
    required String signedUrl,
    required Uint8List bytes,
    required String mimeType,
    required void Function(double fraction) onProgress,
  }) async {
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 10));
    final deadline = DateTime.now().add(uploadDeadline);
    Duration remaining() {
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        throw const MobileSessionException(
            'رفع الملف اتأخر. جرّب اتصالًا أفضل.',
            transient: true);
      }
      return left;
    }

    Duration bounded(Duration wanted) {
      final left = remaining();
      return wanted < left ? wanted : left;
    }

    try {
      final request = await client
          .putUrl(Uri.parse(signedUrl))
          .timeout(bounded(const Duration(seconds: 15)));
      request.headers
        ..set(HttpHeaders.contentTypeHeader, mimeType)
        ..set('x-upsert', 'false');
      request.contentLength = bytes.length;
      const chunkSize = 64 * 1024;
      var sent = 0;
      while (sent < bytes.length) {
        final end = math.min(sent + chunkSize, bytes.length);
        request.add(bytes.sublist(sent, end));
        sent = end;
        onProgress(sent / bytes.length);
        // A flush failure is the upload failing; swallowing it only moved
        // the failure to close(), after progress claimed the bytes went up.
        await request.flush().timeout(remaining());
      }
      final response =
          await request.close().timeout(bounded(const Duration(seconds: 120)));
      // The body says nothing the status does not; read a bounded
      // slice and stop instead of draining whatever a malformed
      // reply streams until the deadline.
      var drained = 0;
      await for (final chunk in response.timeout(remaining())) {
        drained += chunk.length;
        if (drained > 256 * 1024) break;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw MobileSessionException(
          'تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.',
          transient: response.statusCode == 429 || response.statusCode >= 500,
          code: 'http_${response.statusCode}',
        );
      }
      onProgress(1);
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException('رفع الملف اتأخر. جرّب اتصالًا أفضل.',
          transient: true);
    } on SocketException {
      throw const MobileSessionException(
          'تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.',
          transient: true);
    } on HttpException {
      throw const MobileSessionException(
          'تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.',
          transient: true);
    } on FormatException {
      // A malformed signed URL is ours to report plainly, never as the
      // raw parse error with the URL inside it.
      throw const MobileSessionException(
          'تعذر تجهيز رفع الملف. حاول مرة أخرى.');
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _request({
    required String token,
    required String method,
    required String path,
    Map<String, dynamic>? body,
  }) async {
    _ensureWorkerConfigured();
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 10));
    try {
      final endpoint =
          Uri.parse('${_workerUrl.replaceFirst(RegExp(r'/+$'), '')}$path');
      final request = method == 'GET'
          ? await client.getUrl(endpoint).timeout(const Duration(seconds: 10))
          : await client.postUrl(endpoint).timeout(const Duration(seconds: 10));
      await attachWorkerDeviceHeaders(request.headers);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.acceptHeader, 'application/json');
      if (method != 'GET') {
        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        request.add(utf8.encode(jsonEncode(body ?? const <String, dynamic>{})));
      }
      final response =
          await request.close().timeout(const Duration(seconds: 60));
      final raw = await readBoundedWorkerBody(response)
          .timeout(const Duration(seconds: 30));
      // A non-JSON body (a proxy error page, a truncated reply) is a
      // refusal or a stumble to translate, never a raw FormatException
      // with the body quoted back to the member.
      Object? decoded;
      var decodedOk = true;
      if (raw.trim().isNotEmpty) {
        try {
          decoded = jsonDecode(raw);
        } on FormatException {
          decodedOk = false;
        }
      }
      final map = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      final transient =
          response.statusCode == 429 || response.statusCode >= 500;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401) {
          throw const MobileSessionException(
              'انتهت الجلسة. سجّل الدخول مرة أخرى.',
              code: 'http_401');
        }
        if (response.statusCode == 413) {
          throw const MobileSessionException(
              'حجم الملف لازم يكون أقل من 12 ميجابايت.',
              code: 'http_413');
        }
        // Reads `code` as well as `error`, so a plan refusal reads as the
        // upsell the other AI routes show instead of a generic failure.
        // A non-JSON body reads as an empty one: status alone decides.
        throw MobileSessionException(
          extractionRefusalMessage(status: response.statusCode, body: map),
          transient: transient,
          code: 'http_${response.statusCode}',
        );
      }
      if (!decodedOk) {
        throw const MobileSessionException(
            'وصل رد غير مكتمل من خدمة الاستخراج. حاول مرة أخرى.',
            transient: true);
      }
      return map;
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException(
          'خدمة الاستخراج اتأخرت. حاول مرة أخرى.',
          transient: true);
    } on SocketException {
      throw const MobileSessionException(
          'تعذر الوصول لخدمة الاستخراج. اتأكد من الاتصال.',
          transient: true);
    } on HttpException {
      throw const MobileSessionException(
          'تعذر الوصول لخدمة الاستخراج. اتأكد من الاتصال.',
          transient: true);
    } on FormatException {
      throw const MobileSessionException(
          'وصل رد غير مكتمل من خدمة الاستخراج. حاول مرة أخرى.',
          transient: true);
    } finally {
      client.close(force: true);
    }
  }

  static String _newIdempotencyKey() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return 'ext-${bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}';
  }
}
