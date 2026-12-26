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
  });

  final String id;
  final String status;
  final int progress;
  final String? message;
  final String? error;
  final String? title;
  final List<Map<String, dynamic>> questions;

  bool get isComplete => status == 'complete';
  bool get isFailed => status == 'error' || status == 'cancelled';

  factory ExtractionJob.fromMap(Map<String, dynamic> map) {
    final quiz = map['quiz'];
    final quizMap = quiz is Map ? Map<String, dynamic>.from(quiz) : const <String, dynamic>{};
    final rawQuestions = quizMap['questions'];
    return ExtractionJob(
      id: (map['id'] ?? '').toString(),
      status: (map['status'] ?? 'pending').toString(),
      progress: map['progressPercentage'] is num ? (map['progressPercentage'] as num).round() : 0,
      message: map['progressMessage']?.toString(),
      error: map['errorMessage']?.toString(),
      title: quizMap['title']?.toString(),
      questions: rawQuestions is List
          ? rawQuestions.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList(growable: false)
          : const <Map<String, dynamic>>[],
    );
  }
}

/// File to quiz extraction on the phone.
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
  static const maxBytes = 12 * 1024 * 1024;

  /// The web's accepted document types, in the order its picker offers them.
  static const mimeTypes = <String, String>{
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'txt': 'text/plain',
    'md': 'text/markdown',
  };

  static List<String> get allowedExtensions => mimeTypes.keys.toList(growable: false);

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
    String extractionMode = 'literal',
  }) async {
    AppIntegrityGuard.ensureGenuine();
    if (bytes.isEmpty) throw const MobileSessionException('الملف فاضي. اختر ملفًا فيه أسئلة.');
    if (bytes.length > maxBytes) throw const MobileSessionException('حجم الملف لازم يكون أقل من 12 ميجابايت.');
    final mimeType = mimeFor(fileName);
    if (mimeType == null) throw const MobileSessionException('الملفات المدعومة: PDF أو Word أو نص.');
    if (workerUrl.trim().isEmpty) throw const MobileSessionException('خدمة الاستخراج غير مضبوطة في نسخة التطبيق الحالية.');

    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) throw const MobileSessionException('سجّل الدخول أولًا لاستخراج الأسئلة من ملف.');
    final token = await user.getIdToken(true);
    if (token == null || token.isEmpty) throw const MobileSessionException('تعذر تأمين جلسة الاستخراج. سجّل الدخول مرة أخرى.');

    final upload = await repository.requestExtractionUpload(
      fileName: fileName,
      mimeType: mimeType,
      byteSize: bytes.length,
    );
    final signedUrl = (upload['signed_url'] ?? '').toString();
    final storagePath = (upload['path'] ?? '').toString();
    if (signedUrl.isEmpty || storagePath.isEmpty) {
      throw const MobileSessionException('تعذر تجهيز رفع الملف. حاول مرة أخرى.');
    }

    await _putBytes(signedUrl: signedUrl, bytes: bytes, mimeType: mimeType, onProgress: onUploadProgress);

    final created = await _request(
      token: token,
      method: 'POST',
      path: '/api/ai/extraction-jobs',
      body: {
        'idempotencyKey': _newIdempotencyKey(),
        'fileStoragePath': storagePath,
        'mimeType': mimeType,
        'sourceFileName': fileName.length > 255 ? fileName.substring(0, 255) : fileName,
        'extractionMode': extractionMode,
      },
    );
    final jobMap = created['job'];
    var job = ExtractionJob.fromMap(jobMap is Map ? Map<String, dynamic>.from(jobMap) : const <String, dynamic>{});
    if (job.id.isEmpty) throw const MobileSessionException('تعذر بدء الاستخراج. حاول مرة أخرى.');
    onJob(job);

    // The worker reads the document on the server; a long PDF takes a while, so
    // the phone polls until the job ends rather than holding one request open.
    final deadline = DateTime.now().add(const Duration(minutes: 6));
    while (!job.isComplete && !job.isFailed) {
      if (DateTime.now().isAfter(deadline)) {
        throw const MobileSessionException('الاستخراج اتأخر. جرّب ملفًا أصغر أو أعد المحاولة.');
      }
      await Future<void>.delayed(const Duration(seconds: 3));
      final polled = await _request(token: token, method: 'GET', path: '/api/ai/extraction-jobs/${Uri.encodeComponent(job.id)}');
      final next = polled['job'] is Map ? Map<String, dynamic>.from(polled['job'] as Map) : polled;
      job = ExtractionJob.fromMap(next);
      onJob(job);
    }
    if (job.isFailed) {
      // The worker's own words, filtered: a code like PDF_TEXT_LAYER_REJECTED
      // reached the screen as-is before this, and a member should never see our
      // vocabulary. An empty error keeps the plain extraction line.
      final reported = (job.error ?? '').trim();
      throw MobileSessionException(reported.isEmpty
          ? 'تعذر استخراج الأسئلة من الملف. جرّب ملفًا آخر.'
          : memberFacingExtractionError(reported));
    }
    if (job.questions.isEmpty) throw const MobileSessionException('مفيش أسئلة اتقرأت من الملف ده.');
    return job;
  }

  /// Uploads the bytes in chunks so the screen can show real progress instead
  /// of a spinner that lies about a 10 MB upload on a phone connection.
  Future<void> _putBytes({
    required String signedUrl,
    required Uint8List bytes,
    required String mimeType,
    required void Function(double fraction) onProgress,
  }) async {
    final client = createPinnedHttpClient(connectionTimeout: const Duration(seconds: 10));
    try {
      final request = await client.putUrl(Uri.parse(signedUrl)).timeout(const Duration(seconds: 15));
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
      final response = await request.close().timeout(const Duration(seconds: 120));
      await response.drain<void>();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const MobileSessionException('تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.');
      }
      onProgress(1);
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException('رفع الملف اتأخر. جرّب اتصالًا أفضل.');
    } on SocketException {
      throw const MobileSessionException('تعذر رفع الملف. اتأكد من الاتصال وحاول مرة أخرى.');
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
    final client = createPinnedHttpClient(connectionTimeout: const Duration(seconds: 10));
    try {
      final endpoint = Uri.parse('${workerUrl.replaceFirst(RegExp(r'/+$'), '')}$path');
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
      final response = await request.close().timeout(const Duration(seconds: 60));
      final raw = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
      final decoded = raw.trim().isEmpty ? null : jsonDecode(raw);
      final map = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = (map['error'] ?? '').toString().trim();
        if (response.statusCode == 401) throw const MobileSessionException('انتهت الجلسة. سجّل الدخول مرة أخرى.');
        if (response.statusCode == 413) throw const MobileSessionException('حجم الملف لازم يكون أقل من 12 ميجابايت.');
        throw MobileSessionException(message.isEmpty ? 'خدمة الاستخراج غير متاحة الآن. حاول مرة أخرى.' : message);
      }
      return map;
    } on MobileSessionException {
      rethrow;
    } on TimeoutException {
      throw const MobileSessionException('خدمة الاستخراج اتأخرت. حاول مرة أخرى.');
    } on SocketException {
      throw const MobileSessionException('تعذر الوصول لخدمة الاستخراج. اتأكد من الاتصال.');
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
