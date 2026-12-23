import { describe, expect, it } from 'vitest';
import { printedAnswerIn, printedKeyBlock, questionNumberInCard } from './cardPrintedAnswers';

const CARD_1 = '1\nصدر الإعلان العالمي لحقوق الإنسان في عام:\nأ) 1948  ب) 1945  ج) 1954  د) 1966\nالإجابة الصحيحة: (أ) 1948';
const CARD_2 = '2\nعدد مواد الإعلان العالمي لحقوق الإنسان:\nأ) 20 مادة  ب) 50 مادة  ج) 10 مادة  د) 30 مادة\nالإجابة الصحيحة: (د) 30 مادة';
const CARD_3 = '3\nالحق الذي يشمل الحقوق الاقتصادية والاجتماعية والثقافية هو:\nأ) الحق الأول  ب) الحق الثاني  ج) الحق الثالث  د) الحق الرابع\nالإجابة الصحيحة: (ج) الحق الثاني';

describe('the answer a card prints', () => {
  it('reads the printed letter, not the chips', () => {
    expect(printedAnswerIn(CARD_1)).toBe('أ');
    expect(printedAnswerIn(CARD_2)).toBe('د');
    expect(printedAnswerIn(CARD_3)).toBe('ج');
  });

  it('reads the card number it opens with', () => {
    expect(questionNumberInCard(CARD_1)).toBe(1);
    expect(questionNumberInCard('١٢\nسؤال')).toBe(12);
    expect(questionNumberInCard('سؤال بلا رقم')).toBe(0);
  });

  it('reads a fifth or sixth printed answer letter', () => {
    expect(printedAnswerIn('7\nأي مما يلي من الفواكه؟\nالإجابة الصحيحة: (ه) التفاح')).toBe('ه');
    expect(printedAnswerIn('7\nWhich is a fruit?\nanswer key: (e) apple')).toBe('e');
    const block = printedKeyBlock([CARD_1, CARD_2, CARD_3, '4\nسؤال\nالإجابة الصحيحة: (ب) خيار', '5\nسؤال\nالإجابة الصحيحة: (ه) التفاح']);
    expect(block.pairs).toBe(5);
    expect(block.text).toContain('5 ه');
  });

  it('prints no answer for a card that prints none', () => {
    expect(printedAnswerIn('سؤال\nأ) خيار')).toBe('');
  });

  it('builds a numbered key from the cards, in the shape the route parses', () => {
    const block = printedKeyBlock([CARD_1, CARD_2, CARD_3, '4\nسؤال\nالإجابة الصحيحة: (ب) خيار', '5\nسؤال\nالإجابة الصحيحة: (أ) خيار']);
    expect(block.pairs).toBe(5);
    expect(block.text).toContain('مفتاح الإجابات');
    expect(block.text).toContain('1 أ');
    expect(block.text).toContain('5 أ');
  });

  it('refuses to call four cards a key', () => {
    expect(printedKeyBlock([CARD_1, CARD_2, CARD_3, '4\nسؤال\nالإجابة الصحيحة: (ب) خيار'])).toEqual({ text: '', pairs: 4 });
  });

  it('does not let two cards claim the same number twice', () => {
    const block = printedKeyBlock([CARD_1, CARD_1, CARD_2, CARD_3, '4\nس\nالإجابة الصحيحة: (ب) خ', '5\nس\nالإجابة الصحيحة: (أ) خ']);
    expect(block.pairs).toBe(5);
    expect(block.text.match(/^1 /gm)).toHaveLength(1);
  });
});
