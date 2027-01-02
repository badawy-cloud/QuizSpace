// Sync/offline rotation, part C (local stores): adversarial second
// pass over account binding, concurrent load-modify-save, malformed
// persisted JSON, caps/expiry and lost pending work.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:quizspace_mobile/services/study_plan_store.dart';
import 'package:quizspace_mobile/services/study_planner.dart';
import 'package:quizspace_mobile/services/study_subjects_controller.dart';
import 'package:quizspace_mobile/services/study_subjects_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final List<bool> sent = [];

  @override
  Future<({StudyHubData data, Map<String, dynamic> payload})> loadStudyHub({
    String? month,
  }) async {
    final payload = <String, dynamic>{
      'month': month ?? '2027-01',
      'subjects': [
        {
          'id': 's1',
          'name': 'أحياء',
          'materials': [
            {'id': 'm1', 'subject_id': 's1', 'title': 'محاضرة', 'completed': false},
          ],
        },
      ],
      'materials': [],
      'explanations': [],
    };
    return (data: StudyHubData.fromPayload(payload), payload: payload);
  }

  @override
  Future<void> setStudyMaterialCompleted({
    required String materialId,
    required bool completed,
  }) async {
    sent.add(completed);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('StudySubjectsStore', () {
    test('pending salvage: string bool + epoch stamp, dead entries pruned',
        () async {
      final now = DateTime.now();
      SharedPreferences.setMockInitialValues({
        StudySubjectsStore.pendingKeyFor('u1'): jsonEncode({
          'm1': {
            'completed': 'true',
            'queued_at': now.millisecondsSinceEpoch,
          },
          'm2': {
            'completed': true,
            'queued_at':
                now.subtract(const Duration(days: 31)).toIso8601String(),
          },
          ' ': {'completed': true, 'queued_at': now.toIso8601String()},
          'm3': {'completed': 'yes', 'queued_at': now.toIso8601String()},
        }),
      });
      final store = StudySubjectsStore();
      final pending = await store.loadPending(' u1 ');
      expect(pending.keys, ['m1']);
      expect(pending['m1']!.completed, isTrue);
      // Pruned copy persisted, and another account sees nothing.
      final prefs = await SharedPreferences.getInstance();
      final stored =
          jsonDecode(prefs.getString(StudySubjectsStore.pendingKeyFor('u1'))!);
      expect((stored as Map).keys, ['m1']);
      expect(await store.loadPending('u2'), isEmpty);
      expect(await store.loadPending(''), isEmpty);
    });

    test('pending cap keeps newest; save snapshot ignores later mutation',
        () async {
      final store = StudySubjectsStore();
      final base = DateTime.now().subtract(const Duration(hours: 2));
      final queue = <String, PendingCompletion>{
        for (var i = 0; i < 1005; i++)
          'm$i': PendingCompletion(
              completed: true, queuedAt: base.add(Duration(seconds: i))),
      };
      final saving = store.savePending('u1', queue);
      queue.clear(); // caller mutates its live map after handing it over
      await saving;
      final pending = await store.loadPending('u1');
      expect(pending.length, StudySubjectsStore.maxPending);
      expect(pending.containsKey('m1004'), isTrue);
      expect(pending.containsKey('m0'), isFalse);
    });

    test('concurrent saves land in call order', () async {
      final store = StudySubjectsStore();
      final at = DateTime.now();
      final first = store.savePending('u1', {
        'a': PendingCompletion(completed: true, queuedAt: at),
      });
      final second = store.savePending('u1', {
        'b': PendingCompletion(completed: false, queuedAt: at),
      });
      await Future.wait([first, second]);
      expect((await store.loadPending('u1')).keys, ['b']);
    });

    test('future-stamped cache copy is not drawn as the last copy', () async {
      SharedPreferences.setMockInitialValues({
        StudySubjectsStore.cacheKeyFor('u1'): jsonEncode({
          'saved_at':
              DateTime.now().add(const Duration(days: 3)).toIso8601String(),
          'month': '2027-01',
          'payload': {'subjects': []},
        }),
      });
      expect(
          await StudySubjectsStore().loadCache('u1', month: '2027-01'), isNull);
    });
  });

  group('StudySubjectsController', () {
    test('double-tap with the same stale row toggles back', () async {
      final repo = _Stub();
      final controller = StudySubjectsController(
          repository: repo, uid: 'u1', month: '2027-01');
      addTearDown(controller.dispose);
      await controller.start();
      final stale = controller.data!.materialById('m1')!;
      await controller.toggleCompleted(stale);
      await controller.toggleCompleted(stale);
      expect(repo.sent, [true, false]);
      expect(controller.data!.materialById('m1')!.completed, isFalse);
      expect(controller.pendingCount, 0);
    });

    test('setUid empty (sign-out) drops the previous account tree', () async {
      final repo = _Stub();
      final controller = StudySubjectsController(
          repository: repo, uid: ' u1 ', month: '2027-01');
      addTearDown(controller.dispose);
      await controller.start();
      expect(controller.uid, 'u1');
      expect(controller.data, isNotNull);
      await controller.setUid('');
      expect(controller.data, isNull);
      expect(controller.pendingCount, 0);
      expect(controller.loading, isFalse);
    });
  });

  group('StudyPlanStore', () {
    test('fromJson: string numbers, NaN/huge clamp, bad exam, future snap',
        () {
      final state = StudyHubState.fromJson({
        'minutes_per_day': '90',
        'exam': 'not-a-date',
        'done': ['a', 7, '', null],
        'snapshot_errors': double.nan,
        'snapshot_at':
            DateTime.now().add(const Duration(days: 5)).toIso8601String(),
        'snapshot_quizzes': [
          for (var i = 0; i < 600; i++) {'id': 'q$i', 'title': 't'},
        ],
      });
      expect(state.minutesPerDay, 90);
      expect(state.examDateKey, isNull);
      expect(state.doneItemIds, {'a', '7'});
      expect(state.snapshotErrorBankCount, 0);
      expect(state.snapshotAt, isNull);
      expect(state.snapshotQuizzes.length, 500);
      expect(
          StudyHubState.fromJson({'minutes_per_day': 1e308}).minutesPerDay,
          600);
    });

    test('corrupt copy deleted; concurrent saves in order', () async {
      SharedPreferences.setMockInitialValues(
          {StudyPlanStore.keyFor('u1'): '[1,2]'});
      final store = StudyPlanStore();
      expect((await store.load('u1')).minutesPerDay, 60);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(StudyPlanStore.keyFor('u1')), isFalse);
      final a = store.save('u1', const StudyHubState(minutesPerDay: 30));
      final b = store.save('u1', const StudyHubState(minutesPerDay: 45));
      await Future.wait([a, b]);
      expect((await store.load('u1')).minutesPerDay, 45);
      expect((await store.load('u2')).minutesPerDay, 60);
    });

    test('oversize snapshot shed, plan inputs kept', () async {
      final store = StudyPlanStore();
      await store.save(
        'u1',
        StudyHubState(
          minutesPerDay: 75,
          doneItemIds: const {'x'},
          snapshotQuizzes: [
            StudyQuizRef(id: 'q', title: 'ط' * 600000),
          ],
          snapshotAt: DateTime.now(),
        ),
      );
      final loaded = await store.load('u1');
      expect(loaded.minutesPerDay, 75);
      expect(loaded.doneItemIds, {'x'});
      expect(loaded.snapshotQuizzes, isEmpty);
      expect(loaded.snapshotAt, isNull);
    });
  });

  group('ExtractionJobStore', () {
    test('string stamp and small clock skew stay resumable', () async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        const ExtractionJobStore().keyFor('u1'): jsonEncode({
          'id': 'job1',
          'saved_at_ms': '${nowMs + 2 * 60 * 1000}',
        }),
      });
      expect((await const ExtractionJobStore().read('u1'))?.id, 'job1');
    });

    test('far-future stamp and oversized id expire/drop', () async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        const ExtractionJobStore().keyFor('u1'): jsonEncode({
          'id': 'job1',
          'saved_at_ms': nowMs + 60 * 60 * 1000,
        }),
        const ExtractionJobStore().keyFor('u2'): jsonEncode({
          'id': 'x' * 600,
          'saved_at_ms': nowMs,
        }),
      });
      expect(await const ExtractionJobStore().read('u1'), isNull);
      expect(await const ExtractionJobStore().read('u2'), isNull);
    });

    test('candidate key spelling stable; bind drops extra fields', () async {
      const store = ExtractionJobStore();
      final key = await store.claimIdempotencyKey(
          memberId: 'u1', fingerprint: 'f', candidate: '  k1  ');
      expect(key, 'k1');
      expect(
          await store.claimIdempotencyKey(
              memberId: 'u1', fingerprint: 'f', candidate: 'other'),
          'k1');
      final prefs = await SharedPreferences.getInstance();
      final attemptKey = store.attemptKeyFor('u1');
      final decoded = jsonDecode(prefs.getString(attemptKey)!) as Map;
      await prefs.setString(
          attemptKey, jsonEncode({...decoded, 'junk': 'y' * 5000}));
      await store.bindAttemptJob(
          memberId: 'u1', idempotencyKey: 'k1', jobId: 'job9');
      final bound = jsonDecode(prefs.getString(attemptKey)!) as Map;
      expect(bound.containsKey('junk'), isFalse);
      expect(bound['job_id'], 'job9');
    });
  });

  group('CreatorDraftStore', () {
    CreatorDraft draft({
      String title = 'مسودة',
      List<Map<String, dynamic>> questions = const [],
      int dropped = 0,
    }) =>
        CreatorDraft(
          title: title,
          description: '',
          category: 'عام',
          timeLimit: 0,
          essayGradingMode: 'manual',
          coverUrl: '',
          questions: questions,
          savedAt: DateTime.now(),
          droppedQuestionCount: dropped,
        );

    test('container question text is not content; huge counts clamp', () {
      expect(
          draft(title: '', questions: [
            {
              'text': {'nested': true}
            },
          ]).hasContent,
          isFalse);
      final restored = CreatorDraft.fromJson({
        'title': 'x',
        'questions': [],
        'dropped_question_count': 1e308,
        'time_limit': 'NaN',
        'saved_at':
            DateTime.now().add(const Duration(days: 9)).toIso8601String(),
      })!;
      expect(restored.droppedQuestionCount, 1000000000);
      expect(restored.timeLimit, 0);
      expect(restored.savedAt.isAfter(DateTime.now()), isFalse);
    });

    test('save caps questions counted; non-JSON values do not lose draft',
        () async {
      const store = CreatorDraftStore();
      await store.save(
        draft(questions: [
          for (var i = 0; i < 205; i++)
            {'text': 'س$i', 'when': DateTime.now()},
        ]),
        memberId: 'u1',
      );
      final loaded = await store.load(memberId: 'u1');
      expect(loaded!.questions.length, CreatorDraft.maxQuestions);
      expect(loaded.droppedQuestionCount, 5);
      expect(await store.load(memberId: 'u2'), isNull);
    });

    test('oversize text removes the stale draft it superseded', () async {
      const store = CreatorDraftStore();
      await store.save(draft(), memberId: 'u1');
      expect(await store.load(memberId: 'u1'), isNotNull);
      await store.save(draft(title: 'ط' * 600000), memberId: 'u1');
      expect(await store.load(memberId: 'u1'), isNull);
    });
  });
}
