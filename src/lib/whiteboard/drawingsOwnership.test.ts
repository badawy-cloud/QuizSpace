import { describe, expect, it } from 'vitest';
import { GLYPHS, glyphCandidates } from './diagrams';
import { enforceDrawingSafety } from './layout';
import { validateAiLesson } from './lessonDrafts';
import type { WhiteboardLesson } from './lessonSchema';

const t = (id: string, x: number, y: number, text: string, extra: object = {}) => ({ id, type: 'text', x, y, text, fontSize: 40, color: 'ink', align: 'start', ...extra });
const head = (text: string) => t('h', 640, 100, text, { fontSize: 72, align: 'center', color: 'primary' });
const sticker = (id = 'st', x = 200, y = 200) => ({ id, type: 'sticker', x, y, w: 220, h: 220, name: 'bulb', keyword: 'bulb', color: 'ink' });
const arrow = (id = 'ar', x = 150, y = 300, x2 = 320, y2 = 300) => ({ id, type: 'arrow', x, y, x2, y2, color: 'primary' });

const build = (steps: object[], title = 'دورة الماء', lang = 'ar'): WhiteboardLesson | null => {
  const r = validateAiLesson({ schema_version: 1, id: 'l', title, lang, steps }, undefined, { generated: true });
  return r.ok ? r.lesson! : null;
};

const draws = (lesson: WhiteboardLesson, i: number) =>
  lesson.steps[i].nodes.filter(n => n.type === 'sticker' || n.type === 'icon').map(n => n.name);
const arrows = (lesson: WhiteboardLesson, i: number) => lesson.steps[i].nodes.filter(n => n.type === 'arrow');

describe('a drawing owns the arrow drawn for it', () => {
  it('takes the leader arrow with it when the intent rule removes the drawing', () => {
    const lesson = build([{
      id: 's1', narration: 'شرح', title: 'مثال: خطوة بخطوة',
      nodes: [head('مثال: خطوة بخطوة'), t('b', 900, 320, 'نبدأ من الحالة الأولى'), t('c', 900, 380, 'ثم الحالة الثانية'), sticker(), arrow()],
    }]);
    expect(lesson).not.toBeNull();
    expect(draws(lesson!, 0)).toEqual([]);
    expect(arrows(lesson!, 0)).toHaveLength(0);
  });

  it('takes the leader arrow with it when the layout has no room for a drawing', () => {
    const lesson = build([{
      id: 's1', narration: 'شرح', layout: 'columns',
      nodes: [head('المقارنة'), t('a', 1180, 300, 'التبخر: سائل إلى غاز'), t('b', 1180, 360, 'التكاثف: غاز إلى سائل'), sticker(), arrow()],
    }]);
    expect(lesson).not.toBeNull();
    expect(draws(lesson!, 0)).toEqual([]);
    expect(arrows(lesson!, 0)).toHaveLength(0);
  });

  it('keeps a connector that joins two labelled shapes when the step keeps its drawing', () => {
    const lesson = build([{
      id: 's1', narration: 'شرح',
      nodes: [
        head('أين يوجد الماء؟'), t('b', 900, 320, 'الماء في البحار والأنهار'), sticker(),
        { id: 'r1', type: 'rectangle', x: 200, y: 520, w: 160, h: 80, text: 'أ', color: 'ink' },
        { id: 'r2', type: 'rectangle', x: 700, y: 520, w: 160, h: 80, text: 'ب', color: 'ink' },
        arrow('ar', 370, 560, 690, 560),
      ],
    }]);
    expect(lesson).not.toBeNull();
    expect(draws(lesson!, 0)).toEqual(['drop']);
    expect(arrows(lesson!, 0)).toHaveLength(1);
  });
});

describe('a step says its point once', () => {
  it('drops a lead line that restates the bullets under it', () => {
    const lesson = build([{
      id: 's1', narration: 'شرح',
      nodes: [
        head('أين يوجد الماء؟'),
        t('lead', 640, 240, 'الماء موجود في البحار والأنهار والغيوم والمطر والثلج والجليد وبخار في الهواء.', { align: 'center' }),
        t('b1', 900, 320, 'الماء في البحار والأنهار'),
        t('b2', 900, 380, 'الماء في الغيوم والمطر'),
        t('b3', 900, 440, 'الماء في الثلج والجليد'),
        t('b4', 900, 500, 'الماء بخار في الهواء'),
      ],
    }]);
    expect(lesson).not.toBeNull();
    const texts = lesson!.steps[0].nodes.filter(n => n.type === 'text').map(n => n.text ?? '');
    expect(texts.some(x => x.startsWith('الماء موجود في البحار'))).toBe(false);
    expect(texts).toHaveLength(5); // the heading and the four bullets, nothing restating them
  });

  it('keeps a lead line that says something the bullets do not', () => {
    const lesson = build([{
      id: 's1', narration: 'شرح',
      nodes: [
        head('أين يوجد الماء؟'),
        t('lead', 640, 240, 'الماء يغطي ثلاثة أرباع سطح الأرض تقريبا.', { align: 'center' }),
        t('b1', 900, 320, 'الماء في البحار والأنهار'),
        t('b2', 900, 380, 'الماء في الغيوم والمطر'),
        t('b3', 900, 440, 'الماء في الثلج والجليد'),
      ],
    }]);
    expect(lesson).not.toBeNull();
    const texts = lesson!.steps[0].nodes.filter(n => n.type === 'text').map(n => n.text ?? '');
    expect(texts.some(x => x.startsWith('الماء يغطي'))).toBe(true);
  });
});

describe('the drawing follows the heading and the lesson subject', () => {
  const egypt = [
    {
      id: 's1', narration: 'شرح', title: 'مقدمة عن الحضارة المصرية',
      nodes: [head('مقدمة عن الحضارة المصرية'), t('a', 900, 300, 'نشأت على ضفاف النيل'), t('b', 900, 360, 'النيل وفر الماء والطين'), sticker()],
    },
    {
      id: 's2', narration: 'شرح', title: 'الأهرامات: إنجاز معماري',
      nodes: [head('الأهرامات: إنجاز معماري'), t('a', 900, 300, 'بنت كمقابر للملوك'), t('b', 900, 360, 'من ملايين الحجارة'), sticker('st2')],
    },
    {
      id: 's3', narration: 'شرح', title: 'مثال محلول: بناء هرم',
      nodes: [head('مثال محلول: بناء هرم'), t('a', 900, 300, 'الصف الأول: ١٠ مكعبات'), t('b', 900, 360, 'الثاني: ٩'), sticker('st3')],
    },
    {
      id: 's4', narration: 'شرح', title: 'خطأ شائع: الأهرامات بناها العبيد',
      nodes: [head('خطأ شائع: الأهرامات بناها العبيد'), t('a', 1180, 300, 'الخطأ: بناها العبيد'), t('b', 1180, 360, 'الصواب: بناها عمال مهرة'), sticker('st4')],
    },
    {
      id: 's5', narration: 'شرح', title: 'الكتابة الهيروغليفية',
      nodes: [head('الكتابة الهيروغليفية'), t('a', 900, 300, 'رموز carved على جدران المعابد'), t('b', 900, 360, 'إرث يؤثر في العالم اليوم'), sticker('st5')],
    },
  ];

  it('never draws a water drop in a history lesson', () => {
    const lesson = build(egypt, 'الحضارة المصرية القديمة');
    expect(lesson).not.toBeNull();
    const all = lesson!.steps.flatMap((_, i) => draws(lesson!, i));
    expect(all).not.toContain('drop');
    expect(all).not.toContain('rain');
  });

  it('draws the pyramid for the step whose heading names it', () => {
    const lesson = build(egypt, 'الحضارة المصرية القديمة');
    expect(draws(lesson!, 1)).toEqual(['pyramid']);
  });

  it('draws the hieroglyphs for the step whose heading names them', () => {
    const lesson = build(egypt, 'الحضارة المصرية القديمة');
    expect(draws(lesson!, 4)).toEqual(['hieroglyphs']);
  });

  it('draws the object an example names in its heading, and nothing for one that names none', () => {
    const withCup = build([{
      id: 's1', narration: 'شرح', title: 'مثال: كوب ماء على النافذة',
      nodes: [head('مثال: كوب ماء على النافذة'), t('a', 900, 300, 'كوب ماء تحت أشعة الشمس'), t('b', 900, 360, 'يبقى الكوب فارغا بعد أيام'), sticker()],
    }]);
    expect(draws(withCup!, 0)).toEqual(['cup']);

    const withNothing = build([{
      id: 's1', narration: 'شرح', title: 'مثال: خطوتان فقط',
      nodes: [head('مثال: خطوتان فقط'), t('a', 900, 300, 'نتركه ساعة كاملة'), t('b', 900, 360, 'ثم نقيس الفرق'), sticker()],
    }]);
    expect(draws(withNothing!, 0)).toEqual([]);
  });
});

describe('a word that names the step role is not an object', () => {
  it('draws nothing for «الفكرة» instead of a light bulb', () => {
    const lesson = build([{
      id: 's1', narration: 'شرح', title: 'الفكرة: التوحيد وتأسيس الحضارة',
      nodes: [head('الفكرة: التوحيد وتأسيس الحضارة'), t('a', 900, 300, 'الملك مينا وحد مصر'), t('b', 900, 360, 'نشأت دولة مركزية قوية'), sticker()],
    }], 'الحضارة المصرية القديمة');
    expect(draws(lesson!, 0)).toEqual([]);
  });

  it('draws the pyramid for «مثال: بناء هرم خوفو» instead of a leaf for «بناء»', () => {
    const lesson = build([{
      id: 's1', narration: 'شرح', title: 'مثال: بناء هرم خوفو',
      nodes: [head('مثال: بناء هرم خوفو'), t('a', 900, 300, '2.3 مليون حجر'), t('b', 900, 360, 'استغرق البناء 20 عاما'), sticker()],
    }], 'الحضارة المصرية القديمة');
    expect(draws(lesson!, 0)).toEqual(['pyramid']);
  });
});

describe('the four new glyphs', () => {
  it('are in the catalog and answer their Arabic words', () => {
    for (const g of ['pyramid', 'river', 'hieroglyphs', 'cup']) expect(GLYPHS[g]).toBeTruthy();
    expect(glyphCandidates(['الأهرامات'])[0]).toBe('pyramid');
    expect(glyphCandidates(['على ضفاف النيل'])[0]).toBe('river');
    expect(glyphCandidates(['الكتابة الهيروغليفية'])[0]).toBe('hieroglyphs');
    expect(glyphCandidates(['كوب ماء'])[0]).toBe('cup');
  });
});

describe('the renderer only executes a drawing it can trust', () => {
  const withPath = (d: string) => build([{
    id: 's1', narration: 'شرح',
    nodes: [head('البناء والأهرامات'), t('b', 900, 300, 'هرم خوفو أكبر هرم'), { id: 'd1', type: 'path', d, color: 'ink', x: 250, y: 300 }],
  }], 'الحضارة المصرية القديمة');

  it('keeps a drawing that sits inside its space', () => {
    const lesson = withPath('M 250 180 L 110 560 L 390 560 Z M 250 180 L 250 560');
    expect(lesson!.steps[0].nodes.filter(n => n.type === 'path')).toHaveLength(1);
  });

  it('drops the whole drawing when any of it reaches into the text column', () => {
    const lesson = withPath('M 250 180 L 110 560 L 520 560 Z M 250 180 L 250 560');
    expect(lesson!.steps[0].nodes.filter(n => n.type === 'path')).toHaveLength(0);
  });

  it('drops a drawing too busy to read', () => {
    const busy = Array.from({ length: 420 }, (_, i) => `M ${100 + (i % 40)} ${200 + (i % 30)} L ${110 + (i % 40)} ${210 + (i % 30)}`).join(' ');
    const fixes: string[] = [];
    const out = enforceDrawingSafety([{ id: 'd1', type: 'path', d: busy, color: 'ink', x: 250, y: 300 }] as never, fixes, 'step 1');
    expect(out).toHaveLength(0);
    expect(fixes.join(' ')).toContain('drawing rejected');
  });
});
