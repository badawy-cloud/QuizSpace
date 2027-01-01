import { describe, expect, it } from 'vitest';
import {
  applyCosmoReorder,
  buildStudyPlan,
  buildStudyPlanAggregate,
  parseCosmoReorder,
  studyPlanAggregateHash,
  studyPlanItemIds,
  type StudyPlanInput,
} from './studyPlan';

const base: StudyPlanInput = {
  minutesPerDay: 60,
  startDate: '2027-01-01',
  examDate: null,
  ownQuizzes: [
    { id: 'q1', title: 'تشريح' },
    { id: 'q2', title: 'فسيولوجي' },
  ],
  bookmarkedQuizzes: [{ id: 'q3', title: 'كيمياء' }],
  recentResults: [
    { quizId: 'q2', quizTitle: 'فسيولوجي', score: 3, totalQuestions: 10, createdAt: '2026-12-31' },
  ],
  errorCount: 12,
};

describe('buildStudyPlan', () => {
  it('builds 7 days from the start date, each totalling the chosen minutes', () => {
    for (const minutesPerDay of [30, 60, 90] as const) {
      const plan = buildStudyPlan({ ...base, minutesPerDay });
      expect(plan.days).toHaveLength(7);
      expect(plan.days[0].date).toBe('2027-01-01');
      expect(plan.days[6].date).toBe('2027-01-07');
      for (const day of plan.days) expect(day.totalMinutes).toBe(minutesPerDay);
    }
  });

  it('is deterministic: same inputs, same plan and same item ids', () => {
    expect(buildStudyPlan(base)).toEqual(buildStudyPlan(base));
    expect(studyPlanItemIds(buildStudyPlan(base))).toEqual(studyPlanItemIds(buildStudyPlan(base)));
  });

  it('leads with the weakest quiz and rotates the pool', () => {
    const plan = buildStudyPlan(base);
    const quizIds = plan.days.map((day) => day.items.find((item) => item.kind === 'quiz')?.quizId);
    expect(quizIds[0]).toBe('q2'); // 3/10 is the weakest recent result
    expect(new Set(quizIds).size).toBeGreaterThan(1);
  });

  it('includes error-review, quiz, mock and daily kinds across the week', () => {
    const kinds = new Set(buildStudyPlan(base).days.flatMap((day) => day.items.map((item) => item.kind)));
    expect(kinds).toEqual(new Set(['error-review', 'quiz', 'mock', 'daily']));
  });

  it('drops error-review when the bank is empty and folds its minutes into the quiz', () => {
    const plan = buildStudyPlan({ ...base, errorCount: 0 });
    for (const day of plan.days) {
      expect(day.items.some((item) => item.kind === 'error-review')).toBe(false);
      expect(day.totalMinutes).toBe(60);
    }
  });

  it('still plans with no quizzes at all (generic explore/mock items)', () => {
    const plan = buildStudyPlan({ ...base, ownQuizzes: [], bookmarkedQuizzes: [], recentResults: [] });
    const quiz = plan.days[0].items.find((item) => item.kind === 'quiz');
    expect(quiz?.quizId).toBeUndefined();
    expect(quiz?.title).toContain('الاستكشاف');
  });

  it('keeps the day before the exam light and ignores past/invalid exam dates', () => {
    const plan = buildStudyPlan({ ...base, examDate: '2027-01-04' });
    expect(plan.daysUntilExam).toBe(3);
    const lightDay = plan.days[2];
    expect(lightDay.items.some((item) => item.kind === 'quiz' || item.kind === 'mock')).toBe(false);
    expect(lightDay.totalMinutes).toBe(60);
    expect(buildStudyPlan({ ...base, examDate: '2026-12-01' }).examDate).toBeNull();
    expect(buildStudyPlan({ ...base, examDate: 'not-a-date' }).examDate).toBeNull();
  });

  it('redoes a badly-solved quiz even when it is neither owned nor bookmarked', () => {
    const plan = buildStudyPlan({
      ...base,
      ownQuizzes: [],
      bookmarkedQuizzes: [],
      recentResults: [{ quizId: 'qx', quizTitle: 'غريب', score: 1, totalQuestions: 10, createdAt: '2026-12-31' }],
    });
    expect(plan.days[0].items.find((item) => item.kind === 'quiz')?.quizId).toBe('qx');
  });
});

describe('Cosmo reorder', () => {
  it('aggregate carries counts only — no titles, answers or question bodies', () => {
    const aggregate = buildStudyPlanAggregate(base, buildStudyPlan(base));
    const text = JSON.stringify(aggregate);
    expect(text).not.toContain('تشريح');
    expect(aggregate.errorCount).toBe(12);
    expect(aggregate.weakResultCount).toBe(1);
    expect(studyPlanAggregateHash(aggregate)).toBe(studyPlanAggregateHash(buildStudyPlanAggregate(base, buildStudyPlan(base))));
  });

  it('parses strict JSON only', () => {
    expect(parseCosmoReorder('{"order":["a","b"]}')).toEqual(['a', 'b']);
    expect(parseCosmoReorder('```json\n{"order":["a"]}\n```')).toEqual(['a']);
    expect(parseCosmoReorder('تمام! {"order":["a"]}')).toBeNull();
    expect(parseCosmoReorder('{"order":["a"],"note":"x"}')).toBeNull();
    expect(parseCosmoReorder('{"order":[1]}')).toBeNull();
    expect(parseCosmoReorder('مش JSON')).toBeNull();
  });

  it('applies only an exact permutation and never moves items between days', () => {
    const plan = buildStudyPlan(base);
    const ids = studyPlanItemIds(plan);
    const reversed = [...ids].reverse();
    const reordered = applyCosmoReorder(plan, reversed);
    expect(reordered).not.toBeNull();
    for (let index = 0; index < 7; index += 1) {
      expect(new Set(reordered!.days[index].items.map((item) => item.id)))
        .toEqual(new Set(plan.days[index].items.map((item) => item.id)));
      expect(reordered!.days[index].totalMinutes).toBe(plan.days[index].totalMinutes);
    }
    expect(applyCosmoReorder(plan, ids.slice(1))).toBeNull();
    expect(applyCosmoReorder(plan, [...ids.slice(1), ids[1]])).toBeNull();
    expect(applyCosmoReorder(plan, [...ids.slice(1), 'invented'])).toBeNull();
  });
});
