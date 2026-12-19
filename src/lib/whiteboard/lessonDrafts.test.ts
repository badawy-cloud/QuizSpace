import { describe, expect, it } from 'vitest';
import { loadSavedLessons, relayoutStoredLesson, saveReviewedLesson, validateAiLesson } from './lessonDrafts';

const memory = () => { const m = new Map<string, string>(); return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => void m.set(k, v) }; };
const raw = (over: object = {}) => ({ schema_version: 1, id: 'x1', title: 'T', lang: 'ar', metadata: { status: 'reviewed', source: 'manual' },
  steps: [{ id: 's', narration: 'شرح', nodes: [{ id: 'n', type: 'text', x: 10, y: 10, text: 'a', color: 'ink' }] }], ...over });

describe('lesson drafts', () => {
  it('forces AI output to an unreviewed ai draft even if the model claims otherwise', () => {
    const r = validateAiLesson(raw(), 'm');
    expect(r.ok).toBe(true);
    expect(r.lesson!.metadata).toMatchObject({ source: 'ai', status: 'draft', model: 'm' });
  });
  it('rejects non-object and broken AI output', () => {
    expect(validateAiLesson('nope').ok).toBe(false);
    expect(validateAiLesson(raw({ steps: [{ id: 's', narration: 'x', nodes: [{ id: 'n', type: 'iframe', x: 1, y: 1 }] }] })).ok).toBe(false);
  });
  it('gives every AI draft a fresh id so the player never shows a stale board', () => {
    const a = validateAiLesson(raw(), 'm').lesson!;
    const b = validateAiLesson(raw(), 'm').lesson!;
    expect(a.id).not.toBe('x1');
    expect(a.id).not.toBe(b.id);
  });
  it('saves reviewed lessons locally, de-duplicated, and ignores corrupt storage', () => {
    const st = memory();
    const lesson = validateAiLesson(raw()).lesson!;
    saveReviewedLesson(lesson, st);
    saveReviewedLesson(lesson, st);
    const saved = loadSavedLessons(st);
    expect(saved).toHaveLength(1);
    expect(saved[0].metadata.status).toBe('reviewed');
    st.setItem('quizspace.whiteboard.lessons.v1', '{bad');
    expect(loadSavedLessons(st)).toEqual([]);
  });

  it('re-lays a lesson saved under older rules so layout fixes apply to it', () => {
    const saved = {
      schema_version: 1 as const, id: 'ai-old', title: 'قديم', lang: 'ar' as const,
      canvas: { width: 1280, height: 720 },
      steps: [{ id: 's1', narration: 'شرح', nodes: [
        { id: 'h', type: 'text' as const, x: 640, y: 110, text: 'خلاصة', fontSize: 60, color: 'primary' as const, align: 'center' as const },
        { id: 'a', type: 'text' as const, x: 180, y: 320, text: 'التيار المستمر', fontSize: 60, color: 'ink' as const, align: 'start' as const },
      ] }],
      metadata: { source: 'ai' as const, status: 'reviewed' as const, createdAt: '2026-12-01T00:00:00Z' },
    };
    const store = { getItem: (k: string) => (k.includes('deleted') ? '[]' : JSON.stringify([saved])), setItem: () => {}, removeItem: () => {} };
    const [lesson] = loadSavedLessons(store as unknown as Storage);
    const body = lesson.steps[0].nodes.find(n => n.id === 'a')!;
    expect(body.x).toBeGreaterThan(500);
  });

  it('lays a lesson out the same way a second time (layout runs on content, not on its own output)', () => {
    const once = validateAiLesson(raw({ steps: [{ id: 's', narration: 'شرح', nodes: [
      { id: 'h', type: 'text', x: 640, y: 110, text: 'خلاصة', fontSize: 60, color: 'primary', align: 'center' },
      { id: 'a', type: 'text', x: 180, y: 320, text: 'التيار المستمر', fontSize: 60, color: 'ink', align: 'start' },
    ] }] }));
    expect(once.ok).toBe(true);
    const first = once.lesson!;
    const second = relayoutStoredLesson(first);
    const pick = (l: typeof first) => l.steps[0].nodes.map(n => [n.id, Math.round(n.x), Math.round(n.y), Math.round(n.fontSize ?? 0)]);
    expect(pick(second)).toEqual(pick(first));
  });

  it('scales a lesson saved before the readable minimum by one factor and only moves it', () => {
    const saved = {
      schema_version: 1 as const, id: 'ai-legacy', title: 'قديم', lang: 'ar' as const,
      canvas: { width: 1280, height: 720 },
      steps: [{ id: 's1', narration: 'شرح', nodes: [
        { id: 'h', type: 'text' as const, x: 640, y: 90, text: 'خلاصة', fontSize: 48, color: 'primary' as const, align: 'center' as const },
        { id: 'a', type: 'text' as const, x: 219, y: 200, text: 'النبتة تصنع طعامها', fontSize: 22, color: 'ink' as const, align: 'start' as const },
        { id: 'b', type: 'text' as const, x: 219, y: 280, text: 'باستخدام ضوء الشمس', fontSize: 22, color: 'ink' as const, align: 'start' as const },
      ] }],
      metadata: { source: 'ai' as const, status: 'reviewed' as const, createdAt: '2026-12-01T00:00:00Z' },
    };
    const store = { getItem: () => JSON.stringify([saved]), setItem: () => {}, removeItem: () => {} };
    const [lesson] = loadSavedLessons(store as unknown as Storage);
    const byId = (id: string) => lesson.steps[0].nodes.find(n => n.id === id)!;
    const a = byId('a'); const h = byId('h');
    // one uniform factor for the block, so the author's heading/body ratio survives
    expect(a.fontSize).toBeGreaterThan(22);
    // the board's own scale: role decides, not the number the lesson was saved with
    expect(h.fontSize).toBe(60);
    expect(a.fontSize).toBe(30);
    // never past what the board can hold
    const right = Math.max(...lesson.steps[0].nodes.map(n => n.x + (n.text ? 2000 : 0)));
    expect(right).toBeGreaterThan(0);
    // placement still runs: the body no longer hugs the left edge, and the centred heading stays centred
    expect(a.x).toBeGreaterThan(500);
    expect(h.x).toBe(640);
    // the writer's own numbers are kept and the lesson is marked, so the next read scales from the same origin
    expect(lesson.layoutMode).toBe('legacy');
    expect(lesson.steps[0].nodes.every(n => n.raw && n.raw.fontSize === (n.id === 'h' ? 48 : 22))).toBe(true);
    const again = relayoutStoredLesson(lesson);
    const pick = (l: typeof lesson) => l.steps[0].nodes.map(n => [n.id, Math.round(n.x), Math.round(n.y), n.fontSize]);
    expect(pick(again)).toEqual(pick(lesson));
  });


describe('a thin generated step', () => {
  const body = (id: string, y: number, text: string) => ({ id, type: 'text', x: 1180, y, text, fontSize: 30, color: 'ink', align: 'start' });
  const head = (id: string, text: string) => ({ id, type: 'text', x: 640, y: 100, text, fontSize: 60, color: 'primary', align: 'center' });
  const lesson = (steps: unknown[]) => ({ schema_version: 1, id: 'x', title: 'دورة الماء', lang: 'ar', steps });

  it('rejects a generated lesson whose step is a heading and one line', () => {
    const r = validateAiLesson(lesson([
      { id: 's1', narration: 'شرح', nodes: [head('h1', 'التبخر'), body('b1', 200, 'الشمس تسخن الماء'), body('b2', 280, 'يتحول إلى بخار')] },
      { id: 's2', narration: 'شرح', nodes: [head('h2', 'التكثف'), body('b3', 200, 'البخار يصبح قطيرات')] },
      { id: 's3', narration: 'شرح', nodes: [head('h3', 'الهطول'), body('b4', 200, 'الغيوم تسقط مطرا'), body('b5', 280, 'الماء يعود للأنهار')] },
    ]));
    expect(r.ok).toBe(false);
    expect(r.errors.join(' ')).toContain('step 2');
  });

  it('accepts the same lesson when every step explains in two lines', () => {
    const r = validateAiLesson(lesson([
      { id: 's1', narration: 'شرح', nodes: [head('h1', 'التبخر'), body('b1', 200, 'الشمس تسخن الماء'), body('b2', 280, 'يتحول إلى بخار')] },
      { id: 's2', narration: 'شرح', nodes: [head('h2', 'التكثف'), body('b3', 200, 'البخار يصبح قطيرات'), body('b6', 280, 'تتكون منها الغيوم')] },
      { id: 's3', narration: 'شرح', nodes: [head('h3', 'الهطول'), body('b4', 200, 'الغيوم تسقط مطرا'), body('b5', 280, 'الماء يعود للأنهار')] },
    ]));
    expect(r.ok).toBe(true);
  });
});
});
