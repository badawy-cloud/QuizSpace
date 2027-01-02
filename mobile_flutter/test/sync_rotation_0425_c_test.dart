// Sync-rotation 04:25 (agent C): account-isolation and store-robustness
// fixes — legacy unowned slots are deleted, never claimed; extraction
// ops serialize and future stamps expire; study cache is month-keyed,
// pending ticks expire, a malformed plan field salvages the rest; the
// parity stores (searches/filters/tour) are per account.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';
import 'package:quizspace_mobile/services/drive_backup_service.dart';
import 'package:quizspace_mobile/services/extraction_job_store.dart';
import 'package:quizspace_mobile/services/onboarding_store.dart';
import 'package:quizspace_mobile/services/parity_depth3b_stores.dart';
import 'package:quizspace_mobile/services/study_plan_store.dart';
import 'package:quizspace_mobile/services/study_subjects_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('legacy creator draft', () {
    test('is deleted unread, never claimed by the next signer', () async {
      SharedPreferences.setMockInitialValues({
        CreatorDraftStore.legacyKey: jsonEncode({
          'title': 'مسودة حد تاني',
          'description': '',
          'category': 'عام',
          'time_limit': 0,
          'essay_grading_mode': 'manual',
          'cover_url': '',
          'questions': [
            {'text': 'سؤال؟'},
          ],
          'saved_at': '2026-12-31T00:00:00.000',
        }),
      });
      const store = CreatorDraftStore();
      expect(await store.load(memberId: 'member-a'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(CreatorDraftStore.legacyKey), isFalse);
      expect(await store.load(memberId: 'member-b'), isNull);
    });

    test('save caps stored bytes, shedding counted questions', () async {
      const store = CreatorDraftStore();
      final big = 'x' * (400 * 1024);
      await store.save(
        CreatorDraft(
          title: 'كبيرة',
          description: '',
          category: 'عام',
          timeLimit: 0,
          essayGradingMode: 'manual',
          coverUrl: '',
          questions: [
            {'text': big},
            {'text': big},
            {'text': big},
            {'text': 'صغير'},
          ],
          savedAt: DateTime(2027, 1, 2),
        ),
        memberId: 'member-a',
      );
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(store.keyFor('member-a'))!;
      expect(utf8.encode(raw).length,
          lessThanOrEqualTo(CreatorDraftStore.maxStoredBytes));
      final loaded = await store.load(memberId: 'member-a');
      expect(loaded, isNotNull);
      expect(loaded!.droppedQuestionCount, greaterThan(0));
      expect(loaded.truncationNotice, isNotNull);
    });
  });

  group('legacy onboarding answers', () {
    test('unstamped answers are dropped, not honoured', () async {
      SharedPreferences.setMockInitialValues({
        'qs_onboarding_name': 'اسم قديم',
        'qs_onboarding_gender': 'male',
        'qs_onboarding_birthdate': '2000-01-01',
        'qs_onboarding_pending_name': 'اسم قديم',
      });
      const store = OnboardingStore();
      final answers = await store.answersFor('someone@example.com');
      expect(answers.name, isEmpty);
      expect(answers.gender, isEmpty);
      expect((await store.answers()).name, isEmpty);
    });

    test('unstamped pending name never renames the asking account', () async {
      SharedPreferences.setMockInitialValues({
        'qs_onboarding_pending_name': 'اسم قديم',
      });
      const store = OnboardingStore();
      expect(await store.pendingName(email: 'a@example.com'), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('qs_onboarding_pending_name'), isFalse);
    });

    test('wrong-typed stored values read as empty, not a crash', () async {
      SharedPreferences.setMockInitialValues({
        'qs_onboarding_done': 'yes',
        'qs_onboarding_name': 42,
        'qs_onboarding_email': true,
      });
      const store = OnboardingStore();
      expect(await store.isDone(), isFalse);
      expect((await store.answers()).name, isEmpty);
      expect(await store.pendingName(email: 'a@example.com'), isNull);
    });
  });

  group('extraction job store', () {
    test('a future saved_at_ms is expired and deleted', () async {
      final future =
          DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        'extraction.job.v1.member-a': jsonEncode({
          'id': 'job-future',
          'name': 'ملف.pdf',
          'mode': 'literal',
          'saved_at_ms': future,
        }),
        'extraction.attempt.v1.member-a': jsonEncode({
          'key': 'old-key',
          'fingerprint': 'fp-1',
          'saved_at_ms': future,
        }),
      });
      const store = ExtractionJobStore();
      expect(await store.read('member-a'), isNull);
      // The future-stamped attempt does not answer its key either.
      expect(
        await store.claimIdempotencyKey(
          memberId: 'member-a',
          fingerprint: 'fp-1',
          candidate: 'new-key',
        ),
        'new-key',
      );
    });

    test('concurrent claims for one file settle on a single key', () async {
      const store = ExtractionJobStore();
      final keys = await Future.wait([
        store.claimIdempotencyKey(
            memberId: 'member-a', fingerprint: 'fp', candidate: 'key-1'),
        store.claimIdempotencyKey(
            memberId: 'member-a', fingerprint: 'fp', candidate: 'key-2'),
        store.claimIdempotencyKey(
            memberId: 'member-a', fingerprint: 'fp', candidate: 'key-3'),
      ]);
      expect(keys.toSet(), {'key-1'});
    });

    test('save then clear in flight order cannot resurrect the job', () async {
      const store = ExtractionJobStore();
      final saving = store.save(memberId: 'member-a', jobId: 'job-1');
      final clearing = store.clear('member-a', jobId: 'job-1');
      await Future.wait([saving, clearing]);
      expect(await store.read('member-a'), isNull);
    });
  });

  group('study subjects store', () {
    test('cache from another month is ignored', () async {
      final store = StudySubjectsStore();
      await store.saveCache('uid-1', {'subjects': []}, month: '2026-12');
      expect(await store.loadCache('uid-1', month: '2027-01'), isNull);
      expect(await store.loadCache('uid-1', month: '2026-12'), isNotNull);
    });

    test('legacy cache without a month stamp is ignored for a month', () async {
      SharedPreferences.setMockInitialValues({
        StudySubjectsStore.cacheKeyFor('uid-1'): jsonEncode({
          'saved_at': DateTime.now().toIso8601String(),
          'payload': {'subjects': []},
        }),
      });
      final store = StudySubjectsStore();
      expect(await store.loadCache('uid-1', month: '2027-01'), isNull);
    });

    test('pending ticks older than 30 days expire, fresh ones stay', () async {
      final store = StudySubjectsStore();
      await store.savePending('uid-1', {
        'old': PendingCompletion(
          completed: true,
          queuedAt: DateTime.now().subtract(const Duration(days: 31)),
        ),
        'fresh': PendingCompletion(
          completed: false,
          queuedAt: DateTime.now().subtract(const Duration(days: 2)),
        ),
      });
      final pending = await store.loadPending('uid-1');
      expect(pending.keys, ['fresh']);
    });
  });

  group('study plan salvage', () {
    test('one malformed field does not wipe the rest', () async {
      SharedPreferences.setMockInitialValues({
        StudyPlanStore.keyFor('uid-1'): jsonEncode({
          'minutes_per_day': 90,
          'exam': '2027-02-01',
          'plan': 'not-a-plan',
          'done': 'not-a-list',
          'snapshot_quizzes': [
            {'id': 'q1', 'title': 'أحياء', 'category': 'علوم', 'questions': 10},
            'junk',
          ],
          'snapshot_errors': 7,
          'snapshot_stats': {'not': 'a list'},
          'snapshot_at': '2027-01-01T10:00:00.000',
        }),
      });
      final state = await StudyPlanStore().load('uid-1');
      expect(state.minutesPerDay, 90);
      expect(state.examDateKey, '2027-02-01');
      expect(state.plan, isNull);
      expect(state.doneItemIds, isEmpty);
      expect(state.snapshotQuizzes.single.id, 'q1');
      expect(state.snapshotErrorBankCount, 7);
      expect(state.snapshotCategoryStats, isEmpty);
      expect(state.hasSnapshot, isTrue);
    });

    test('a plan with malformed days still loads its other fields', () async {
      SharedPreferences.setMockInitialValues({
        StudyPlanStore.keyFor('uid-1'): jsonEncode({
          'minutes_per_day': 45,
          'plan': {
            'start': '2027-01-02',
            'minutes_per_day': 45,
            'days': 'broken',
          },
          'done': [
            'item-1',
            5,
            {'bad': true}
          ],
        }),
      });
      final state = await StudyPlanStore().load('uid-1');
      expect(state.plan, isNotNull);
      expect(state.plan!.days, isEmpty);
      expect(state.doneItemIds, {'item-1', '5'});
    });
  });

  group('parity stores are per account', () {
    test('recent searches do not cross accounts; legacy is dropped', () async {
      SharedPreferences.setMockInitialValues({
        'qs_recent_searches_v1': ['بحث قديم'],
      });
      const a = RecentSearchesStore(uid: 'uid-a');
      const b = RecentSearchesStore(uid: 'uid-b');
      await a.remember('أحياء');
      expect(await a.load(), ['أحياء']);
      expect(await b.load(), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('qs_recent_searches_v1'), isFalse);
    });

    test('explore filters do not cross accounts', () async {
      const a = ExploreFiltersStore(uid: 'uid-a');
      const b = ExploreFiltersStore(uid: 'uid-b');
      await a.save(const ExploreFilters(
          sortName: 'oldest', subject: 'فيزياء', tag: 'ثانوي'));
      expect((await a.load()).subject, 'فيزياء');
      final forB = await b.load();
      expect(forB.subject, isEmpty);
      expect(forB.sortName, 'newest');
    });

    test('finishing the tour does not spend the next account\'s', () async {
      const a = TourProgressStore(uid: 'uid-a');
      const b = TourProgressStore(uid: 'uid-b');
      await a.markDone();
      await b.saveStep(2);
      expect(await a.isDone(), isTrue);
      expect(await b.isDone(), isFalse);
      expect(await b.savedStep(), 2);
      expect(await a.savedStep(), 0);
    });

    test('no account settled reads and writes nothing', () async {
      const searches = RecentSearchesStore(uid: '');
      await searches.remember('أحياء');
      expect(await searches.load(), isEmpty);
      const tour = TourProgressStore(uid: '');
      await tour.markDone();
      expect(await tour.isDone(), isFalse);
    });
  });

  test('backup filename carries seconds', () {
    expect(backupFileName(DateTime(2027, 1, 2, 14, 5, 7)),
        'quiz-space-backup-2027-01-02-140507.json');
  });
}
