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

  factory ExtractionJob.fromMap(Map<String, dynamic> map) {
    final quiz = map['quiz'];
    final quizMap = quiz is Map
        ? Map<String, dynamic>.from(quiz)
        : const <String, dynamic>{};
    final rawQuestions = quizMap['questions'];
    return ExtractionJob(
      id: (map['id'] ?? '').toString(),
      status: (map['status'] ?? 'pending').toString(),
      progress: map['progressPercentage'] is num
          ? (map['progressPercentage'] as num).round()
          : 0,
      message: map['progressMessage']?.toString(),
      error: map['errorMessage']?.toString(),
      title: quizMap['title']?.toString(),
      fileName: map['sourceFileName']?.toString() ?? '',
      createdAt: DateTime.tryParse((map['createdAt'] ?? '').toString()),
      extractionMode: (map['extractionMode'] ?? '').toString() == 'generate'
          ? 'generate'
          : 'literal',
      warnings: (map['warnings'] is List)
          ? (map['warnings'] as List)
              .map((item) => item.toString())
              .where((item) => item.trim().isNotEmpty)
              .toList(growable: false)
          : const <String>[],
      questions: rawQuestions is List
          ? rawQuestions
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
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
  ExtractionService({required this.repository});

  final QuizSpaceRepository repository;

  static const workerUrl = String.fromEnvironment('AI_WORKER_URL');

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
      'sourceFileName':
          fileName.length > 255 ? fileName.substring(0, 255) : fileName,
      'extractionMode': mode,
      if (mode == 'generate' && requestedQuestionCount > 0)
        'requestedQuestionCount': requestedQuestionCount.clamp(1, 500),
    };
  }

  static String? mimeFor(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return null;
    return mimeTypes[fileName.substring(dot + 1).toLowerCase()];
  }

  /// Picks nothing itself: the screen chooses the file, this runs the upload,
  /// the job and the polling, and reports progress as it goes.
  Future<ExtractionJob> run({
    required String fileName,
    required Uint8List bytes,
    required void Function(double fraction) onUploadProgress,
    required void Function(ExtractionJob job) onJob,
    void Function(ExtractionJob job)? onCreated,
    String extractionMode = 'literal',
    int requestedQuestionCount = 0,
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
    if (workerUrl.trim().isEmpty) {
      throw const MobileSessionException(
          'خدمة الاستخراج غير مضبوطة في نسخة التطبيق الحالية.');
    }

    final token = await sessionToken();

    final upload = await repository.requestExtractionUpload(
      fileName: fileName,
      mimeType: mimeType,
      byteSize: bytes.length,
    );
    final signedUrl = (upload['signed_url'] ?? '').toString();
    final storagePath = (upload['path'] ?? '').toString();
    if (signedUrl.isEmpty || storagePath.isEmpty) {
      throw const MobileSessionException(
          'تعذر تجهيز رفع الملف. حاول مرة أخرى.');
    }

    await _putBytes(
        signedUrl: signedUrl,
        bytes: bytes,
        mimeType: mimeType,
        onProgress: onUploadProgress);

    final created = await _request(
      token: token,
      method: 'POST',
      path: '/api/ai/extraction-jobs',
      body: jobRequestBody(
        idempotencyKey: _newIdempotencyKey(),
        storagePath: storagePath,
        mimeType: mimeType,
        fileName: fileName,
        extractionMode: extractionMode,
        requestedQuestionCount: requestedQuestionCount,
      ),
    );
    final jobMap = created['job'];
    final job = ExtractionJob.fromMap(jobMap is Map
        ? Map<String, dynamic>.from(jobMap)
        : const <String, dynamic>{});
    if (job.id.isEmpty) {
      throw const MobileSessionException('تعذر بدء الاستخراج. حاول مرة أخرى.');
    }
    // The id is handed back before anything else can go wrong, so the screen can
    // write it down: from here the job exists on the worker and outlives the app.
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
  Future<ExtractionJob> watch({
    required ExtractionJob job,
    required void Function(ExtractionJob job) onJob,
    Duration budget = const Duration(minutes: 6),
  }) async {
    final token = await sessionToken();
    var current = job;
    final deadline = DateTime.now().add(budget);
    while (!current.isComplete && !current.isFailed) {
      if (DateTime.now().isAfter(deadline)) {
        throw ExtractionStillRunning(
            jobId: current.id, fileName: current.fileName);
      }
      await Future<void>.delayed(const Duration(seconds: 3));
      current = await fetchJob(current.id, token: token);
      onJob(current);
    }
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
    final auth = token ?? await sessionToken();
    final polled = await _request(
      token: auth,
      method: 'GET',
      path: '/api/ai/extraction-jobs/${Uri.encodeComponent(jobId)}',
    );
    final map = polled['job'] is Map
        ? Map<String, dynamic>.from(polled['job'] as Map)
        : polled;
    return ExtractionJob.fromMap(map);
  }

  /// The member's unfinished jobs, newest first, as the worker reports them.
  Future<List<ExtractionJob>> listJobs() async {
    final token = await sessionToken();
    final payload = await _request(
        token: token, method: 'GET', path: '/api/ai/extraction-jobs');
    final raw = payload['jobs'];
    if (raw is! List) return const <ExtractionJob>[];
    return raw
        .whereType<Map>()
        .map((item) => ExtractionJob.fromMap(Map<String, dynamic>.from(item)))
        .where((job) => job.id.isNotEmpty)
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
  Future<String> sessionToken() async {
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const MobileSessionException(
          'سجّل الدخول أولًا لاستخراج الأسئلة من ملف.');
    }
    final token = await user.getIdToken(true);
    if (token == null || token.isEmpty) {
      throw const MobileSessionException(
          'تعذر تأمين جلسة الاستخراج. سجّل الدخول مرة أخرى.');
    }
    return token;
  }

  /// Uploads the bytes in chunks so the screen can show real progress instead
  /// of a spinner that lies about a 10 MB upload on a phone connection.
  Future<void> _putBytes({
    required String signedUrl,
    required Uint8List bytes,
    required String mimeType,
    required void Function(double fraction) onProgress,
  }) async {
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 10));
    try {
      final request = await client
          .putUrl(Uri.parse(signedUrl))
          .timeout(const Duration(seconds: 15));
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
        await request.flush().catchError((Object _) {});
      }
      final response =
          await request.close().timeout(const Duration(seconds: 120));
      await response.drain<void>();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const MobileSessionException(
            'تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.');
      }
      onProgress(1);
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException('رفع الملف اتأخر. جرّب اتصالًا أفضل.');
    } on SocketException {
      throw const MobileSessionException(
          'تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.');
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
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 10));
    try {
      final endpoint =
          Uri.parse('${workerUrl.replaceFirst(RegExp(r'/+$'), '')}$path');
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
      final raw = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 10));
      final decoded = raw.trim().isEmpty ? null : jsonDecode(raw);
      final map = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401) {
          throw const MobileSessionException(
              'انتهت الجلسة. سجّل الدخول مرة أخرى.');
        }
        if (response.statusCode == 413) {
          throw const MobileSessionException(
              'حجم الملف لازم يكون أقل من 12 ميجابايت.');
        }
        // Reads `code` as well as `error`, so a plan refusal reads as the
        // upsell the other AI routes show instead of a generic failure.
        throw MobileSessionException(
            extractionRefusalMessage(status: response.statusCode, body: map));
      }
      return map;
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException(
          'خدمة الاستخراج اتأخرت. حاول مرة أخرى.');
    } on SocketException {
      throw const MobileSessionException(
          'تعذر الوصول لخدمة الاستخراج. اتأكد من الاتصال.');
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
