import { describe, expect, it, vi } from 'vitest';
import {
  applyLessonTextFixes,
  buildTextReviewPrompt,
  collectLessonTextLines,
  parseTextReviewFixes,
  reviewLessonStep,
  reviewLessonText,
} from './lessonTextReview';

const lesson = () => ({
  title: 'دورة الماء',
  steps: [
    {
      title: 'كيف يتكون السحاب؟',
      nodes: [
        { id: 'n1', type: 'text', text: 'البخار يبرد في السماء', x: 1180, y: 300 },
        { id: 'n2', type: 'text', text: 'تتجمع فتكون السحاب', x: 1180, y: 350 },
        { id: 'n3', type: 'sticker', name: 'cloud', x: 100, y: 200, w: 220, h: 220 },
      ],
    },
    { title: 'الهطول', nodes: [{ id: 'n4', type: 'text', text: 'هذا هو التهطيل', x: 1180, y: 300 }] },
  ],
});

describe('lesson text review', () => {
  it('collects step titles and text nodes only, in board order', () => {
    const lines = collectLessonTextLines(lesson());
    expect(lines).toEqual([
      { id: 'title:0', text: 'كيف يتكون السحاب؟' },
      { id: 'node:0:0', text: 'البخار يبرد في السماء' },
      { id: 'node:0:1', text: 'تتجمع فتكون السحاب' },
      { id: 'title:1', text: 'الهطول' },
      { id: 'node:1:0', text: 'هذا هو التهطيل' },
    ]);
    expect(collectLessonTextLines({ steps: [] })).toEqual([]);
    expect(collectLessonTextLines(null)).toEqual([]);
  });

  it('names the ids and the answer shape in the prompt', () => {
    const p = buildTextReviewPrompt(collectLessonTextLines(lesson()));
    expect(p).toContain('node:1:0 :: هذا هو التهطيل');
    expect(p).toContain('"fixes"');
    expect(p).toContain('جزيء');
  });

  it('keeps only fixes that name a sent line and change it', () => {
    const lines = collectLessonTextLines(lesson());
    const fixes = parseTextReviewFixes({
      fixes: [
        { id: 'node:1:0', text: 'هذا هو الهطول' },
        { id: 'node:9:9', text: 'سطر لا وجود له' },
        { id: 'node:0:0', text: 'البخار يبرد في السماء' },
        { id: 'node:0:1', text: 'فتتكون السحاب' },
        { id: 'node:0:1', text: 'مكرر' },
        { id: 'title:0', text: 'x'.repeat(200) },
        { text: 'بلا معرّف' },
      ],
    }, lines);
    expect(fixes).toEqual([
      { id: 'node:1:0', text: 'هذا هو الهطول' },
      { id: 'node:0:1', text: 'فتتكون السحاب' },
    ]);
    expect(parseTextReviewFixes(null, lines)).toEqual([]);
    expect(parseTextReviewFixes({ fixes: 'nope' }, lines)).toEqual([]);
  });

  it('applies fixes to the words without touching geometry or ids', () => {
    const before = lesson();
    const after = applyLessonTextFixes(before, [
      { id: 'title:0', text: 'كيف يتكون السحاب' },
      { id: 'node:1:0', text: 'هذا هو الهطول' },
    ]);
    expect(after.steps[0].title).toBe('كيف يتكون السحاب');
    expect(after.steps[1].nodes[0].text).toBe('هذا هو الهطول');
    expect(after.steps[1].nodes[0].x).toBe(1180);
    expect(after.steps[0].nodes[2]).toEqual(before.steps[0].nodes[2]);
    // the input lesson is untouched
    expect(before.steps[1].nodes[0].text).toBe('هذا هو التهطيل');
    expect(applyLessonTextFixes(before, [])).toBe(before);
  });

  it('reviews a whole lesson through the model and applies what comes back', async () => {
    const generate = vi.fn(async () => ({
      text: '```json\n{"fixes":[{"id":"node:1:0","text":"هذا هو الهطول"}]}\n```',
      provider: 'inception',
      model: 'm',
    }));
    const out = await reviewLessonText({} as never, lesson(), generate as never);
    expect(out.steps[1].nodes[0].text).toBe('هذا هو الهطول');
    expect(out.steps[0].nodes[0].text).toBe('البخار يبرد في السماء');
    expect(generate).toHaveBeenCalledTimes(1);
  });

  it('reviews one streamed step with ids that match its own wrapper', async () => {
    const generate = vi.fn(async () => ({ text: '{"fixes":[{"id":"title:0","text":"تكوّن السحاب"}]}', provider: 'inception', model: 'm' }));
    const out = await reviewLessonStep({} as never, lesson().steps[0], generate as never);
    expect(out.title).toBe('تكوّن السحاب');
    expect(out.nodes[0].text).toBe('البخار يبرد في السماء');
  });

  it('returns the lesson untouched when the review call fails', async () => {
    const generate = vi.fn(async () => { throw new Error('402 balance'); });
    const out = await reviewLessonText({} as never, lesson(), generate as never);
    expect(out).toEqual(lesson());
    const broken = vi.fn(async () => ({ text: 'not json at all', provider: 'inception', model: 'm' }));
    expect(await reviewLessonText({} as never, lesson(), broken as never)).toEqual(lesson());
  });

  it('does not call the model when there is nothing to review', async () => {
    const generate = vi.fn();
    const out = await reviewLessonText({} as never, { steps: [{ title: '', nodes: [] }] }, generate as never);
    expect(out).toEqual({ steps: [{ title: '', nodes: [] }] });
    expect(generate).not.toHaveBeenCalled();
  });
});
