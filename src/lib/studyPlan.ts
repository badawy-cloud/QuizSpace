/**
 * Deterministic 7-day study planner for «مذاكرتي» (study hub).
 *
 * Pure TypeScript: no network, no clock reads of its own — the caller passes
 * the Cairo start date (see lib/cairoDate.ts) so the same inputs always
 * produce the same plan, on web and later in the app. Cosmo may only
 * REORDER the items this planner produced (see applyCosmoReorder); it can
 * never invent, drop or re-time an item.
 */

export type StudyMinutesPerDay = 30 | 60 | 90;
export type StudyItemKind = 'error-review' | 'quiz' | 'mock' | 'daily';

export interface StudyQuizRef {
  id: string;
  title: string;
  questionCount?: number;
  category?: string;
}

export interface StudyRecentResult {
  quizId: string;
  quizTitle: string;
  score: number;
  totalQuestions: number;
  createdAt: string;
}

export interface StudyPlanInput {
  minutesPerDay: StudyMinutesPerDay;
  /** Cairo calendar date `YYYY-MM-DD` the plan starts on (today). */
  startDate: string;
  /** Optional exam date `YYYY-MM-DD`; past/invalid values are ignored. */
  examDate?: string | null;
  ownQuizzes: StudyQuizRef[];
  bookmarkedQuizzes: StudyQuizRef[];
  recentResults: StudyRecentResult[];
  /** Unresolved rows in the member's error bank. */
  errorCount: number;
}

export interface StudyPlanItem {
  /** Stable across regenerations with the same inputs: `<date>:<kind>:<quizId|kind>`. */
  id: string;
  kind: StudyItemKind;
  title: string;
  minutes: number;
  quizId?: string;
}

export interface StudyPlanDay {
  date: string;
  totalMinutes: number;
  items: StudyPlanItem[];
}

export interface StudyPlan {
  startDate: string;
  minutesPerDay: StudyMinutesPerDay;
  examDate: string | null;
  /** Whole days from startDate to the exam, or null when no usable exam date. */
  daysUntilExam: number | null;
  days: StudyPlanDay[];
}

export const STUDY_MINUTES_OPTIONS: StudyMinutesPerDay[] = [30, 60, 90];

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

export function isStudyDateKey(value: unknown): value is string {
  if (typeof value !== 'string' || !DATE_RE.test(value)) return false;
  const parsed = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(parsed.getTime()) && parsed.toISOString().slice(0, 10) === value;
}

/** Add whole days to a `YYYY-MM-DD` key (UTC math on the key itself, zone-free). */
export function addStudyDays(dateKey: string, days: number): string {
  const parsed = new Date(`${dateKey}T00:00:00Z`);
  parsed.setUTCDate(parsed.getUTCDate() + days);
  return parsed.toISOString().slice(0, 10);
}

export function studyDaysBetween(fromKey: string, toKey: string): number {
  const from = new Date(`${fromKey}T00:00:00Z`).getTime();
  const to = new Date(`${toKey}T00:00:00Z`).getTime();
  return Math.round((to - from) / 86_400_000);
}

interface DayBudget {
  errorReview: number;
  quiz: number;
  mock: number;
  daily: number;
}

/**
 * How one day's minutes split. A mock exam only lands on some days
 * (see mockOnDay); on the other days its minutes fold into the quiz block,
 * so every day still totals exactly the chosen minutes.
 */
const BUDGETS: Record<StudyMinutesPerDay, DayBudget> = {
  30: { errorReview: 10, quiz: 15, mock: 0, daily: 5 },
  60: { errorReview: 15, quiz: 25, mock: 10, daily: 10 },
  90: { errorReview: 20, quiz: 35, mock: 25, daily: 10 },
};

function mockOnDay(dayIndex: number, daysUntilExam: number | null): boolean {
  // Exam week: a timed mock every other day, and never on the last day
  // before the exam (that day stays light: errors + daily only).
  if (daysUntilExam !== null && daysUntilExam <= 7) {
    if (dayIndex === daysUntilExam - 1) return false;
    if (dayIndex >= daysUntilExam) return false;
    return dayIndex % 2 === 1;
  }
  // No near exam: two mocks in the week, mid-week and at the end.
  return dayIndex === 2 || dayIndex === 6;
}

function isLightDay(dayIndex: number, daysUntilExam: number | null): boolean {
  return daysUntilExam !== null && daysUntilExam >= 1 && dayIndex === daysUntilExam - 1;
}

/**
 * Quiz pool in study order: weakest recent result first (that is what needs
 * the work), then the member's own quizzes, then bookmarks, each group in a
 * stable title/id order so regeneration never reshuffles.
 */
function orderedQuizPool(input: StudyPlanInput): StudyQuizRef[] {
  const byId = new Map<string, StudyQuizRef>();
  for (const quiz of [...input.ownQuizzes, ...input.bookmarkedQuizzes]) {
    if (quiz?.id && !byId.has(quiz.id)) byId.set(quiz.id, quiz);
  }
  const weakest = new Map<string, number>();
  for (const result of input.recentResults) {
    if (!result.quizId || result.totalQuestions <= 0) continue;
    const ratio = result.score / result.totalQuestions;
    const previous = weakest.get(result.quizId);
    if (previous === undefined || ratio < previous) weakest.set(result.quizId, ratio);
    // A quiz the member solved but neither owns nor saved still belongs in
    // the plan when it went badly — it is exactly what to redo.
    if (!byId.has(result.quizId) && ratio < 0.7) {
      byId.set(result.quizId, { id: result.quizId, title: result.quizTitle || 'اختبار' });
    }
  }
  const ownIds = new Set(input.ownQuizzes.map((quiz) => quiz.id));
  return [...byId.values()].sort((a, b) => {
    const weakA = weakest.get(a.id);
    const weakB = weakest.get(b.id);
    if (weakA !== undefined && weakB !== undefined && weakA !== weakB) return weakA - weakB;
    if (weakA !== undefined && weakB === undefined) return -1;
    if (weakA === undefined && weakB !== undefined) return 1;
    const ownA = ownIds.has(a.id) ? 0 : 1;
    const ownB = ownIds.has(b.id) ? 0 : 1;
    if (ownA !== ownB) return ownA - ownB;
    const byTitle = a.title.localeCompare(b.title, 'ar');
    return byTitle !== 0 ? byTitle : a.id.localeCompare(b.id);
  });
}

export function buildStudyPlan(input: StudyPlanInput): StudyPlan {
  const minutesPerDay = STUDY_MINUTES_OPTIONS.includes(input.minutesPerDay) ? input.minutesPerDay : 60;
  const startDate = isStudyDateKey(input.startDate) ? input.startDate : addStudyDays('1970-01-01', 0);
  const examDate = isStudyDateKey(input.examDate) && studyDaysBetween(startDate, input.examDate) >= 0
    ? input.examDate
    : null;
  const daysUntilExam = examDate ? studyDaysBetween(startDate, examDate) : null;
  const budget = BUDGETS[minutesPerDay];
  const pool = orderedQuizPool(input);
  const hasErrors = Number.isFinite(input.errorCount) && input.errorCount > 0;

  const days: StudyPlanDay[] = [];
  for (let dayIndex = 0; dayIndex < 7; dayIndex += 1) {
    const date = addStudyDays(startDate, dayIndex);
    const items: StudyPlanItem[] = [];
    const quiz = pool.length ? pool[dayIndex % pool.length] : undefined;
    const light = isLightDay(dayIndex, daysUntilExam);
    const withMock = !light && budget.mock > 0 && mockOnDay(dayIndex, daysUntilExam);

    // Error review leads the day when there is anything to review; without
    // errors those minutes go to the quiz block instead of a fake task.
    let quizMinutes = budget.quiz + (withMock ? 0 : budget.mock);
    if (hasErrors) {
      items.push({
        id: `${date}:error-review:error-review`,
        kind: 'error-review',
        title: 'راجع أخطاءك من بنك الأخطاء',
        minutes: budget.errorReview,
      });
    } else {
      quizMinutes += budget.errorReview;
    }

    if (light) {
      // The day before the exam: no new quiz, no mock. Errors (above) plus
      // a calm daily challenge carry the whole budget.
      items.push({
        id: `${date}:daily:daily`,
        kind: 'daily',
        title: 'تحدي اليوم — مراجعة خفيفة قبل الامتحان',
        minutes: minutesPerDay - items.reduce((sum, item) => sum + item.minutes, 0),
      });
    } else {
      items.push(quiz
        ? {
          id: `${date}:quiz:${quiz.id}`,
          kind: 'quiz',
          title: `حل اختبار «${quiz.title}»`,
          minutes: quizMinutes,
          quizId: quiz.id,
        }
        : {
          id: `${date}:quiz:quiz`,
          kind: 'quiz',
          title: 'حل اختبار من الاستكشاف',
          minutes: quizMinutes,
        });
      if (withMock) {
        const mockQuiz = pool.length ? pool[(dayIndex + 1) % pool.length] : undefined;
        items.push(mockQuiz && mockQuiz.id !== quiz?.id
          ? {
            id: `${date}:mock:${mockQuiz.id}`,
            kind: 'mock',
            title: `امتحان تجريبي بمؤقّت: «${mockQuiz.title}»`,
            minutes: budget.mock,
            quizId: mockQuiz.id,
          }
          : {
            id: `${date}:mock:mock`,
            kind: 'mock',
            title: 'امتحان تجريبي بمؤقّت',
            minutes: budget.mock,
          });
      }
      items.push({
        id: `${date}:daily:daily`,
        kind: 'daily',
        title: 'تحدي اليوم',
        minutes: budget.daily,
      });
    }

    days.push({ date, totalMinutes: items.reduce((sum, item) => sum + item.minutes, 0), items });
  }

  return { startDate, minutesPerDay, examDate, daysUntilExam, days };
}

/** Every item id in the plan, in day order — the set Cosmo must return whole. */
export function studyPlanItemIds(plan: StudyPlan): string[] {
  return plan.days.flatMap((day) => day.items.map((item) => item.id));
}

/**
 * Compact aggregate sent to Cosmo: counts, kinds and minutes only. No
 * question bodies, no answers, no titles of the member's own quizzes.
 */
export interface StudyPlanAggregate {
  minutesPerDay: StudyMinutesPerDay;
  daysUntilExam: number | null;
  errorCount: number;
  ownQuizCount: number;
  bookmarkedQuizCount: number;
  recentResultCount: number;
  weakResultCount: number;
  items: Array<{ id: string; date: string; kind: StudyItemKind; minutes: number }>;
}

export function buildStudyPlanAggregate(input: StudyPlanInput, plan: StudyPlan): StudyPlanAggregate {
  return {
    minutesPerDay: plan.minutesPerDay,
    daysUntilExam: plan.daysUntilExam,
    errorCount: Math.max(0, Math.floor(input.errorCount) || 0),
    ownQuizCount: input.ownQuizzes.length,
    bookmarkedQuizCount: input.bookmarkedQuizzes.length,
    recentResultCount: input.recentResults.length,
    weakResultCount: input.recentResults.filter(
      (result) => result.totalQuestions > 0 && result.score / result.totalQuestions < 0.7,
    ).length,
    items: plan.days.flatMap((day) => day.items.map((item) => ({
      id: item.id, date: day.date, kind: item.kind, minutes: item.minutes,
    }))),
  };
}

/** Stable short hash of the aggregate — the Cosmo cache key. */
export function studyPlanAggregateHash(aggregate: StudyPlanAggregate): string {
  const text = JSON.stringify(aggregate);
  let hash = 0x811c9dc5;
  for (let index = 0; index < text.length; index += 1) {
    hash ^= text.charCodeAt(index);
    hash = Math.imul(hash, 0x01000193);
  }
  return (hash >>> 0).toString(16).padStart(8, '0');
}

/**
 * Parse Cosmo's reply as STRICT JSON `{"order":["<item id>", ...]}`.
 * Anything else — prose, extra keys, non-string ids — returns null and the
 * caller keeps the deterministic order with an honest note.
 */
export function parseCosmoReorder(text: string): string[] | null {
  if (typeof text !== 'string') return null;
  const trimmed = text.trim().replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '').trim();
  let parsed: unknown;
  try {
    parsed = JSON.parse(trimmed);
  } catch {
    return null;
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
  const keys = Object.keys(parsed as Record<string, unknown>);
  if (keys.length !== 1 || keys[0] !== 'order') return null;
  const order = (parsed as { order: unknown }).order;
  if (!Array.isArray(order) || order.some((id) => typeof id !== 'string' || !id)) return null;
  return order as string[];
}

/**
 * Apply a Cosmo order only when it is an exact permutation of the plan's
 * item ids. Items never move between days (each day keeps its own items and
 * minute total); Cosmo's flat order only decides the sequence inside a day.
 * Returns null for any invalid order.
 */
export function applyCosmoReorder(plan: StudyPlan, order: string[]): StudyPlan | null {
  const expected = studyPlanItemIds(plan);
  if (order.length !== expected.length) return null;
  const seen = new Set(order);
  if (seen.size !== order.length) return null;
  if (expected.some((id) => !seen.has(id))) return null;
  const rank = new Map(order.map((id, index) => [id, index]));
  return {
    ...plan,
    days: plan.days.map((day) => ({
      ...day,
      items: [...day.items].sort((a, b) => (rank.get(a.id) ?? 0) - (rank.get(b.id) ?? 0)),
    })),
  };
}
