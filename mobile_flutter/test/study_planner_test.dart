// «جدول المذاكرة» planner + persistence: deterministic week, budget
// respected, weakest subject first, exam-day handling, Cairo dates,
// Cosmo reorder validation, and the per-uid SharedPreferences store.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/study_plan_store.dart';
import 'package:quizspace_mobile/services/study_planner.dart';
import 'package:shared_preferences/shared_preferences.dart';

StudyQuizRef _quiz(
  String id,
  String category, {
  int questions = 10,
  bool bookmarked = false,
}) => StudyQuizRef(
  id: id,
  title: 'اختبار $id',
  category: category,
  questionsCount: questions,
  bookmarked: bookmarked,
);

StudyPlannerInput _input({
  int minutes = 60,
  String? exam,
  int errors = 12,
  List<StudyQuizRef>? quizzes,
  List<StudyCategoryStat> stats = const [],
}) => StudyPlannerInput(
  minutesPerDay: minutes,
  todayKey: '2027-01-01',
  examDateKey: exam,
  errorBankCount: errors,
  quizzes:
      quizzes ??
      [
        _quiz('bio-1', 'أحياء'),
        _quiz('chem-1', 'كيمياء'),
        _quiz('bio-2', 'أحياء', bookmarked: true),
        _quiz('phys-1', 'فيزياء'),
        _quiz('chem-2', 'كيمياء'),
        _quiz('phys-2', 'فيزياء'),
        _quiz('bio-3', 'أحياء'),
      ],
  categoryStats: stats,
);

void main() {
  group('buildStudyPlan', () {
    test('seven days from today, every day inside the budget', () {
      for (final minutes in [30, 60, 90]) {
        final plan = buildStudyPlan(_input(minutes: minutes));
        expect(plan.days, hasLength(7));
        expect(plan.days.first.dateKey, '2027-01-01');
        expect(plan.days.last.dateKey, '2027-01-07');
        for (final day in plan.days) {
          expect(
            day.totalMinutes,
            lessThanOrEqualTo(minutes),
            reason: '$minutes min budget, ${day.dateKey}',
          );
          expect(day.items, isNotEmpty);
        }
      }
    });

    test('deterministic: same input, identical plan', () {
      final a = buildStudyPlan(_input());
      final b = buildStudyPlan(_input());
      expect(jsonEncode(a.toJson()), jsonEncode(b.toJson()));
    });

    test('error review and daily tasks ride along; mock exam appears', () {
      final plan = buildStudyPlan(_input());
      for (final day in plan.days) {
        expect(
          day.items.any((i) => i.kind == StudyItemKind.errorReview),
          isTrue,
        );
        expect(
          day.items.any((i) => i.kind == StudyItemKind.dailyTasks),
          isTrue,
        );
      }
      expect(
        plan.allItems.any((i) => i.kind == StudyItemKind.mockExam),
        isTrue,
      );
    });

    test('no errors in the bank, no error-review sittings', () {
      final plan = buildStudyPlan(_input(errors: 0));
      expect(
        plan.allItems.any((i) => i.kind == StudyItemKind.errorReview),
        isFalse,
      );
    });

    test('weakest subject is scheduled first', () {
      final plan = buildStudyPlan(
        _input(
          stats: const [
            StudyCategoryStat(category: 'أحياء', attempts: 5, accuracy: 90),
            StudyCategoryStat(category: 'كيمياء', attempts: 5, accuracy: 40),
            StudyCategoryStat(category: 'فيزياء', attempts: 5, accuracy: 70),
          ],
        ),
      );
      final firstQuiz = plan.days.first.items.firstWhere(
        (i) => i.kind == StudyItemKind.quiz,
      );
      expect(firstQuiz.category, 'كيمياء');
    });

    test('quiz items carry the quiz id so a tap opens it', () {
      final plan = buildStudyPlan(_input());
      final quizItems = plan.allItems.where(
        (i) => i.kind == StudyItemKind.quiz,
      );
      expect(quizItems, isNotEmpty);
      for (final item in quizItems) {
        expect(item.quizId, isNotNull);
        expect(item.quizId, isNotEmpty);
      }
      // Item ids are unique across the week (ticks + Cosmo rely on it).
      final ids = plan.allItems.map((i) => i.id).toList();
      expect(ids.toSet(), hasLength(ids.length));
    });

    test('empty library still plans honestly (no invented quizzes)', () {
      final plan = buildStudyPlan(_input(quizzes: const [], errors: 0));
      expect(plan.allItems.any((i) => i.kind == StudyItemKind.quiz), isFalse);
      expect(plan.days, hasLength(7));
    });

    test('one quiz and a long day still yields unique ids', () {
      final plan = buildStudyPlan(
        _input(minutes: 90, quizzes: [_quiz('only', 'أحياء', questions: 5)]),
      );
      final ids = plan.allItems.map((i) => i.id).toList();
      expect(ids.toSet(), hasLength(ids.length));
    });

    test('exam inside the week: mock the day before, light exam day', () {
      final plan = buildStudyPlan(_input(exam: '2027-01-04'));
      final dayBefore = plan.dayFor('2027-01-03')!;
      expect(
        dayBefore.items.any((i) => i.kind == StudyItemKind.mockExam),
        isTrue,
      );
      final examDay = plan.dayFor('2027-01-04')!;
      expect(examDay.items.any((i) => i.kind == StudyItemKind.quiz), isFalse);
      expect(examDay.totalMinutes, lessThanOrEqualTo(15));
    });

    test('plan JSON round-trips', () {
      final plan = buildStudyPlan(_input(exam: '2027-01-20'));
      final restored = StudyPlan.fromJson(
        jsonDecode(jsonEncode(plan.toJson())) as Map<String, dynamic>,
      );
      expect(jsonEncode(restored.toJson()), jsonEncode(plan.toJson()));
      expect(restored.isExpiredOn('2027-01-08'), isTrue);
      expect(restored.isExpiredOn('2027-01-07'), isFalse);
    });
  });

  group('cairoTodayKey', () {
    test('winter is UTC+2', () {
      expect(cairoTodayKey(DateTime.utc(2027, 1, 1, 21, 30)), '2027-01-01');
      expect(cairoTodayKey(DateTime.utc(2027, 1, 1, 22, 30)), '2027-01-02');
    });

    test('summer DST is UTC+3', () {
      // Mid-July: 21:30 UTC is already 00:30 next day in Cairo.
      expect(cairoTodayKey(DateTime.utc(2027, 7, 15, 21, 30)), '2027-07-16');
      expect(cairoTodayKey(DateTime.utc(2027, 7, 15, 20, 30)), '2027-07-15');
    });
  });

  group('Cosmo reorder', () {
    test('prompt carries subjects/counts, never quiz titles', () {
      final input = _input();
      final plan = buildStudyPlan(input);
      final prompt = buildCosmoPlanPrompt(plan: plan, input: input);
      expect(prompt, contains('أحياء'));
      expect(prompt, isNot(contains('اختبار bio-1')));
      expect(prompt, contains('JSON'));
    });

    test('a clean permutation is accepted with its rationale', () {
      final plan = buildStudyPlan(_input(minutes: 30));
      final ids = plan.allItems.map((i) => i.id).toList();
      // Swap the first two sittings of day one: same day, same budget.
      final order = [...ids];
      final tmp = order[0];
      order[0] = order[1];
      order[1] = tmp;
      final reply = jsonEncode({
        'order': order,
        'rationale': 'ابدأ بالأخف وبعدين الأخطاء.',
      });
      final reordered = applyCosmoOrder(plan, reply);
      expect(reordered, isNotNull);
      expect(reordered!.days.first.items.first.id, ids[1]);
      expect(reordered.cosmoRationale, contains('الأخف'));
    });

    test('fenced JSON is accepted', () {
      final plan = buildStudyPlan(_input(minutes: 30));
      final ids = plan.allItems.map((i) => i.id).toList();
      final reply =
          '```json\n${jsonEncode({'order': ids, 'rationale': 'زي ما هو'})}\n```';
      expect(applyCosmoOrder(plan, reply), isNotNull);
    });

    test('invented, missing, duplicated or garbled replies are refused', () {
      final plan = buildStudyPlan(_input(minutes: 30));
      final ids = plan.allItems.map((i) => i.id).toList();
      expect(applyCosmoOrder(plan, 'مش JSON خالص'), isNull);
      expect(
        applyCosmoOrder(
          plan,
          jsonEncode({
            'order': [...ids, 'ghost'],
          }),
        ),
        isNull,
      );
      expect(
        applyCosmoOrder(plan, jsonEncode({'order': ids.sublist(1)})),
        isNull,
      );
      final dup = [...ids];
      dup[1] = dup[0];
      expect(applyCosmoOrder(plan, jsonEncode({'order': dup})), isNull);
    });

    test('a reorder that bursts a day budget is refused', () {
      StudyPlanItem item(String id, int minutes) => StudyPlanItem(
        id: id,
        kind: StudyItemKind.quiz,
        title: id,
        minutes: minutes,
        quizId: id,
      );
      final plan = StudyPlan(
        startDateKey: '2027-01-01',
        minutesPerDay: 30,
        days: [
          StudyPlanDay(
            dateKey: '2027-01-01',
            items: [item('a', 25), item('b', 5)],
          ),
          StudyPlanDay(
            dateKey: '2027-01-02',
            items: [item('c', 25), item('d', 5)],
          ),
        ],
      );
      // Both heavy sittings land on day one: 50 > 30 + slack.
      expect(
        applyCosmoOrder(
          plan,
          jsonEncode({
            'order': ['a', 'c', 'b', 'd'],
          }),
        ),
        isNull,
      );
    });
  });

  group('StudyPlanStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('plan, inputs, ticks and snapshot survive a reload', () async {
      final store = StudyPlanStore();
      final plan = buildStudyPlan(_input(exam: '2027-01-20'));
      final state = StudyHubState(
        minutesPerDay: 90,
        examDateKey: '2027-01-20',
        plan: plan,
        doneItemIds: {plan.days.first.items.first.id},
        snapshotQuizzes: [_quiz('bio-1', 'أحياء')],
        snapshotErrorBankCount: 12,
        snapshotAt: DateTime.utc(2027, 1, 1),
      );
      await store.save('uid-1', state);
      final loaded = await store.load('uid-1');
      expect(loaded.minutesPerDay, 90);
      expect(loaded.examDateKey, '2027-01-20');
      expect(loaded.plan?.days, hasLength(7));
      expect(loaded.doneItemIds, state.doneItemIds);
      expect(loaded.snapshotQuizzes.single.id, 'bio-1');
      expect(loaded.snapshotErrorBankCount, 12);
      expect(loaded.hasSnapshot, isTrue);
    });

    test('state is per-uid and an empty uid stores nothing', () async {
      final store = StudyPlanStore();
      await store.save('uid-1', const StudyHubState(minutesPerDay: 30));
      expect((await store.load('uid-2')).minutesPerDay, 60);
      await store.save('', const StudyHubState(minutesPerDay: 30));
      expect((await store.load('')).minutesPerDay, 60);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(StudyPlanStore.keyFor('uid-1')), isNotNull);
      expect(prefs.getString('qs_study_plan_'), isNull);
    });

    test('corrupt saved copy reads as a fresh hub', () async {
      SharedPreferences.setMockInitialValues({
        StudyPlanStore.keyFor('uid-1'): 'not json {',
      });
      final loaded = await StudyPlanStore().load('uid-1');
      expect(loaded.plan, isNull);
      expect(loaded.minutesPerDay, 60);
    });
  });
}
