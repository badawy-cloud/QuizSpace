// «مذاكرتي» subjects: the v3 payload parses into مادة → محاضرات/سكاشن
// with per-material explanations/quizzes, completion ticks queue
// offline and reconcile server-wins, plan-cap refusals word the
// upgrade message, and the section/detail render the structure.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';
import 'package:quizspace_mobile/screens/study_subject_detail_screen.dart';
import 'package:quizspace_mobile/screens/study_subjects_section.dart';
import 'package:quizspace_mobile/services/connectivity_service.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/services/study_subjects_controller.dart';
import 'package:quizspace_mobile/services/study_subjects_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _subjectId = '11111111-1111-4111-8111-111111111111';
const _lectureId = '22222222-2222-4222-8222-222222222222';
const _sectionId = '33333333-3333-4333-8333-333333333333';

Map<String, dynamic> _payload({
  bool lectureCompleted = true,
  String? lectureCompletedAt,
}) =>
    {
      'month': '2027-01',
      'rank': 1,
      'tier': 'free',
      'limits': {
        'tier': 'free',
        'subjects_per_month': 3,
        'materials_per_subject': 10,
        'explanations_per_subject': 20,
        'retention_days': 7,
        'cosmo_per_day': 10,
        'files_per_day': 3,
        'images_per_day': 5,
      },
      'retention_days': 7,
      'usage': {'subjects': 1, 'materials': 2, 'explanations': 1},
      'month_focus': {'focus': 'أخلّص التشريح', 'goal_quizzes': null},
      'subjects': [
        {
          'id': _subjectId,
          'name': 'تشريح',
          'target_month': '2027-01',
          'exam_date': null,
          'color_key': 'turquoise',
          'icon_key': 'book',
          'sort_order': 0,
          'archived': false,
          'progress': {
            'materials_total': 2,
            'materials_completed': lectureCompleted ? 1 : 0,
            'percent': lectureCompleted ? 50 : 0,
          },
        },
      ],
      'materials': [
        {
          'id': _lectureId,
          'subject_id': _subjectId,
          'material_type': 'lecture',
          'kind': 'note',
          'title': 'المحاضرة 1 — العظام',
          'source_ref': null,
          'note': 'ركز على الجمجمة',
          'completed': lectureCompleted,
          'completed_at': lectureCompletedAt,
          'created_at': '2027-01-01T08:00:00Z',
          'explanations': [
            {
              'id': 'exp-1',
              'subject_id': _subjectId,
              'material_id': _lectureId,
              'title': 'شرح المحاضرة 1',
              'body_md': 'العظام بتتقسم…',
              'source_kind': 'cosmo',
              'created_at': '2027-01-01T09:00:00Z',
            },
          ],
          'quizzes': [
            {'quiz_id': 'quiz-1', 'title': 'اختبار العظام', 'is_own': true},
          ],
        },
        {
          'id': _sectionId,
          'subject_id': _subjectId,
          'material_type': 'section',
          'kind': 'link',
          'title': 'سكشن 1 — عملي',
          'source_ref': 'https://example.com/lab',
          'note': null,
          'completed': false,
          'completed_at': null,
          'created_at': '2027-01-01T10:00:00Z',
          'explanations': [],
          'quizzes': [],
        },
      ],
      'explanations': [],
    };

class _FakeRepo extends QuizSpaceRepository {
  _FakeRepo()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  Map<String, dynamic> payload = _payload();
  Object? loadError;
  Object? toggleError;
  final List<({String materialId, bool completed})> toggles = [];
  final List<Map<String, Object?>> explanationsAdded = [];
  final List<({String materialId, String quizId})> links = [];
  String? addedSubjectName;
  Object? upsertError;
  final List<String> fileCalls = [];
  Object? uploadError;

  @override
  Future<({StudyHubData data, Map<String, dynamic> payload})> loadStudyHub({
    String? month,
  }) async {
    if (loadError != null) throw loadError!;
    return (data: StudyHubData.fromPayload(payload), payload: payload);
  }

  @override
  Future<void> setStudyMaterialCompleted({
    required String materialId,
    required bool completed,
  }) async {
    if (toggleError != null) throw toggleError!;
    toggles.add((materialId: materialId, completed: completed));
  }

  @override
  Future<void> upsertStudySubject({
    String? subjectId,
    required String name,
    required String targetMonth,
    String? examDate,
    String colorKey = 'turquoise',
    String iconKey = 'book',
    int sortOrder = 0,
    bool archived = false,
  }) async {
    if (upsertError != null) throw upsertError!;
    addedSubjectName = name;
  }

  @override
  Future<void> addStudyExplanation({
    required String subjectId,
    String? materialId,
    required String title,
    required String bodyMd,
    String sourceKind = 'cosmo',
  }) async {
    explanationsAdded.add({
      'subject_id': subjectId,
      'material_id': materialId,
      'title': title,
      'body_md': bodyMd,
    });
  }

  @override
  Future<StudyFileReservation> reserveStudyFile({
    required String subjectId,
    required StudyMaterialType materialType,
    required String title,
    String? note,
    required String fileName,
    required String mimeType,
    required int sizeBytes,
    String? materialId,
  }) async {
    fileCalls.add('reserve:$fileName:$sizeBytes:${materialId ?? 'new'}');
    return const StudyFileReservation(
        materialId: _lectureId, uploadUrl: 'https://upload.invalid/x');
  }

  @override
  Future<void> uploadStudyFileBytes({
    required String uploadUrl,
    required List<int> bytes,
    required String mimeType,
    required void Function(double fraction) onProgress,
  }) async {
    fileCalls.add('put:${bytes.length}');
    onProgress(0.5);
    if (uploadError != null) throw uploadError!;
    onProgress(1);
  }

  @override
  Future<void> finalizeStudyFile(String materialId) async =>
      fileCalls.add('finalize:$materialId');

  @override
  Future<void> cancelStudyFile(String materialId) async =>
      fileCalls.add('cancel:$materialId');

  @override
  Future<StudyFileDownloadInfo> studyFileDownloadUrl(String materialId) async {
    fileCalls.add('download-url:$materialId');
    return const StudyFileDownloadInfo(
        url: 'https://download.invalid/x',
        fileName: 'anatomy.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 4);
  }

  @override
  Future<({StudyFileDownloadInfo info, List<int> bytes})>
      downloadStudyFileBytes(String materialId) async {
    fileCalls.add('download-bytes:$materialId');
    return (
      info: const StudyFileDownloadInfo(
          url: 'https://download.invalid/x',
          fileName: 'anatomy.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 4),
      bytes: const [37, 80, 68, 70],
    );
  }

  @override
  Future<void> linkStudyMaterialQuiz({
    required String materialId,
    required String quizId,
  }) async {
    links.add((materialId: materialId, quizId: quizId));
  }
}

class _FakeCosmo extends CosmoAnswerer {
  String? lastPrompt;
  List<CosmoAttachment> lastAttachments = const [];
  final List<String> explainCalls = [];
  final List<String> retryCalls = [];
  void Function(String materialId)? onExplain;
  void Function(String explanationId)? onRetry;

  @override
  Future<StudyExplainRequestResult> explainStudyMaterial(
      String materialId) async {
    explainCalls.add(materialId);
    onExplain?.call(materialId);
    return const StudyExplainRequestResult(explanationId: 'exp-pending');
  }

  @override
  Future<StudyExplainRequestResult> retryStudyExplanation(
      String explanationId) async {
    retryCalls.add(explanationId);
    onRetry?.call(explanationId);
    return StudyExplainRequestResult(explanationId: explanationId);
  }

  @override
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async {
    lastPrompt = prompt;
    lastAttachments = attachments;
    return 'شرح العظام بالمصري: الفكرة الأساسية…';
  }
}

StudySubjectsController _controller(_FakeRepo repo) => StudySubjectsController(
      repository: repo,
      uid: 'uid-1',
      month: '2027-01',
      connectivity: ConnectivityService(probe: () async => true),
    );

Widget _host(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: child),
      ),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('payload parsing', () {
    test('v3 nested explanations/quizzes land on their material', () {
      final data = StudyHubData.fromPayload(_payload());
      final subject = data.subjects.single;
      expect(subject.lectures.single.title, contains('المحاضرة 1'));
      expect(subject.sections.single.title, contains('سكشن 1'));
      expect(subject.lectures.single.explanations.single.id, 'exp-1');
      expect(subject.lectures.single.quizzes.single.quizId, 'quiz-1');
      expect(subject.sections.single.explanations, isEmpty);
      expect(subject.completedCount, 1);
      expect(subject.progressPercent, 50);
      expect(data.monthFocus, 'أخلّص التشريح');
      expect(data.limits.subjectsPerMonth, 3);
    });

    test('v2 flat rows and legacy quiz materials still parse', () {
      final data = StudyHubData.fromPayload({
        'month': '2027-01',
        'limits': {'tier': 'free'},
        'subjects': [
          {'id': _subjectId, 'name': 'تشريح', 'target_month': '2027-01'},
        ],
        'materials': [
          {
            'id': _lectureId,
            'subject_id': _subjectId,
            'kind': 'quiz',
            'title': 'اختبار قديم',
            'source_ref': 'quiz-old',
          },
        ],
        'explanations': [
          {
            'id': 'exp-subject',
            'subject_id': _subjectId,
            'material_id': null,
            'title': 'شرح المادة',
            'body_md': '…',
          },
          {
            'id': 'exp-material',
            'subject_id': _subjectId,
            'material_id': _lectureId,
            'title': 'شرح العنصر',
            'body_md': '…',
          },
        ],
      });
      final subject = data.subjects.single;
      // No material_type on a v2 row reads as a lecture, not a crash.
      expect(subject.lectures.single.type, StudyMaterialType.lecture);
      expect(subject.lectures.single.quizzes.single.quizId, 'quiz-old');
      expect(subject.lectures.single.explanations.single.id, 'exp-material');
      expect(subject.subjectExplanations.single.id, 'exp-subject');
    });

    test('explanation status parses; count is completed-only', () {
      final payload = _payload();
      final lecture = (payload['materials'] as List)[0] as Map;
      lecture['explanations'] = [
        {
          'id': 'exp-done',
          'subject_id': _subjectId,
          'material_id': _lectureId,
          'title': 'شرح جاهز',
          'body_md': 'النص الكامل',
          'status': 'completed',
          'attempt_count': 1,
          'completed_at': '2027-01-01T09:00:00Z',
        },
        {
          'id': 'exp-pending',
          'subject_id': _subjectId,
          'material_id': _lectureId,
          'title': 'شرح المحاضرة 1',
          'body_md': null,
          'status': 'pending',
          'attempt_count': 1,
          'requested_at': '2027-01-01T09:05:00Z',
        },
        {
          'id': 'exp-ack',
          'subject_id': _subjectId,
          'material_id': _lectureId,
          'title': 'شرح قديم',
          'body_md': null,
          'status': 'failed',
          'error_code': 'ack_only',
          'attempt_count': 1,
          'failed_at': '2027-01-01T09:06:00Z',
        },
      ];
      final data = StudyHubData.fromPayload(payload);
      final subject = data.subjects.single;
      final exps = subject.lectures.single.explanations;
      expect(exps[0].isCompleted, isTrue);
      expect(exps[1].isPending, isTrue);
      expect(exps[1].bodyMd, '');
      expect(exps[1].requestedAt, isNotNull);
      expect(exps[2].isFailed, isTrue);
      expect(exps[2].errorCode, 'ack_only');
      expect(exps[2].failureMessage, contains('تأكيد استلام'));
      expect(subject.lectures.single.completedExplanationsCount, 1);
      expect(subject.explanationsCount, 1);
      expect(data.hasPendingExplanation, isTrue);
      // Failure copy for every server code.
      for (final code in [
        'timeout',
        'gateway_failed',
        'gateway_unavailable',
        'daily_limit',
        'file_unavailable',
        'something_new',
      ]) {
        expect(studyExplanationFailureMessage(code), isNotEmpty);
      }
      expect(
          studyExplanationFailureMessage('daily_limit'), contains('حد طلبات'));
    });

    test('pre-status payload: body reads completed, bodyless failed', () {
      final done = StudyExplanation.fromMap(
          {'id': 'a', 'subject_id': 's', 'body_md': 'شرح'});
      final empty = StudyExplanation.fromMap({'id': 'b', 'subject_id': 's'});
      expect(done.isCompleted, isTrue);
      expect(empty.isFailed, isTrue);
      expect(empty.bodyMd, '');
    });

    test('limit copy carries the exact cap and upgrade flag', () {
      const limits = StudyLimits();
      expect(studyHubErrorMessage('study_subject_limit', limits),
          contains('3 مادة'));
      expect(studyHubErrorMessage('study_material_limit', limits),
          contains('10 عنصر'));
      expect(isStudyLimitCode('study_subject_over_plan'), isTrue);
      expect(isStudyLimitCode('not_found'), isFalse);
    });
  });

  group('study file', () {
    test('file object parses; legacy name-only row stays legacy', () {
      final payload = _payload();
      final materials = payload['materials'] as List;
      (materials[0] as Map).addAll(<String, dynamic>{
        'kind': 'file',
        'source_ref': 'anatomy.pdf',
        'file': {
          'name': 'anatomy.pdf',
          'mime': 'application/pdf',
          'size': 2048,
          'ready': true,
        },
        'visible_until': '2027-01-08T00:00:00Z',
      });
      (materials[1] as Map).addAll(<String, dynamic>{
        'kind': 'file',
        'source_ref': 'old-name.pdf',
        'file': null,
      });
      final data = StudyHubData.fromPayload(payload);
      final lecture = data.subjects.single.lectures.single;
      expect(lecture.file?.name, 'anatomy.pdf');
      expect(lecture.file?.mime, 'application/pdf');
      expect(lecture.file?.size, 2048);
      expect(lecture.hasReadyFile, isTrue);
      expect(lecture.visibleUntil, isNotNull);
      expect(lecture.copyWith(clearFile: true).file, isNull);
      expect(
          lecture
              .copyWith(file: lecture.file!.copyWith(ready: false))
              .hasReadyFile,
          isFalse);
      final section = data.subjects.single.sections.single;
      expect(section.file, isNull);
      expect(section.isLegacyFile, isTrue);
    });

    test('validation: supported types, 10 MiB ceiling, Arabic errors', () {
      for (final name in [
        'a.pdf',
        'a.doc',
        'a.docx',
        'a.xls',
        'a.xlsx',
        'a.ppt',
        'a.pptx',
        'a.txt',
        'a.md',
        'a.jpg',
        'a.png',
        'a.webp',
      ]) {
        expect(CosmoAttachments.studyFileError(name, 1024), isNull,
            reason: name);
      }
      expect(
          CosmoAttachments.studyFileError('a.pdf', 10 * 1024 * 1024), isNull);
      expect(CosmoAttachments.studyFileError('a.pdf', 10 * 1024 * 1024 + 1),
          contains('10 ميجابايت'));
      expect(
          CosmoAttachments.studyFileError('a.zip', 10), contains('مش مدعوم'));
      expect(CosmoAttachments.studyFileError('a.pdf', 0), contains('فاضي'));
    });

    test('upload reserves, PUTs with progress, finalizes; failure cancels',
        () async {
      final repo = _FakeRepo();
      final controller = _controller(repo);
      await controller.start();
      final subject = controller.data!.subjects.single;
      final picked = CosmoAttachments.fromBytes('anatomy.pdf', [1, 2, 3, 4]);
      final progress = <double>[];
      final ok = await controller.uploadMaterialFile(
        subject: subject,
        type: StudyMaterialType.lecture,
        title: 'تشريح',
        picked: picked,
        bytes: const [1, 2, 3, 4],
        onProgress: progress.add,
      );
      expect(ok.error, isNull);
      expect(progress, [0.5, 1.0]);
      expect(repo.fileCalls,
          ['reserve:anatomy.pdf:4:new', 'put:4', 'finalize:$_lectureId']);

      repo.fileCalls.clear();
      repo.uploadError =
          const MobileSessionException('تعذر رفع الملف. اتأكد من الاتصال.');
      final failed = await controller.uploadMaterialFile(
        subject: subject,
        existing: subject.lectures.single,
        type: StudyMaterialType.lecture,
        title: 'تشريح',
        picked: picked,
        bytes: const [1, 2, 3, 4],
      );
      expect(failed.error, contains('تعذر رفع الملف'));
      expect(repo.fileCalls.last, 'cancel:$_lectureId');
      controller.dispose();
    });
  });

  group('offline completion queue', () {
    test('offline tick persists, then flushes on next load', () async {
      final repo = _FakeRepo();
      final controller = _controller(repo);
      await controller.start();
      final section = controller.data!.subjects.single.sections.single;

      repo.toggleError = const OfflineNetworkException('تعذر الاتصال بالخادم.');
      final result = await controller.toggleCompleted(section);
      expect(result.error, contains('مفيش اتصال'));
      expect(controller.pendingCount, 1);
      expect(controller.data!.materialById(_sectionId)!.completed, isTrue);
      final stored = await StudySubjectsStore().loadPending('uid-1');
      expect(stored[_sectionId]?.completed, isTrue);
      // Another account sees none of it.
      expect(await StudySubjectsStore().loadPending('uid-2'), isEmpty);

      repo.toggleError = null;
      await controller.refresh();
      expect(repo.toggles, [(materialId: _sectionId, completed: true)]);
      expect(controller.pendingCount, 0);
      controller.dispose();
    });

    test('server wins when it changed the material after queueing', () async {
      final repo = _FakeRepo();
      final controller = _controller(repo);
      await controller.start();
      final lecture = controller.data!.subjects.single.lectures.single;

      repo.toggleError = const OfflineNetworkException('تعذر الاتصال بالخادم.');
      // Queue «غير مكتمل» while the server still says مكتمل.
      await controller.toggleCompleted(lecture);
      expect(controller.pendingCount, 1);

      // Meanwhile the server re-completed it later than our queue time.
      repo.toggleError = null;
      repo.payload = _payload(
        lectureCompleted: true,
        lectureCompletedAt:
            DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
      );
      await controller.refresh();
      expect(repo.toggles, isEmpty);
      expect(controller.pendingCount, 0);
      expect(controller.data!.materialById(_lectureId)!.completed, isTrue);
      controller.dispose();
    });

    test('a server refusal reverts the optimistic tick', () async {
      final repo = _FakeRepo();
      final controller = _controller(repo);
      await controller.start();
      final section = controller.data!.subjects.single.sections.single;
      repo.toggleError = const MobileSessionException('مرفوض',
          code: 'study_subject_over_plan');
      final result = await controller.toggleCompleted(section);
      expect(result.upgrade, isTrue);
      expect(result.error, contains('رقّي باقتك'));
      expect(controller.pendingCount, 0);
      expect(controller.data!.materialById(_sectionId)!.completed, isFalse);
      controller.dispose();
    });

    test('cached payload opens offline, labelled as the last copy', () async {
      final repo = _FakeRepo();
      final first = _controller(repo);
      await first.start();
      first.dispose();

      repo.loadError = const OfflineNetworkException('تعذر الاتصال بالخادم.');
      final second = _controller(repo);
      await second.start();
      expect(second.fromCache, isTrue);
      expect(second.data!.subjects.single.name, 'تشريح');
      second.dispose();
    });
  });

  group('widgets', () {
    testWidgets('section shows usage, focus, subject progress', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final repo = _FakeRepo();
      final controller = _controller(repo);
      await controller.start();
      await tester.pumpWidget(_host(SingleChildScrollView(
        child: StudySubjectsSection(
          controller: controller,
          onOpenSubject: (_) {},
          onUpgrade: () {},
        ),
      )));
      await tester.pumpAndSettle();

      expect(find.text('هتذاكر إيه الشهر ده؟'), findsOneWidget);
      expect(find.textContaining('مواد الشهر 1/3'), findsOneWidget);
      expect(find.textContaining('الاحتفاظ 7 يوم'), findsOneWidget);
      expect(find.textContaining('تركيز الشهر: أخلّص التشريح'), findsOneWidget);
      expect(find.text('تشريح'), findsOneWidget);
      expect(find.textContaining('50%'), findsOneWidget);
      expect(find.textContaining('ضيف مادة (1/3)'), findsOneWidget);
      controller.dispose();
    });

    testWidgets('subject limit refusal shows the upgrade door', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final repo = _FakeRepo()
        ..upsertError =
            const MobileSessionException('حد', code: 'study_subject_limit');
      final controller = _controller(repo);
      await controller.start();
      var upgraded = false;
      await tester.pumpWidget(_host(SingleChildScrollView(
        child: StudySubjectsSection(
          controller: controller,
          onOpenSubject: (_) {},
          onUpgrade: () => upgraded = true,
        ),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('ضيف مادة'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'فسيولوجي');
      await tester.tap(find.text('ضيف المادة'));
      await tester.pumpAndSettle();
      expect(find.textContaining('وصلت لحد مواد الشهر'), findsWidgets);
      // The sheet's own upgrade door (the banner behind it has one too).
      await tester.tap(find.text('شوف الباقات ورقّي').last);
      expect(upgraded, isTrue);
      controller.dispose();
    });

    testWidgets(
        'detail groups محاضرات/سكاشن; explain requests pending row; '
        'link existing quiz', (tester) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final repo = _FakeRepo();
      final controller = _controller(repo);
      await controller.start();
      final cosmo = _FakeCosmo();
      final opened = <String>[];
      await tester.pumpWidget(_host(StudySubjectDetailScreen(
        controller: controller,
        subjectId: _subjectId,
        onOpenQuiz: opened.add,
        cosmoAnswerer: cosmo,
        ownQuizzes: const [
          QuizModel(id: 'quiz-2', title: 'اختبار الجمجمة', category: 'تشريح'),
        ],
      )));
      await tester.pumpAndSettle();

      expect(find.text('محاضرات'), findsOneWidget);
      expect(find.text('سكاشن'), findsOneWidget);
      expect(find.textContaining('50% مكتمل'), findsOneWidget);

      // Expand the lecture: its own explanation and quiz are inside.
      await tester.tap(find.textContaining('المحاضرة 1'));
      await tester.pumpAndSettle();
      expect(find.text('شرح محاضرة'), findsOneWidget);
      expect(find.text('شرح المحاضرة 1'), findsOneWidget);
      expect(find.text('اختبار العظام'), findsOneWidget);
      expect(find.textContaining('بيتحسب طلب كوزمو من حدّك اليومي (10 طلب)'),
          findsOneWidget);

      // Explain: the server route is called for THIS material, a
      // pending row appears, and no chat ack is saved as a شرح.
      cosmo.onExplain = (_) {
        final lecture = (repo.payload['materials'] as List)[0] as Map;
        lecture['explanations'] = [
          ...(lecture['explanations'] as List),
          {
            'id': 'exp-pending',
            'subject_id': _subjectId,
            'material_id': _lectureId,
            'title': 'شرح المحاضرة 1 — العظام',
            'body_md': null,
            'status': 'pending',
            'attempt_count': 1,
          },
        ];
      };
      await tester.ensureVisible(find.text('اشرحلي بكوزمو'));
      await tester.tap(find.text('اشرحلي بكوزمو'));
      // Pending spinner animates forever: pump frames, never settle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(cosmo.explainCalls, [_lectureId]);
      expect(cosmo.lastPrompt, isNull);
      expect(repo.explanationsAdded, isEmpty);
      expect(find.textContaining('الشرح بيتجهز عند كوزمو'), findsWidgets);
      // Count pill stays completed-only (1) despite the pending row.
      expect(find.text('شروحات 1'), findsOneWidget);
      // The شرح lands server-side; the next refresh shows it completed
      // with its PDF buttons, and polling stops.
      final pendingRow = (((repo.payload['materials'] as List)[0]
              as Map)['explanations'] as List)
          .last as Map;
      pendingRow['status'] = 'completed';
      pendingRow['body_md'] = 'شرح العظام الكامل بالمصري…';
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(
          controller.data!.materialById(_lectureId)!.completedExplanationsCount,
          2);
      expect(find.text('افتح PDF'), findsWidgets);
      expect(find.text('نزّل PDF'), findsWidgets);

      // Link an existing quiz to the same material.
      await tester.ensureVisible(find.text('اربط اختبار موجود'));
      await tester.tap(find.text('اربط اختبار موجود'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('اختبار الجمجمة'));
      await tester.pumpAndSettle();
      expect(repo.links, [(materialId: _lectureId, quizId: 'quiz-2')]);

      // Completion toggle on the section sends the tick.
      await tester.ensureVisible(find.textContaining('سكشن 1'));
      final togglesBefore = repo.toggles.length;
      await tester.tap(find.byIcon(Icons.radio_button_unchecked_rounded));
      await tester.pumpAndSettle();
      expect(repo.toggles.length, togglesBefore + 1);
      expect(repo.toggles.last, (materialId: _sectionId, completed: true));
      controller.dispose();
    });

    testWidgets(
        'ready file card: افتح/نزّل + محفوظ حتى; explain is server-side',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final repo = _FakeRepo();
      final materials = repo.payload['materials'] as List;
      (materials[0] as Map).addAll(<String, dynamic>{
        'kind': 'file',
        'source_ref': 'anatomy.pdf',
        'file': {
          'name': 'anatomy.pdf',
          'mime': 'application/pdf',
          'size': 2048,
          'ready': true,
        },
        'visible_until':
            DateTime.now().add(const Duration(days: 7)).toIso8601String(),
      });
      final controller = _controller(repo);
      await controller.start();
      final cosmo = _FakeCosmo();
      await tester.pumpWidget(_host(StudySubjectDetailScreen(
        controller: controller,
        subjectId: _subjectId,
        onOpenQuiz: (_) {},
        cosmoAnswerer: cosmo,
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('المحاضرة 1'));
      await tester.pumpAndSettle();

      expect(find.textContaining('anatomy.pdf'), findsOneWidget);
      expect(find.textContaining('محفوظ حتى'), findsOneWidget);
      expect(find.text('افتح'), findsOneWidget);
      expect(find.text('نزّل'), findsOneWidget);

      await tester.ensureVisible(find.text('اشرحلي بكوزمو'));
      await tester.tap(find.text('اشرحلي بكوزمو'));
      await tester.pumpAndSettle();
      // The server reads the saved file itself: no download, no chat.
      expect(cosmo.explainCalls, [_lectureId]);
      expect(repo.fileCalls, isNot(contains('download-bytes:$_lectureId')));
      expect(cosmo.lastAttachments, isEmpty);
      expect(cosmo.lastPrompt, isNull);
      expect(find.textContaining('الشرح بيتجهز عند كوزمو'), findsOneWidget);
      controller.dispose();
    });

    testWidgets('failed explanation shows reason + حاول تاني retries it',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final repo = _FakeRepo();
      final lecture = (repo.payload['materials'] as List)[0] as Map;
      lecture['explanations'] = [
        {
          'id': 'exp-ack',
          'subject_id': _subjectId,
          'material_id': _lectureId,
          'title': 'شرح المحاضرة 1',
          'body_md': null,
          'status': 'failed',
          'error_code': 'ack_only',
          'attempt_count': 1,
        },
      ];
      final controller = _controller(repo);
      await controller.start();
      final cosmo = _FakeCosmo();
      cosmo.onRetry = (_) {
        final row = ((repo.payload['materials'] as List)[0]
            as Map)['explanations'] as List;
        (row.single as Map)['status'] = 'pending';
        (row.single as Map)['error_code'] = null;
      };
      await tester.pumpWidget(_host(StudySubjectDetailScreen(
        controller: controller,
        subjectId: _subjectId,
        onOpenQuiz: (_) {},
        cosmoAnswerer: cosmo,
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('المحاضرة 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('تأكيد استلام'), findsOneWidget);
      expect(find.text('شروحات 0'), findsWidgets);
      await tester.ensureVisible(find.text('حاول تاني'));
      await tester.tap(find.text('حاول تاني'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(cosmo.retryCalls, ['exp-ack']);
      expect(find.textContaining('الشرح بيتجهز عند كوزمو'), findsWidgets);
      // Complete it so the spinner/poll timer stop before teardown.
      final row = (((repo.payload['materials'] as List)[0]
              as Map)['explanations'] as List)
          .single as Map;
      row['status'] = 'completed';
      row['body_md'] = 'الشرح الكامل…';
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(find.text('شروحات 1'), findsWidgets);
      controller.dispose();
    });
  });
}
