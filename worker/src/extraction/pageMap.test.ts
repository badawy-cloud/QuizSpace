import { describe, expect, it } from 'vitest';
import { mapHasQuestions, mapQuestions, pageMapPrompt, parsePageMap } from './pageMap';

describe('the page map', () => {
  it('refuses anything that is not the shape it asked for', () => {
    expect(parsePageMap('')).toBeNull();
    expect(parsePageMap('no json here')).toBeNull();
    expect(parsePageMap('{"blocks":"nope"}')).toBeNull();
    expect(parsePageMap('{"blocks":[]}')).toBeNull();
    expect(parsePageMap('{"blocks":[{"kind":"weird","text":"x"}]}')).toBeNull();
  });

  it('reads a map out of prose around the json', () => {
    const raw = 'Here is the map:\n{"blocks":[{"kind":"question","number":1,"text":"What is insulin?"},{"kind":"other","number":null,"text":"Page 1 of 11"}]}\nDone.';
    const blocks = parsePageMap(raw);
    expect(blocks).toEqual([
      { kind: 'question', number: 1, text: 'What is insulin?' },
      { kind: 'other', number: null, text: 'Page 1 of 11' },
    ]);
  });

  it('says a page with no questions has none, instead of inventing one', () => {
    const blocks = parsePageMap('{"blocks":[{"kind":"other","number":null,"text":"E D E C A E"}]}');
    expect(blocks).not.toBeNull();
    expect(mapHasQuestions(blocks!)).toBe(false);
    expect(mapQuestions(blocks!)).toEqual([]);
  });

  it('attaches a printed answer key to its question by number', () => {
    const blocks = parsePageMap(JSON.stringify({
      blocks: [
        { kind: 'question', number: 1, text: 'Insulin is made by the:' },
        { kind: 'question', number: 2, text: 'Photosynthesis takes place in the:' },
        { kind: 'answer', number: 2, text: 'Chloroplast' },
        { kind: 'answer', number: 1, text: 'Pancreas' },
      ],
    }))!;
    expect(mapQuestions(blocks)).toEqual([
      { number: 1, text: 'Insulin is made by the:', answer: 'Pancreas' },
      { number: 2, text: 'Photosynthesis takes place in the:', answer: 'Chloroplast' },
    ]);
  });

  it('gives an unnumbered answer to the question above it', () => {
    const blocks = parsePageMap(JSON.stringify({
      blocks: [
        { kind: 'question', number: 4, text: 'What is the angular frequency?' },
        { kind: 'answer', number: null, text: 'B' },
      ],
    }))!;
    expect(mapQuestions(blocks)).toEqual([
      { number: 4, text: 'What is the angular frequency?', answer: 'B' },
    ]);
  });

  it('does not let a repeated answer overwrite the first one', () => {
    const blocks = parsePageMap(JSON.stringify({
      blocks: [
        { kind: 'question', number: 7, text: 'The period of oscillation is' },
        { kind: 'answer', number: 7, text: 'C' },
        { kind: 'answer', number: 7, text: 'A' },
      ],
    }))!;
    expect(mapQuestions(blocks)[0].answer).toBe('C');
  });

  it('asks for a decision about questions and answers, and forbids invention', () => {
    const prompt = pageMapPrompt(3);
    expect(prompt).toContain('page 3');
    expect(prompt).toContain('Do not extract questions yet');
    expect(prompt).toContain('A page with no questions returns only "other" blocks');
    expect(prompt).toContain('Never translate, summarise or invent');
  });
});
