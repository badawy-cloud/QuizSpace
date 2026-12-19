import { describe, expect, it } from 'vitest';
import { assignStepGlyphs, layoutLesson, ZONE_TEXT } from './layout';
import { glyphObject } from './diagrams';
import type { WhiteboardLesson } from './lessonSchema';

const head = (text: string) => ({ id: `h${Math.random()}`, type: 'text' as const, text, x: 640, y: 120, align: 'center' as const, fontSize: 120 });
const body = (id: string, text: string) => ({ id, type: 'text' as const, text, x: 1180, y: 320, align: 'start' as const, fontSize: 60 });
const sticker = (id: string, name: string) => ({ id, type: 'sticker' as const, name, keyword: name, x: 200, y: 400, w: 200, h: 200 });

const lesson = (steps: any[]): WhiteboardLesson => ({
  schema_version: 1, id: 'z', title: 'دورة الماء في الطبيعة', lang: 'ar', subject: 'water',
  steps: steps.map((s, i) => ({ id: `s${i + 1}`, narration: 'شرح', ...s })),
} as unknown as WhiteboardLesson);

describe('drawing never crosses the text column', () => {
  it('wraps a long body line inside the text zone instead of running under the drawing', () => {
    const long = 'البخار يصعد إلى أعلى ويتكثف على شكل قطرات صغيرة تتجمع معًا لتكوّن السحاب الذي يعود مطرًا إلى الأرض من جديد';
    const out = layoutLesson(lesson([
      { nodes: [head('دورة الماء'), body('b1', long), sticker('d1', 'sun')] },
    ]), { generated: true, stamp: false });
    const texts = out.lesson.steps[0].nodes.filter(n => n.type === 'text') as any[];
    const bodyNodes = texts.filter(t => t.align !== 'center');
    expect(bodyNodes.length).toBeGreaterThan(1);
    // Every body line sits inside the text column, so nothing can reach the drawing.
    for (const n of bodyNodes) expect(n.x).toBeLessThanOrEqual(ZONE_TEXT.right);
    expect(texts.some(t => (t.text ?? '') === long)).toBe(false);
  });
});

describe('one object per lesson, whatever its variant', () => {
  it('treats a cloud with rain as the same object as a cloud', () => {
    expect(glyphObject('cloud-with-rain')).toBe('cloud');
    expect(glyphObject('clouds')).toBe('cloud');
    expect(glyphObject('sunny')).toBe('sun');
    expect(glyphObject('sunrise')).not.toBe('sun');
  });

  it('never draws a second cloud variant in one lesson', () => {
    const out = assignStepGlyphs(lesson([
      { nodes: [head('السحاب'), body('b1', 'السحاب يتكون من قطرات ماء'), sticker('d1', 'cloud')] },
      { nodes: [head('المطر'), body('b2', 'المطر ينزل من السحاب'), sticker('d2', 'cloud-with-rain')] },
    ]), []);
    const drawn = out.steps.flatMap(s => s.nodes.filter(n => n.type === 'sticker' || n.type === 'icon')).map(n => glyphObject((n as any).name));
    expect(new Set(drawn).size).toBe(drawn.length);
  });
});

describe('a text-only step measures to the board', () => {
  it('wraps a long body line instead of running off the board edge', () => {
    const long = 'الشمس تسخن ماء البحر والبحيرات فيصعد البخار إلى السماء ويتكثف على شكل قطرات صغيرة تتجمع معًا لتكوّن السحاب الذي يعود مطرًا إلى الأرض من جديد ثم تتكرر الدورة بلا توقف';
    const out = layoutLesson(lesson([
      { nodes: [head('مراجعة الدورة'), body('b1', long)] },
    ]), { generated: true, stamp: false });
    const texts = out.lesson.steps[0].nodes.filter(n => n.type === 'text') as any[];
    const bodyNodes = texts.filter(t => t.align !== 'center');
    expect(bodyNodes.length).toBeGreaterThan(1);
    for (const n of bodyNodes) expect(n.x).toBeLessThanOrEqual(ZONE_TEXT.right);
    expect(texts.some(t => (t.text ?? '') === long)).toBe(false);
  });
});

describe('the drawing follows the step intent', () => {
  const twoSteps = (intent: string) => lesson([
    { nodes: [head('التبخر'), body('b1', 'الشمس تسخن الماء فيتحول إلى بخار'), sticker('d1', 'sun')] },
    { intent, nodes: [head('مثال: كوب ماء على النافذة'), body('b2', 'بعد ساعات ينقص الماء ويتبخر جزء منه'), sticker('d2', 'cloud-with-rain')] },
  ]);

  it('draws the object an example names in its heading, never the one the writer attached', () => {
    const out = assignStepGlyphs(twoSteps('example'), []);
    const drawn = out.steps[1].nodes.filter(n => n.type === 'sticker').map(n => n.name);
    expect(drawn).toEqual(['cup']);
  });

  it('draws nothing on an example step whose heading names no object', () => {
    const out = assignStepGlyphs(lesson([
      { nodes: [head('التبخر'), body('b1', 'الشمس تسخن الماء فيتحول إلى بخار'), sticker('d1', 'sun')] },
      { nodes: [head('مثال: خطوتان فقط'), body('b2', 'نتركه ساعة كاملة'), sticker('d2', 'cloud-with-rain')] },
    ]), []);
    expect(out.steps[1].nodes.some(n => n.type === 'sticker')).toBe(false);
  });

  it('draws nothing on a misconception step rather than one object from the contrast', () => {
    const out = assignStepGlyphs(twoSteps('misconception'), []);
    expect(out.steps[1].nodes.some(n => n.type === 'sticker')).toBe(false);
  });

  it('keeps drawing an explain step from its own words', () => {
    const out = assignStepGlyphs(twoSteps('explain'), []);
    expect(out.steps[0].nodes.some(n => n.type === 'sticker')).toBe(true);
  });
});

describe('a generated step keeps no stray connector', () => {
  it('drops an arrow that runs from a drawing towards the text', () => {
    const out = layoutLesson(lesson([
      { nodes: [head('التبخر'), body('b1', 'الشمس تسخن الماء'), sticker('d1', 'sun'), { id: 'ar', type: 'arrow' as const, x: 500, y: 400, x2: 700, y2: 400, color: 'ink' as const }] },
    ]), { generated: true, stamp: false });
    expect(out.lesson.steps[0].nodes.some(n => n.type === 'arrow')).toBe(false);
  });

  it('keeps a connector that joins two labelled shapes', () => {
    const out = layoutLesson(lesson([
      { nodes: [
        head('المملكة الحيوانية'),
        { id: 'r1', type: 'rectangle' as const, x: 200, y: 300, w: 200, h: 120, text: 'فقاريات', color: 'ink' as const },
        { id: 'r2', type: 'rectangle' as const, x: 700, y: 300, w: 200, h: 120, text: 'لافقاريات', color: 'ink' as const },
        { id: 'ar', type: 'arrow' as const, x: 410, y: 360, x2: 690, y2: 360, color: 'ink' as const },
      ] },
    ]), { generated: true, stamp: false });
    expect(out.lesson.steps[0].nodes.some(n => n.type === 'arrow')).toBe(true);
  });
});

describe('intent is read from the heading when the writer omits it', () => {
  const withTitle = (title: string) => lesson([
    { nodes: [head(title), body('b1', 'الشمس تسخن الماء فيتحول إلى بخار'), sticker('d1', 'cloud-with-rain')] },
  ]);

  it('treats a «مثال:» step as an example and draws only the object it names', () => {
    const out = assignStepGlyphs(withTitle('مثال: كوب الماء على النافذة'), []);
    const drawn = out.steps[0].nodes.filter(n => n.type === 'sticker').map(n => n.name);
    expect(drawn).toEqual(['cup']);
  });

  it('treats a «خطأ شائع» step as a misconception and draws nothing', () => {
    const out = assignStepGlyphs(withTitle('خطأ شائع: الماء يختفي'), []);
    expect(out.steps[0].nodes.some(n => n.type === 'sticker')).toBe(false);
  });

  it('draws the cycle on a summary step', () => {
    const out = assignStepGlyphs(withTitle('خلاصة: دورة الماء كاملة'), []);
    const draws = out.steps[0].nodes.filter(n => n.type === 'sticker' || n.type === 'icon') as any[];
    expect(draws.length).toBe(1);
    expect(draws[0].name).toBe('cycle');
  });

  it('keeps a plain explain step drawing', () => {
    const out = assignStepGlyphs(withTitle('كيف يتبخر الماء؟'), []);
    expect(out.steps[0].nodes.some(n => n.type === 'sticker')).toBe(true);
  });
});
