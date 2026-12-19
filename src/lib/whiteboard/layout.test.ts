import { describe, expect, it } from 'vitest';
import { assignStepGlyphs, dropLeaderArrows, layoutLesson, textBox } from './layout';
import { relayoutStoredLesson, validateAiLesson } from './lessonDrafts';
import { SAMPLE_LESSONS } from './sampleLessons';
import { canGenerateWhiteboardLesson } from './access';

const lesson = (nodes: object[], lang = 'ar') => ({ schema_version: 1, id: 'l', title: 'T', lang, steps: [{ id: 's1', narration: 'شرح', nodes }] });
const t = (id: string, x: number, y: number, text: string, extra: object = {}) => ({ id, type: 'text', x, y, text, fontSize: 40, color: 'ink', align: 'center', ...extra });

describe('whiteboard layout checker', () => {
  it('keeps every built-in sample lesson free of problems', () => {
    for (const s of SAMPLE_LESSONS) expect(layoutLesson(s).problems).toEqual([]);
  });
  it('nudges overlapping text apart', () => {
    const r = validateAiLesson(lesson([t('a', 640, 300, 'السطر الأول من الشرح'), t('b', 640, 310, 'السطر الثاني من الشرح')]));
    expect(r.ok).toBe(true);
    const [a, b] = r.lesson!.steps[0].nodes;
    expect(b.y).toBeGreaterThan(a.y + 30);
    expect(r.warnings.some(w => w.includes('overlap'))).toBe(true);
  });
  it('removes an arrow that crosses text and rejects text running over a frame edge', () => {
    const arrow = { id: 'ar', type: 'arrow', x: 300, y: 300, x2: 900, y2: 300, color: 'ink' };
    const r = validateAiLesson(lesson([t('a', 640, 310, 'نص في الطريق'), arrow]));
    expect(r.ok).toBe(true);
    expect(r.lesson!.steps[0].nodes.some(n => n.type === 'arrow')).toBe(false);
    const box = { id: 'b', type: 'rectangle', x: 700, y: 200, w: 200, h: 300, color: 'ink' };
    const bad = validateAiLesson(lesson([box, t('c', 640, 350, 'نص طويل يعبر حافة الإطار تماما', { align: 'center' })]));
    expect(bad.ok).toBe(false);
  });
  it('lays a generated step out in two zones: drawings left, words on the right margin', () => {
    const sticker = { id: 's', type: 'sticker', x: 900, y: 300, w: 150, h: 150, name: 'cloud', keyword: 'cloud', color: 'ink' };
    const r = validateAiLesson(lesson([
      t('h', 640, 100, 'كيف يتكون السحاب؟', { fontSize: 72, color: 'primary' }),
      t('a', 1180, 360, 'البخار يبرد في السماء', { align: 'start' }),
      t('b', 1180, 430, 'يتكثف حول ذرات الغبار', { align: 'start' }),
      sticker,
    ]), undefined, { generated: true });
    expect(r.ok).toBe(true);
    const nodes = r.lesson!.steps[0].nodes;
    const s = nodes.find(n => n.type === 'sticker')!;
    expect(s.w!).toBeGreaterThanOrEqual(300);
    expect(s.x).toBeGreaterThanOrEqual(40);
    expect(s.x + s.w!).toBeLessThanOrEqual(470);
    expect(nodes.find(n => n.id === 'h')!.x).toBe(825);
    for (const b of nodes.filter(n => n.type === 'text' && n.align === 'start')) expect(b.x).toBe(1180);
  });
  it('stacks two drawings in the left column and keeps only two', () => {
    const mk = (id: string, y: number) => ({ id, type: 'sticker', x: 900, y, w: 150, h: 150, name: 'cloud', keyword: 'cloud', color: 'ink' });
    const r = validateAiLesson(lesson([
      t('h', 640, 100, 'دورة الماء', { fontSize: 72, color: 'primary' }),
      t('a', 1180, 360, 'البخار يبرد في السماء', { align: 'start' }),
      t('b', 1180, 430, 'يتكثف حول ذرات الغبار', { align: 'start' }),
      mk('s1', 200), mk('s2', 400), mk('s3', 600),
    ]), undefined, { generated: true });
    expect(r.ok).toBe(true);
    const draws = r.lesson!.steps[0].nodes.filter(n => n.type === 'sticker');
    expect(draws).toHaveLength(2);
    for (const d of draws) expect(d.x + d.w!).toBeLessThanOrEqual(470);
    expect(draws[0].y + draws[0].h!).toBeLessThan(draws[1].y);
  });
  it('drops a pointer that runs from a drawing to a line of text', () => {
    const nodes = [
      t('h', 640, 100, 'كيف يتكون السحاب؟', { fontSize: 72, color: 'primary' }),
      t('a', 1180, 360, 'البخار يبرد في السماء', { align: 'start', fontSize: 52 }),
      { id: 's', type: 'sticker', x: 120, y: 300, w: 220, h: 220, name: 'cloud', color: 'ink' },
      { id: 'ar', type: 'arrow', x: 350, y: 400, x2: 950, y2: 400, color: 'ink' },
    ];
    const fixes: string[] = [];
    const out = dropLeaderArrows(nodes as never, true, fixes, 'step 1');
    expect(out.some(n => n.type === 'arrow')).toBe(false);
    expect(fixes.join(' ')).toContain('pointer');
  });
  it('keeps a short connector between two labelled shapes', () => {
    const nodes = [
      { id: 'b1', type: 'rectangle', x: 200, y: 300, w: 200, h: 120, text: 'فقاريات', color: 'ink' },
      { id: 'b2', type: 'rectangle', x: 700, y: 300, w: 200, h: 120, text: 'لافقاريات', color: 'ink' },
      { id: 'ar', type: 'arrow', x: 410, y: 360, x2: 690, y2: 360, color: 'ink' },
      t('a', 1180, 600, 'المملكة الحيوانية تنقسم قسمين', { align: 'start', fontSize: 40 }),
    ];
    const out = dropLeaderArrows(nodes as never, true, [], 'step 1');
    expect(out.some(n => n.type === 'arrow')).toBe(true);
  });
  it('shrinks text that would clip and keeps it inside the board', () => {
    const r = validateAiLesson(lesson([t('a', 1200, 300, 'نص طويل جدا جدا جدا جدا جدا يتجاوز عرض السبورة بكثير', { align: 'start', fontSize: 60 })]));
    expect(r.ok).toBe(true);
    const box = textBox(r.lesson!.steps[0].nodes[0], true);
    expect(box.x0).toBeGreaterThanOrEqual(0);
    expect(box.x1).toBeLessThanOrEqual(1280);
  });
  it('never joins two source lines onto one line', () => {
    const two = 'زيادة المقاومة ← نقص التيار\nزيادة الجهد ← زيادة التيار';
    const r = validateAiLesson(lesson([t('a', 640, 320, two, { fontSize: 56 })]));
    expect(r.ok).toBe(true);
    const nodes = r.lesson!.steps[0].nodes;
    expect(nodes.map(n => n.text)).toEqual(['زيادة المقاومة ← نقص التيار', 'زيادة الجهد ← زيادة التيار']);
    expect(nodes[1].y).toBeGreaterThan(nodes[0].y + 40);
  });
  it('keeps bullet lines apart and shrinks a single long item instead of merging', () => {
    const items = ['• الجهد يقاس بالفولت', '• التيار يقاس بالأمبير', '• المقاومة تقاس بالأوم'].join('\n');
    const r = validateAiLesson(lesson([t('a', 1200, 200, items, { align: 'start', fontSize: 60 })]));
    expect(r.ok).toBe(true);
    const nodes = r.lesson!.steps[0].nodes;
    expect(nodes).toHaveLength(3);
    const ys = nodes.map(n => n.y);
    expect(ys[1]).toBeGreaterThan(ys[0]);
    expect(ys[2]).toBeGreaterThan(ys[1]);
  });
  it('moves the anchor instead of wrapping a line that fits the board', () => {
    const r = validateAiLesson(lesson([t('a', 180, 300, 'مستمر: اتجاه واحد', { align: 'start', fontSize: 60 })]));
    expect(r.ok).toBe(true);
    const nodes = r.lesson!.steps[0].nodes;
    expect(nodes).toHaveLength(1);
    const box = textBox(nodes[0], true);
    expect(box.x0).toBeGreaterThanOrEqual(24);
    expect(box.x1).toBeLessThanOrEqual(1256);
  });
  it('centres the body under the heading instead of leaving it on one edge', () => {
    const r = validateAiLesson(lesson([
      t('h', 640, 110, 'خلاصة', { align: 'center', fontSize: 60 }),
      t('a', 180, 300, 'التيار المستمر', { align: 'start', fontSize: 60 }),
      t('b', 180, 460, 'المتردد', { align: 'start', fontSize: 60 }),
    ]));
    expect(r.ok).toBe(true);
    const out = r.lesson!.steps[0].nodes;
    const boxes = ['a', 'b'].map(id => textBox(out.find(n => n.id === id)!, true));
    const centre = (Math.min(...boxes.map(b => b.x0)) + Math.max(...boxes.map(b => b.x1))) / 2;
    expect(Math.abs(centre - 640)).toBeLessThan(60);
    expect(out.find(n => n.id === 'h')!.x).toBe(640);
  });
  it('a drawing parked at the far edge does not stop the body being centred', () => {
    const icon = { id: 'i1', type: 'icon', x: 1120, y: 300, w: 110, h: 110, name: 'atom', color: 'ink' };
    const r = validateAiLesson(lesson([
      t('h', 640, 110, 'خلاصة', { align: 'center', fontSize: 60 }),
      t('a', 180, 320, 'التيار المستمر', { align: 'start', fontSize: 60 }),
      icon,
    ]));
    expect(r.ok).toBe(true);
    const out = r.lesson!.steps[0].nodes;
    const body = textBox(out.find(n => n.id === 'a')!, true);
    expect(Math.abs((body.x0 + body.x1) / 2 - 640)).toBeLessThan(90);
  });
  it('brings a drawing next to the line it illustrates', () => {
    const icon = { id: 'i1', type: 'icon', x: 1080, y: 90, w: 120, h: 120, name: 'heart', color: 'ink' };
    const r = validateAiLesson(lesson([t('a', 640, 400, 'القلب يضخ الدم', { align: 'center', fontSize: 60 }), icon]));
    expect(r.ok).toBe(true);
    const nodes = r.lesson!.steps[0].nodes;
    const tb = textBox(nodes.find(n => n.type === 'text')!, true);
    const ic = nodes.find(n => n.type === 'icon')!;
    const cx = ic.x + 60; const cy = ic.y + 60;
    const dist = Math.max(0, tb.x0 - cx, cx - tb.x1, tb.y0 - cy, cy - tb.y1);
    expect(dist).toBeLessThan(170);
  });
  it('puts a drawing beside its own line, not the nearest one', () => {
    // The atom follows "متردد: يتبدل" but the heading is geometrically closer to where it was drawn.
    const nodes = [
      t('h', 640, 120, 'خلاصة', { align: 'center', fontSize: 60 }),
      t('a', 640, 300, 'مستمر: اتجاه واحد', { align: 'start', fontSize: 60 }),
      { id: 'i1', type: 'icon', x: 1100, y: 180, w: 120, h: 120, name: 'atom', color: 'ink' },
      t('b', 640, 470, 'متردد: يتبدل', { align: 'center', fontSize: 60 }),
    ];
    const r = validateAiLesson(lesson(nodes));
    expect(r.ok).toBe(true);
    const out = r.lesson!.steps[0].nodes;
    const ic = out.find(n => n.type === 'icon')!;
    const own = textBox(out.find(n => n.id === 'a')!, true);
    const cy = ic.y + 60;
    expect(cy).toBeGreaterThan(own.y0 - 60);
    expect(cy).toBeLessThan(own.y1 + 90);
  });
  it('rejects lessons that cannot be separated', () => {
    const nodes = Array.from({ length: 9 }, (_, i) => t(`n${i}`, 640, 640, `سطر رقم ${i} طويل نوعا ما`, { fontSize: 60 }));
    const r = validateAiLesson(lesson(nodes));
    expect(r.ok).toBe(false);
    expect(r.errors.length).toBeGreaterThan(0);
  });
  it('flags free text that straddles a shape edge but allows labels inside it', () => {
    const shape = { id: 'r', type: 'rectangle', x: 400, y: 300, w: 300, h: 100, color: 'ink' };
    expect(validateAiLesson(lesson([shape, t('a', 550, 360, 'داخل', { fontSize: 30 })])).ok).toBe(true);
    expect(validateAiLesson(lesson([shape, t('b', 760, 360, 'نص يعبر الحافة عبر', { fontSize: 40 })])).ok).toBe(false);
  });
});

describe('whiteboard AI access', () => {
  it('allows only gold and diamond plans', () => {
    expect(canGenerateWhiteboardLesson(true, 'Gold')).toBe(true);
    expect(canGenerateWhiteboardLesson(true, 'الباقة الماسية')).toBe(true);
    expect(canGenerateWhiteboardLesson(true, 'Silver')).toBe(false);
    expect(canGenerateWhiteboardLesson(false, 'Diamond')).toBe(false);
    expect(canGenerateWhiteboardLesson(undefined, undefined)).toBe(false);
  });
});

import { validateBranchStep } from './lessonDrafts';
import { validateLesson } from './lessonSchema';

describe('branch steps (learner questions)', () => {
  const base = validateLesson(lesson([t('title', 640, 90, 'عنوان الدرس'), t('a', 640, 300, 'الفكرة الأساسية هنا', { fontSize: 44 })])).lesson!;
  const branch = (nodes: object[]) => ({ id: 'q1', title: 'إجابتك', narration: 'شرح السؤال', nodes });

  it('adds a continuing branch that keeps the board and avoids existing text', () => {
    const r = validateBranchStep(branch([t('n1', 640, 305, 'نص جديد فوق القديم', { fontSize: 44 }), t('n2', 640, 520, 'مثال جديد')]), base, 0);
    expect(r.ok).toBe(true);
    expect(r.step).toMatchObject({ continues: true, branch: true });
    expect(r.step!.id).toMatch(/^q-/);
    const moved = r.step!.nodes[0];
    expect(moved.y).toBeGreaterThan(330);
  });
  it('rejects unsafe or broken branch output with the same validator', () => {
    expect(validateBranchStep({ id: 'x', narration: 'a', nodes: [{ id: 'n', type: 'iframe', x: 1, y: 1 }] }, base, 0).ok).toBe(false);
    expect(validateBranchStep('nope', base, 0).ok).toBe(false);
  });
  it('answers on a fresh board when the carried board has no room left', () => {
    // A nearly full board: stacked big texts from top to bottom.
    const full = validateLesson(lesson([
      t('h', 640, 30, 'عنوان الدرس المكتوب بالكامل هنا', { fontSize: 44 }),
      t('a', 640, 115, 'السطر الأول من الشرح الطويل نسبيًا', { fontSize: 44 }),
      t('b', 640, 200, 'السطر الثاني من الشرح الطويل نسبيًا', { fontSize: 44 }),
      t('c', 640, 285, 'السطر الثالث من الشرح الطويل نسبيًا', { fontSize: 44 }),
      t('d', 640, 370, 'السطر الرابع من الشرح الطويل نسبيًا', { fontSize: 44 }),
      t('e', 640, 455, 'السطر الخامس من الشرح الطويل نسبيًا', { fontSize: 44 }),
      t('f', 640, 540, 'السطر السادس من الشرح الطويل نسبيًا', { fontSize: 44 }),
      t('g', 640, 625, 'السطر السابع من الشرح الطويل نسبيًا', { fontSize: 44 }),
    ])).lesson!;
    const r = validateBranchStep(branch([
      t('n1', 640, 100, 'إجابة السؤال سطر أول', { fontSize: 36 }),
      t('n2', 640, 300, 'إجابة السؤال سطر ثان', { fontSize: 36 }),
    ]), full, 0);
    expect(r.ok).toBe(true);
    expect(r.step!.continues).toBeFalsy();
    expect(r.warnings.some(w => w.includes('fresh board'))).toBe(true);
  });
});

describe('AI lesson repair', () => {
  const step = (id: string, nodes: unknown, narration: unknown = 'شرح') => ({ id, title: 't', narration, nodes });
  const text = { id: 'n1', type: 'text', x: 640, y: 120, text: 'عنوان', fontSize: 40, color: 'primary', align: 'center' };
  const base = (steps: unknown[]) => ({ schema_version: 1, id: 'x', title: 'درس', lang: 'ar', steps });

  it('draws a sticker that carries an icon name as that icon', () => {
    const r = validateAiLesson(base([step('s1', [text, { id: 'n2', type: 'sticker', x: 500, y: 280, w: 200, h: 200, name: 'plant' }])]));
    expect(r.ok).toBe(true);
    const icon = r.lesson!.steps[0].nodes.find(n => n.id === 'n2');
    expect(icon?.type).toBe('icon');
    expect(icon?.name).toBe('plant');
  });

  it('keeps the good steps when one of four or more is malformed', () => {
    const good = (i: number) => step(`s${i}`, [text]);
    const r = validateAiLesson(base([good(1), step('s2', 'oops'), good(3), good(4), good(5)]));
    expect(r.ok).toBe(true);
    expect(r.lesson!.steps).toHaveLength(4);
    expect(r.warnings.join(' ')).toContain('malformed');
  });

  it('still rejects a lesson with too few good steps', () => {
    const r = validateAiLesson(base([step('s1', [text]), step('s2', 'oops'), step('s3', 'oops'), step('s4', [text])]));
    expect(r.ok).toBe(false);
  });
});

describe('sticker order and arrow snapping', () => {
  const t = (id: string, x: number, y: number, text: string) => ({ id, type: 'text', x, y, text, fontSize: 32, color: 'ink', align: 'start' }) as never;
  it('moves a sticker right after the nearest text', async () => {
    const { orderStickersWithText } = await import('./layout');
    const nodes = [t('a', 900, 100, 'one'), t('b', 900, 400, 'two'), { id: 's1', type: 'sticker', name: 'x', x: 900, y: 340, w: 80, h: 80 } as never];
    expect(orderStickersWithText(nodes, true).map((n: { id: string }) => n.id)).toEqual(['a', 'b', 's1']);
    const nodes2 = [t('a', 900, 100, 'one'), t('b', 900, 400, 'two'), { id: 's1', type: 'sticker', name: 'x', x: 900, y: 120, w: 80, h: 80 } as never];
    expect(orderStickersWithText(nodes2, true).map((n: { id: string }) => n.id)).toEqual(['a', 's1', 'b']);
  });
  it('snaps arrow ends onto nearby elements', async () => {
    const { snapArrows } = await import('./layout');
    const nodes = [
      { id: 'r1', type: 'rectangle', x: 100, y: 100, w: 200, h: 80, color: 'ink' },
      { id: 'r2', type: 'rectangle', x: 600, y: 100, w: 200, h: 80, color: 'ink' },
      { id: 'ar', type: 'arrow', x: 340, y: 150, x2: 560, y2: 150, color: 'ink' },
    ] as never[];
    const a = snapArrows(nodes, false).find((n: { id: string }) => n.id === 'ar') as { x: number; x2: number };
    expect(a.x).toBe(310); expect(a.x2).toBe(590);
  });
});

describe('Arabic line breaking, formulas and correction strokes', () => {
  const step = (nodes: object[]) => ({ schema_version: 1, id: 'l', title: 'T', lang: 'ar', steps: [{ id: 's1', narration: 'شرح', nodes }] });

  it('wraps only between words: no Arabic word is ever cut', () => {
    const long = 'زيادة الجهد تزيد التيار عندما تبقى المقاومة ثابتة والمقاومة الصحيح الأمبير';
    const r = validateAiLesson(step([{ id: 'a', type: 'text', x: 1200, y: 300, text: long, fontSize: 88, color: 'ink', align: 'start' }]));
    expect(r.ok).toBe(true);
    const lines = r.lesson!.steps[0].nodes.filter(n => n.type === 'text').map(n => n.text);
    expect(lines.length).toBeGreaterThan(1);
    // Same words, in the same order, nothing split.
    expect(lines.join(' ')).toBe(long);
    const words = new Set(long.split(' '));
    for (const line of lines) for (const word of line.split(' ')) expect(words.has(word)).toBe(true);
  });

  it('keeps a formula on one line instead of breaking it', () => {
    const r = validateAiLesson(step([{ id: 'a', type: 'text', x: 640, y: 120, text: 'قانون أوم: V = I × R', fontSize: 88, color: 'primary', align: 'center' }]));
    expect(r.ok).toBe(true);
    const texts = r.lesson!.steps[0].nodes.filter(n => n.type === 'text');
    expect(texts).toHaveLength(1);
    expect(texts[0].text).toContain('V = I × R');
  });

  it('draws a stroke that crosses words along the baseline it marks', () => {
    const line = { id: 'l', type: 'line', x: 300, y: 250, x2: 1000, y2: 400, color: 'danger' };
    const r = validateAiLesson(step([{ id: 'a', type: 'text', x: 640, y: 300, text: 'المقاومة الصحيح: الأمبير', fontSize: 60, color: 'ink', align: 'center' }, line]));
    expect(r.ok).toBe(true);
    const drawn = r.lesson!.steps[0].nodes.find(n => n.id === 'l') as { x: number; y: number; x2: number; y2: number };
    expect(drawn).toBeTruthy();
    expect(drawn.y).toBe(drawn.y2);
    expect(drawn.y).toBeGreaterThan(300);
    expect(drawn.y).toBeLessThan(300 + 60 * 0.6);
    expect(Math.abs(drawn.x2 - drawn.x)).toBeGreaterThan(200);
  });

  it('draws a lone arrow character as a real arrow', () => {
    const r = validateAiLesson(step([
      { id: 'a', type: 'text', x: 900, y: 300, text: 'زيادة', fontSize: 60, color: 'ink', align: 'start' },
      { id: 'b', type: 'text', x: 770, y: 300, text: '→', fontSize: 60, color: 'ink', align: 'start' },
      { id: 'c', type: 'text', x: 740, y: 300, text: 'التيار', fontSize: 60, color: 'ink', align: 'start' },
    ]));
    expect(r.ok).toBe(true);
    const nodes = r.lesson!.steps[0].nodes;
    expect(nodes.some(n => n.type === 'arrow')).toBe(true);
    expect(nodes.some(n => n.type === 'text' && n.text === '→')).toBe(false);
  });

  it('anchors each drawing to the line its own coordinates point at, not to the last line written', () => {
    const saved = {
      schema_version: 1 as const, id: 'ai-photosynthesis', title: 'البناء الضوئي', lang: 'ar' as const,
      canvas: { width: 1280, height: 720 },
      steps: [{ id: 's5', narration: 'شرح', nodes: [
        { id: 'n1', type: 'text' as const, x: 640, y: 90, text: 'خلاصة', fontSize: 48, color: 'primary' as const, align: 'center' as const },
        { id: 'n2', type: 'text' as const, x: 219, y: 200, text: 'النبتة تصنع طعامها', fontSize: 22, color: 'ink' as const, align: 'start' as const },
        { id: 'n3', type: 'text' as const, x: 219, y: 280, text: 'باستخدام ضوء الشمس', fontSize: 22, color: 'ink' as const, align: 'start' as const },
        { id: 'n4', type: 'text' as const, x: 319, y: 360, text: 'والماء وثاني أكسيد الكربون.', fontSize: 22, color: 'ink' as const, align: 'start' as const },
        { id: 'n5', type: 'text' as const, x: 233, y: 460, text: 'تنتج سكرا وأكسجينا.', fontSize: 22, color: 'ink' as const, align: 'start' as const },
        { id: 'n6', type: 'sticker' as const, x: 900, y: 250, w: 160, h: 160, name: 'bulb', color: 'ink' as const },
        { id: 'n7', type: 'sticker' as const, x: 700, y: 420, w: 100, h: 100, name: 'bulb', color: 'ink' as const },
      ] }],
      metadata: { source: 'ai' as const, status: 'reviewed' as const, createdAt: '2026-12-01T00:00:00Z' },
    };
    const out = relayoutStoredLesson(saved as never);
    const nodes = out.steps[0].nodes;
    const pick = (id: string) => nodes.find(n => n.id === id)!;
    const top = (id: string) => pick(id).y;
    const baseline = (id: string) => pick(id).y;
    // n6 was written at y 250, next to the second line; n7 at y 420, next to the last one.
    expect(Math.abs(top('n6') - baseline('n3'))).toBeLessThan(Math.abs(top('n6') - baseline('n5')));
    expect(Math.abs(top('n7') - baseline('n5'))).toBeLessThan(Math.abs(top('n7') - baseline('n2')));
  });

  it('puts every body line on one margin, so the block reads laid out instead of scattered', () => {
    const saved = {
      schema_version: 1 as const, id: 'ai-ragged', title: 'البناء الضوئي', lang: 'ar' as const,
      canvas: { width: 1280, height: 720 },
      steps: [{ id: 's', narration: 'شرح', nodes: [
        { id: 'h', type: 'text' as const, x: 640, y: 90, text: 'خلاصة', fontSize: 48, color: 'primary' as const, align: 'center' as const },
        { id: 'a', type: 'text' as const, x: 219, y: 200, text: 'النبتة تصنع طعامها', fontSize: 22, color: 'ink' as const, align: 'start' as const },
        { id: 'b', type: 'text' as const, x: 219, y: 280, text: 'باستخدام ضوء الشمس', fontSize: 22, color: 'ink' as const, align: 'start' as const },
        { id: 'c', type: 'text' as const, x: 319, y: 360, text: 'والماء وثاني أكسيد الكربون', fontSize: 22, color: 'ink' as const, align: 'start' as const },
        { id: 'd', type: 'text' as const, x: 233, y: 460, text: 'تنتج سكرا وأكسجينا', fontSize: 22, color: 'ink' as const, align: 'start' as const },
      ] }],
      metadata: { source: 'ai' as const, status: 'reviewed' as const, createdAt: '2026-12-01T00:00:00Z' },
    };
    const out = relayoutStoredLesson(saved as never);
    const xs = out.steps[0].nodes.filter(n => n.align === 'start').map(n => Math.round(n.x));
    expect(new Set(xs).size).toBe(1);
  });

  it('separates two body lines the writer put on one baseline instead of printing them over each other', () => {
    const saved = {
      schema_version: 1 as const, id: 'ai-merged', title: 'دورة الماء', lang: 'ar' as const,
      canvas: { width: 1280, height: 720 },
      steps: [{ id: 's', narration: 'شرح', nodes: [
        { id: 'h', type: 'text' as const, x: 640, y: 90, text: 'دورة الماء', fontSize: 48, color: 'primary' as const, align: 'center' as const },
        { id: 'a', type: 'text' as const, x: 900, y: 240, text: 'البحيرات', fontSize: 24, color: 'ink' as const, align: 'start' as const },
        { id: 'b', type: 'text' as const, x: 902, y: 241, text: 'والماء يعود إلى الأنهار', fontSize: 24, color: 'ink' as const, align: 'start' as const },
      ] }],
      metadata: { source: 'ai' as const, status: 'reviewed' as const, createdAt: '2026-12-01T00:00:00Z' },
    };
    const out = relayoutStoredLesson(saved as never);
    const nodes = out.steps[0].nodes;
    const a = nodes.find(n => n.text === 'البحيرات')!;
    const b = nodes.find(n => n.text === 'والماء يعود إلى الأنهار')!;
    expect(Math.abs(a.y - b.y)).toBeGreaterThan(24);
  });

  it('puts an Arabic body block on the right margin with the picture in the left gutter', () => {
    const saved = {
      schema_version: 1 as const, id: 'ai-gutter', title: 'دورة الماء', lang: 'ar' as const,
      canvas: { width: 1280, height: 720 },
      steps: [{ id: 's', narration: 'شرح', nodes: [
        { id: 'h', type: 'text' as const, x: 640, y: 90, text: 'التبخر', fontSize: 48, color: 'primary' as const, align: 'center' as const },
        { id: 'a', type: 'text' as const, x: 845, y: 200, text: 'الشمس تسخن الماء', fontSize: 34, color: 'ink' as const, align: 'start' as const },
        { id: 'b', type: 'text' as const, x: 845, y: 300, text: 'يتحول إلى بخار', fontSize: 34, color: 'ink' as const, align: 'start' as const },
        { id: 'c', type: 'sticker' as const, x: 900, y: 250, w: 100, h: 100 },
      ] }],
      metadata: { source: 'ai' as const, status: 'reviewed' as const, createdAt: '2026-12-01T00:00:00Z' },
    };
    const out = relayoutStoredLesson(saved as never);
    const nodes = out.steps[0].nodes;
    const body = nodes.filter(n => n.type === 'text' && n.align === 'start');
    const sticker = nodes.find(n => n.type === 'sticker')!;
    expect(Math.min(...body.map(n => n.x))).toBeGreaterThan(1000);
    expect(sticker.x).toBeLessThan(500);
  });

  it('brings oversized body type down to the board scale and keeps the heading size', () => {
    const saved = {
      schema_version: 1 as const, id: 'ai-bigtype', title: 'دورة الماء', lang: 'ar' as const,
      canvas: { width: 1280, height: 720 },
      steps: [{ id: 's', narration: 'شرح', nodes: [
        { id: 'h', type: 'text' as const, x: 640, y: 100, text: 'من السائل إلى البخار', fontSize: 60, color: 'primary' as const, align: 'center' as const, raw: { x: 640, y: 100, fontSize: 60 } },
        { id: 'a', type: 'text' as const, x: 1200, y: 200, text: 'الشمس تسخن الماء', fontSize: 60, color: 'ink' as const, align: 'start' as const, raw: { x: 1200, y: 200, fontSize: 60 } },
        { id: 'b', type: 'text' as const, x: 1200, y: 300, text: 'يتحول إلى بخار مائي', fontSize: 60, color: 'ink' as const, align: 'start' as const, raw: { x: 1200, y: 300, fontSize: 60 } },
        { id: 'c', type: 'text' as const, x: 1200, y: 400, text: 'يتكون السحاب', fontSize: 60, color: 'ink' as const, align: 'start' as const, raw: { x: 1200, y: 400, fontSize: 60 } },
      ] }],
      metadata: { source: 'ai' as const, status: 'reviewed' as const, createdAt: '2026-12-01T00:00:00Z' },
    };
    const out = relayoutStoredLesson(saved as never);
    const nodes = out.steps[0].nodes;
    const body = nodes.filter(n => n.align === 'start');
    const heading = nodes.find(n => n.align === 'center')!;
    expect(Math.max(...body.map(n => n.fontSize!))).toBeLessThanOrEqual(34);
    expect(heading.fontSize!).toBeGreaterThan(48);
    const gap = Math.abs(body[1].y - body[0].y);
    expect(gap).toBeLessThan(100);
  });

  it('sizes a generated step from how many lines it has and puts the block on the reading margin', () => {
    const four = validateAiLesson({
      schema_version: 1, id: 'x', title: 'دورة الماء', lang: 'ar',
      steps: [{ id: 's', title: 'التبخر', narration: 'شرح', nodes: [
        { id: 'h', type: 'text', x: 640, y: 100, text: 'التبخر', fontSize: 96, color: 'primary', align: 'center' },
        { id: 'a', type: 'text', x: 700, y: 200, text: 'الشمس تسخن الماء', fontSize: 96, color: 'ink', align: 'start' },
        { id: 'b', type: 'text', x: 700, y: 300, text: 'يتحول إلى بخار ماء', fontSize: 96, color: 'ink', align: 'start' },
        { id: 'c', type: 'text', x: 700, y: 400, text: 'يصعد البخار ويبرد', fontSize: 96, color: 'ink', align: 'start' },
        { id: 'd', type: 'text', x: 700, y: 500, text: 'تتكون الغيوم من قطرات', fontSize: 96, color: 'ink', align: 'start' },
      ] }],
    }, 'model-x', { generated: true });
    expect(four.ok).toBe(true);
    const nodes = four.lesson!.steps[0].nodes;
    const body = nodes.filter(n => n.align === 'start');
    const heading = nodes.find(n => n.align === 'center')!;
    // Smaller handwriting holds more text: four lines stay at the body cap, not at poster size.
    expect(Math.max(...body.map(n => n.fontSize!))).toBe(34);
    expect(heading.fontSize).toBe(68);
    expect(Math.min(...body.map(n => n.x))).toBe(1180);
  });
});

describe('assignStepGlyphs', () => {
  const step = (id: string, heading: string, lines: string[], drawing: string) => ({
    id, continues: false, nodes: [
      { id: `${id}-h`, type: 'text' as const, text: heading, x: 640, y: 120, w: 600, h: 60, align: 'center' as const },
      ...lines.map((t, i) => ({ id: `${id}-b${i}`, type: 'text' as const, text: t, x: 470, y: 220 + i * 60, w: 700, h: 50 })),
      { id: `${id}-d`, type: 'sticker' as const, name: drawing, keyword: drawing, x: 200, y: 300, w: 200, h: 200 },
    ],
  });

  it('draws each step from its own words and never repeats a glyph', () => {
    const lesson = {
      schema_version: 1 as const, lang: 'ar' as const, title: 'دورة الماء في الطبيعة',
      steps: [
        step('s1', 'التبخر', ['حرارة الشمس تبخر ماء البحر'], 'drop'),
        step('s2', 'التكاثف', ['بخار الماء يتكاثف في السماء'], 'drop'),
        step('s3', 'الهطول', ['المطر يتساقط على الأرض'], 'drop'),
        step('s4', 'التجمع', ['الماء يجري في الأنهار إلى البحر'], 'drop'),
        step('s5', 'النتيجة', ['دورة الماء تستمر بلا توقف'], 'drop'),
      ],
    };
    const fixes: string[] = [];
    const out = assignStepGlyphs(lesson as never, fixes);
    const glyphs = out.steps.map(s => s.nodes.find(n => n.type === 'sticker')?.name).filter((g): g is string => !!g);
    expect(glyphs.length).toBeGreaterThanOrEqual(3);
    expect(new Set(glyphs).size).toBe(glyphs.length);
    expect(glyphs[0]).toBe('drop');
    expect(glyphs[1]).toBe('cloud');
    expect(fixes.length).toBe(5);
  });
});

describe('a water lesson stays in its own subject', () => {
  it('never answers a water step with a chemistry flask, a book or a gear', () => {
    const mk = (id: string, heading: string, lines: string[]) => ({
      id, continues: false, nodes: [
        { id: `${id}-h`, type: 'text' as const, text: heading, x: 640, y: 120, w: 600, h: 60, align: 'center' as const },
        ...lines.map((t, i) => ({ id: `${id}-b${i}`, type: 'text' as const, text: t, x: 470, y: 220 + i * 60, w: 700, h: 50 })),
        { id: `${id}-d`, type: 'sticker' as const, name: 'flask', keyword: 'flask', x: 200, y: 300, w: 200, h: 200 },
        { id: `${id}-e`, type: 'sticker' as const, name: 'gear', keyword: 'gear', x: 200, y: 520, w: 120, h: 120 },
      ],
    });
    const lesson = {
      schema_version: 1 as const, lang: 'ar' as const, title: 'دورة الماء في الطبيعة',
      steps: [
        mk('s1', 'ما دورة الماء؟', ['رحلة مستمرة بين الأرض والسماء', 'تبدأ بحرارة الشمس']),
        mk('s2', 'التبخر والتكثف', ['الحرارة تحول الماء إلى بخار', 'البرودة تحول البخار إلى غيوم']),
        mk('s3', 'مثال محلول: رحلة قطرة', ['قطرة في البحيرة تسخنها الشمس', 'تسقط المطر وتعود إلى البحيرة']),
        mk('s4', 'خلاصة دورة الماء', ['تبخر ثم تكثف ثم الهطول ثم تدفق', 'دورة مستمرة بلا نهاية']),
      ],
    };
    const out = assignStepGlyphs(lesson as never, []);
    const glyphs = out.steps.flatMap(s => s.nodes.filter(n => n.type === 'sticker').map(n => n.name));
    const water = ['drop', 'rain', 'cloud', 'sun', 'cycle', 'tree'];
    for (const g of glyphs) expect(water).toContain(g);
    expect(new Set(glyphs).size).toBe(glyphs.length);
  });
});

describe('a lesson stitched from several sections', () => {
  const step = (id: string, heading: string, lines: string[]) => ({
    id, continues: false, nodes: [
      { id: `${id}-h`, type: 'text' as const, text: heading, x: 640, y: 120, w: 600, h: 60, align: 'center' as const },
      ...lines.map((t, i) => ({ id: `${id}-b${i}`, type: 'text' as const, text: t, x: 470, y: 220 + i * 60, w: 700, h: 50 })),
      { id: `${id}-d`, type: 'sticker' as const, name: 'drop', keyword: 'drop', x: 200, y: 300, w: 200, h: 200 },
    ],
  });

  it('never repeats a drawing across sections, and leaves a step blank when the subject is spent', () => {
    const lesson = {
      schema_version: 1 as const, lang: 'ar' as const, title: 'دورة الماء في الطبيعة',
      steps: [
        step('s1', 'ما دورة الماء؟', ['الماء يتحرك بين الأرض والسماء']),
        step('s2', 'التبخر', ['الشمس تسخن الماء فيتبخر']),
        step('s3', 'التكاثف', ['البخار يبرد في السماء فيتكاثف']),
        step('s4', 'السحاب', ['الغيوم تتجمع من بخار الماء']),
        step('s5', 'الهطول', ['المطر يتساقط من السحاب']),
        step('s6', 'الجريان', ['الماء يجري على الأرض إلى البحر']),
        step('s7', 'الدورة', ['ثم تبدأ الدورة من جديد']),
        step('s8', 'أثر الدورة', ['الدورة تحفظ الماء للحياة']),
        step('s9', 'الخلاصة', ['الماء لا ينفد لأنه يدور']),
      ],
    };
    const out = assignStepGlyphs(lesson as never, []);
    const glyphs = out.steps.flatMap(s => s.nodes.filter(n => n.type === 'sticker').map(n => n.name));
    // nine steps, one picture each at most, and never the same picture twice across sections
    expect(glyphs.length).toBeLessThanOrEqual(9);
    expect(new Set(glyphs).size).toBe(glyphs.length);
    for (const g of glyphs) expect(['drop', 'rain', 'cloud', 'sun', 'cycle']).toContain(g);
    // the later steps are not given a second picture of the same thing: they keep text only
    expect(glyphs.length).toBeLessThan(9);
  });
});
