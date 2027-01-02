// The create-round fixes on the extraction service: a retry reuses its
// idempotency key, one transient poll does not kill the watch, the worker
// URL guard covers every door, a non-JSON body never leaks a raw
// FormatException, an account switch stops the work, and the upload has
// a total deadline.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

QuizSpaceRepository _repo() => QuizSpaceRepository(
      supabaseUrl: 'https://offline.invalid',
      supabaseAnonKey: 'offline',
    );

ExtractionJob _job(String status) => ExtractionJob(
      id: 'job-1',
      status: status,
      progress: status == 'complete' ? 100 : 20,
      message: null,
      error: null,
      title: 'اختبار',
      questions: status == 'complete'
          ? const [
              {'text': 'س؟', 'options': ['أ', 'ب'], 'correctIndex': 0}
            ]
          : const [],
      fileName: 'ورقة.pdf',
    );

/// A service whose polls are scripted, so the watch can be driven without
/// a network.
class _ScriptedPolls extends ExtractionService {
  _ScriptedPolls(this.script)
      : super(
          repository: _repo(),
          workerUrl: 'https://worker.invalid',
          pollInterval: Duration.zero,
        );

  final List<Object> script;
  int polls = 0;

  @override
  String get memberId => 'member-a';

  @override
  Future<String> sessionToken({bool forceRefresh = false}) async => 'token';

  @override
  Future<ExtractionJob> fetchJob(String jobId, {String? token}) async {
    final next = script[polls++];
    if (next is Exception) throw next;
    return next as ExtractionJob;
  }
}

/// No worker configured, and a session that must never be asked: the
/// guard fires before either.
class _Unconfigured extends ExtractionService {
  _Unconfigured() : super(repository: _repo(), workerUrl: '');

  @override
  String get memberId => 'member-a';

  @override
  Future<String> sessionToken({bool forceRefresh = false}) async =>
      throw StateError('session asked before the worker guard');
}

class _UploadRepository extends QuizSpaceRepository {
  _UploadRepository(this.signedUrl, {this.onRequest})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final String signedUrl;
  final void Function()? onRequest;

  @override
  Future<Map<String, dynamic>> requestExtractionUpload({
    required String fileName,
    required String mimeType,
    required int byteSize,
  }) async {
    onRequest?.call();
    return {'signed_url': signedUrl, 'path': 'member-a/1/$fileName'};
  }
}

class _LocalService extends ExtractionService {
  _LocalService({
    required super.repository,
    required String workerUrl,
    super.uploadDeadline,
  }) : super(workerUrl: workerUrl, pollInterval: Duration.zero);

  String owner = 'member-a';

  @override
  String get memberId => owner;

  @override
  Future<String> sessionToken({bool forceRefresh = false}) async => 'token';
}

/// flutter_test swaps in a mock HttpClient that answers 400 to everything;
/// the local-worker tests need the real one.
class _RealHttpOverrides extends HttpOverrides {
  // The override is the point: installing this replaces flutter_test's
  // mock, and super is the real client factory.
  @override
  // ignore: unnecessary_overrides
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('one transient poll error does not kill the watch', () async {
    final service = _ScriptedPolls([
      const MobileSessionException('تعذر الوصول', transient: true),
      const MobileSessionException('الخدمة اتأخرت', transient: true),
      _job('complete'),
    ]);
    final job = await service.watch(job: _job('processing'), onJob: (_) {});
    expect(job.isComplete, isTrue);
    expect(service.polls, 3);
  });

  test('a terminal poll error stops the watch at once', () async {
    final service = _ScriptedPolls([
      const MobileSessionException('انتهت الجلسة', code: 'http_404'),
      _job('complete'),
    ]);
    await expectLater(
      service.watch(job: _job('processing'), onJob: (_) {}),
      throwsA(isA<MobileSessionException>()),
    );
    expect(service.polls, 1);
  });

  test('watch, fetchJob and listJobs all guard the worker URL', () async {
    final service = _Unconfigured();
    for (final call in <Future<Object?> Function()>[
      () => service.watch(job: _job('processing'), onJob: (_) {}),
      () => service.fetchJob('job-1'),
      () => service.listJobs(),
    ]) {
      await expectLater(
        call(),
        throwsA(isA<MobileSessionException>().having(
            (error) => error.message, 'message', contains('غير مضبوطة'))),
      );
    }
  });

  group('against a local worker', () {
    late HttpServer server;
    late String base;
    final createKeys = <String>[];
    var puts = 0;
    var createStatus = 202;
    var createBody = '';
    var putDelay = Duration.zero;
    Completer<void>? putGate;

    setUp(() async {
      HttpOverrides.global = _RealHttpOverrides();
      createKeys.clear();
      puts = 0;
      createStatus = 202;
      putDelay = Duration.zero;
      putGate = null;
      createBody = jsonEncode({
        'job': {
          'id': 'job-1',
          'status': 'complete',
          'progressPercentage': 100,
          'sourceFileName': 'ورقة.pdf',
          'quiz': {
            'title': 'اختبار',
            'questions': [
              {'text': 'س؟', 'options': ['أ', 'ب'], 'correctIndex': 0}
            ],
          },
        },
      });
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        if (request.method == 'PUT') {
          puts++;
          if (putGate != null) await putGate!.future;
          if (putDelay > Duration.zero) {
            await Future<void>.delayed(putDelay);
          }
          request.response.statusCode = 200;
        } else if (request.uri.path == '/api/ai/extraction-jobs' &&
            request.method == 'POST') {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          createKeys.add((decoded['idempotencyKey'] ?? '').toString());
          request.response.statusCode = createStatus;
          request.response.write(createBody);
        } else {
          // A proxy-style non-JSON failure for every other door.
          request.response.statusCode = 502;
          request.response.write('<html>Bad Gateway</html>');
        }
        await request.response.close();
      });
    });

    tearDown(() async {
      HttpOverrides.global = null;
      await server.close(force: true);
    });

    _LocalService service({void Function()? onUploadRequest}) =>
        _LocalService(
          repository: _UploadRepository('$base/upload',
              onRequest: onUploadRequest),
          workerUrl: base,
        );

    Future<ExtractionJob> runOnce(_LocalService svc) => svc.run(
          fileName: 'ورقة.pdf',
          bytes: Uint8List.fromList(utf8.encode('%PDF-1.4 fake')),
          onUploadProgress: (_) {},
          onJob: (_) {},
        );

    test('a retry after a non-JSON failure reuses the idempotency key',
        () async {
      createStatus = 502;
      createBody = '<html>Bad Gateway</html>';
      await expectLater(
        runOnce(service()),
        throwsA(isA<MobileSessionException>()
            .having((error) => error.transient, 'transient', isTrue)
            .having((error) => error.message, 'message',
                isNot(contains('FormatException')))),
      );
      createStatus = 202;
      createBody = jsonEncode({
        'job': {
          'id': 'job-1',
          'status': 'complete',
          'progressPercentage': 100,
          'quiz': {
            'title': 'اختبار',
            'questions': [
              {'text': 'س؟', 'options': ['أ', 'ب'], 'correctIndex': 0}
            ],
          },
        },
      });
      final job = await runOnce(service());
      expect(job.isComplete, isTrue);
      expect(createKeys, hasLength(2));
      expect(createKeys[1], createKeys[0],
          reason: 'the retry minted a fresh key: duplicate job, quota burn');
      expect(createKeys[0], isNotEmpty);
    });

    test('a second run of the same file joins the one in flight', () async {
      putGate = Completer<void>();
      final svc = service();
      final first = runOnce(svc);
      final second = runOnce(svc);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      putGate!.complete();
      final results = await Future.wait([first, second]);
      expect(results[0].id, results[1].id);
      expect(puts, 1, reason: 'the file was uploaded twice');
      expect(createKeys, hasLength(1),
          reason: 'two jobs were created for one file');
    });

    test('an account switch mid-run creates no job', () async {
      late _LocalService svc;
      svc = service(onUploadRequest: () => svc.owner = 'member-b');
      await expectLater(
        runOnce(svc),
        throwsA(isA<MobileSessionException>().having(
            (error) => error.message, 'message', contains('الحساب اتغير'))),
      );
      expect(createKeys, isEmpty,
          reason: 'a job was created under the switched account');
    });

    test('a non-JSON poll body is a transient Arabic error, not raw',
        () async {
      final svc = service();
      await expectLater(
        svc.fetchJob('job-1', token: 'token'),
        throwsA(isA<MobileSessionException>()
            .having((error) => error.transient, 'transient', isTrue)
            .having((error) => error.message, 'message',
                isNot(contains('<html>')))),
      );
    });

    test('the upload has a total deadline', () async {
      putDelay = const Duration(seconds: 3);
      final svc = _LocalService(
        repository: _UploadRepository('$base/upload'),
        workerUrl: base,
        uploadDeadline: const Duration(milliseconds: 300),
      );
      await expectLater(
        runOnce(svc),
        throwsA(isA<MobileSessionException>().having(
            (error) => error.message, 'message', contains('اتأخر'))),
      );
    });
  });
}
