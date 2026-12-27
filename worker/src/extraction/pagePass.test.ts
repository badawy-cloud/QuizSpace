import { describe, expect, it } from 'vitest';
import { runPagePass, splitPages, unreadablePaperMessage } from './pagePass';

const pageWithQuestions = '1) What is insulin? 2) Where does photosynthesis happen?';
const pageThatIsATable = 'No. Buff Cherry\n1 E D\n2 A C';

function completer(mapFor: (page: string) => string) {
  return async (prompt: string) => mapFor(prompt);
}

describe('the page pass', () => {
  it('splits a text layer into pages', () => {
    expect(splitPages('one\ftwo\f\nthree\n')).toEqual(['one', 'two', 'three']);
  });

  it('takes questions from where the map found them, with their answers', async () => {
    const result = await runPagePass([pageWithQuestions], completer(() => JSON.stringify({
      blocks: [
        { kind: 'question', number: 1, text: 'What is insulin?' },
        { kind: 'answer', number: 1, text: 'Pancreas' },
        { kind: 'question', number: 2, text: 'Where does photosynthesis happen?' },
      ],
    })));
    expect(result.questions).toEqual([
      { number: 1, text: 'What is insulin?', answer: 'Pancreas' },
      { number: 2, text: 'Where does photosynthesis happen?', answer: '' },
    ]);
    expect(result.unmapped).toBe(0);
  });

  it('returns nothing for a page that holds no questions, and says the page was mapped', async () => {
    const result = await runPagePass([pageThatIsATable], completer(() => JSON.stringify({
      blocks: [{ kind: 'other', number: null, text: 'E D' }],
    })));
    expect(result.questions).toEqual([]);
    expect(result.unmapped).toBe(0);
  });

  it('counts a page the model answered off-shape instead of trusting it', async () => {
    const result = await runPagePass([pageWithQuestions], completer(() => 'I could not read this page.'));
    expect(result.questions).toEqual([]);
    expect(result.unmapped).toBe(1);
  });

  it('keeps going when one page throws', async () => {
    const result = await runPagePass(['a', 'b'], async prompt => {
      if (prompt.includes('page 1')) throw new Error('provider down');
      return JSON.stringify({ blocks: [{ kind: 'question', number: 1, text: 'Second page question here?' }] });
    });
    expect(result.unmapped).toBe(1);
    expect(result.questions).toHaveLength(1);
  });

  it('tells the member plainly when the paper could not be read', () => {
    const message = unreadablePaperMessage();
    expect(message).toContain('مقدرتش أقراها صح');
    expect(message).toContain('مفيش حاجة اتخصمت');
  });
});
