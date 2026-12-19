import { describe, expect, it } from 'vitest';
import { boardProgress } from './timeline';
import type { LessonStep } from './lessonSchema';

const step = {
  id: 's1', narration: 'شرح', title: 'ما مصدر ماء المطر؟',
  nodes: [
    { id: 'h', type: 'text', text: 'ما مصدر ماء المطر؟', x: 640, y: 120, align: 'center', fontSize: 120 },
    { id: 'b1', type: 'text', text: 'الشمس تسخن الماء', x: 1180, y: 320, align: 'start', fontSize: 60 },
    { id: 'd', type: 'sticker', name: 'sun', keyword: 'sun', x: 200, y: 400, w: 200, h: 200 },
  ],
} as unknown as LessonStep;

const all = (over: Partial<Parameters<typeof boardProgress>[0]> = {}) =>
  step.nodes.map((_, ni) => boardProgress({ step, nodeIndex: ni, index: 0, stepIndex: 0, tInStep: 0, duration: 9000, reduced: false, playing: false, tryPending: null, ...over }));

describe('the board shows the step it is on', () => {
  it('draws the first step fully before any playback, so a fresh lesson is never blank', () => {
    expect(all()).toEqual([1, 1, 1]);
  });

  it('still animates from nothing once playback starts', () => {
    expect(all({ playing: true })).toEqual([0, 0, 0]);
  });

  it('keeps a try-it step hidden until the learner tries it', () => {
    expect(all({ tryPending: 0 })).toEqual([0, 0, 0]);
  });

  it('shows an earlier step fully when the learner steps forward past it', () => {
    expect(all({ stepIndex: 1 })).toEqual([1, 1, 1]);
  });
});
