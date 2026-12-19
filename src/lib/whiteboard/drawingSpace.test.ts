import { afterEach, describe, expect, it } from 'vitest';
import { enforceDrawingSafety, layoutLesson, textBox } from './layout';
import { estimateTextWidth, setRunMeasurer } from './textMetrics';
import type { WhiteboardLesson } from './lessonSchema';

afterEach(() => setRunMeasurer(null));

const ink = (id: string, d: string) => ({ id, type: 'path' as const, x: 0, y: 0, d, color: 'ink' as const });
const head = (text: string) => ({ id: 'h', type: 'text' as const, x: 640, y: 100, text, fontSize: 60, color: 'primary' as const, align: 'center' as const });
const line = (id: string, text: string) => ({ id, type: 'text' as const, x: 1180, y: 320, text, fontSize: 30, color: 'ink' as const, align: 'start' as const });

const lesson = (steps: WhiteboardLesson['steps'], lang: 'ar' | 'en' = 'ar'): WhiteboardLesson => ({
  schema_version: 1,
  id: 'l',
  title: 'موقع مصر القديمة',
  lang,
  canvas: { width: 1280, height: 720 },
  metadata: { source: 'ai', status: 'draft' },
  steps,
});

describe('the drawing space the writer is given', () => {
  it('keeps the river the prompt draws, delta and all', () => {
    // Exactly the river composition the prompt hands the writer.
    const fixes: string[] = [];
    const river = ink('d1', 'M 100 260 C 160 240 200 290 260 265 C 320 240 360 290 420 265 M 100 300 C 160 280 200 330 260 305 C 320 280 360 330 420 305 M 420 265 L 380 340 M 420 265 L 440 335');
    expect(enforceDrawingSafety([river], fixes, 'step 1')).toHaveLength(1);
  });

  it('keeps a drawing that reaches the edge of the rectangle it was told to draw in', () => {
    const fixes: string[] = [];
    expect(enforceDrawingSafety([ink('d1', 'M 40 200 L 450 640')], fixes, 'step 1')).toHaveLength(1);
  });

  it('refuses a drawing that reaches the text column', () => {
    const fixes: string[] = [];
    const out = enforceDrawingSafety([ink('d1', 'M 100 260 L 470 300')], fixes, 'step 1');
    expect(out).toHaveLength(0);
    expect(fixes.join(' ')).toContain('leaves the drawing space');
  });

  it('keeps the map composition the prompt gives for a location step', () => {
    const fixes: string[] = [];
    const map = ink('d1', 'M 90 220 C 150 190 350 190 400 225 C 430 265 420 560 380 600 C 330 640 130 640 90 600 C 50 550 60 270 90 220 Z M 245 600 C 258 500 232 420 252 340 C 268 280 248 235 255 200 M 255 200 L 213 245 M 255 200 L 297 245');
    expect(enforceDrawingSafety([map], fixes, 'step 1')).toHaveLength(1);
  });
});

describe('a drawing the writer made is never dropped for its label', () => {
  it('keeps the ink on a step the writer tagged as text', () => {
    const out = layoutLesson(lesson([{
      id: 's1', title: 'موقع مصر القديمة', narration: 'شرح.', layout: 'text',
      nodes: [head('موقع مصر القديمة'), line('t1', 'على ضفاف نهر النيل'), ink('d1', 'M 90 220 C 150 190 350 190 400 225 C 430 265 420 560 380 600 C 330 640 130 640 90 600 C 50 550 60 270 90 220 Z')],
    }]), { generated: true });
    expect(out.lesson.steps[0].nodes.some(n => n.type === 'path')).toBe(true);
  });
});

describe('two columns hold their text inside the board', () => {
  it('keeps an English line inside its column on an Arabic board', () => {
    // The monospace face the player draws Latin in is ~29% wider than the Arabic board font.
    setRunMeasurer((text, size, latin) => estimateTextWidth(text, size) * (latin ? 1.29 : 1));
    const long = 'The water cycle begins when the sun heats the surface of the sea and the vapour rises';
    const out = layoutLesson(lesson([{
      id: 's1', title: 'دورة الماء', narration: 'شرح.', layout: 'columns',
      nodes: [head('دورة الماء'), line('t1', long), line('t2', `${long} again`)],
    }]), { generated: true });
    const texts = out.lesson.steps[0].nodes.filter(n => n.type === 'text');
    expect(texts.length).toBeGreaterThan(2);
    for (const n of texts) {
      const box = textBox(n, true);
      expect(box.x0).toBeGreaterThanOrEqual(24);
      expect(box.x1).toBeLessThanOrEqual(1256);
    }
  });
});
