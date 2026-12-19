import { describe, expect, it } from 'vitest';
import { groundEssayAnswer, looksLikeInstruction } from './essayAnswerGrounding';

const source = [
  'الفصول الأربعة هي الربيع والصيف والخريف والشتاء.',
  'تحدث الفصول بسبب ميل محور الأرض أثناء دورانها حول الشمس.',
].join('\n');

describe('looksLikeInstruction', () => {
  it('recognises the invented shape: a parenthetical instruction with an em dash', () => {
    expect(looksLikeInstruction('(Answer should describe the four seasons — spring, summer, autumn, winter)')).toBe(true);
  });

  it('recognises an explicit should-describe phrasing', () => {
    expect(looksLikeInstruction('يجب أن تصف الفصول الأربعة')).toBe(true);
  });

  it('does not flag a plain sentence from the source', () => {
    expect(looksLikeInstruction('تحدث الفصول بسبب ميل محور الأرض')).toBe(false);
  });
});

describe('groundEssayAnswer', () => {
  it('accepts an answer the source supports', () => {
    expect(groundEssayAnswer('تحدث الفصول الأربعة بسبب ميل محور الأرض حول الشمس', source).supported).toBe(true);
  });

  it('drops the invented answer from the live sheet', () => {
    const grounded = groundEssayAnswer("(Answer should describe the four seasons, spring, summer, autumn, winter, and explain that they occur due to the tilt of Earth's axis)", source);
    expect(grounded.supported).toBe(false);
    expect(grounded.instruction).toBe(true);
  });

  it('drops an answer whose distinctive words are not in the source at all', () => {
    const grounded = groundEssayAnswer('يتعلق الأمر بالجاذبية القمرية والمد والجزر في المحيطات', source);
    expect(grounded.supported).toBe(false);
    expect(grounded.missing.length).toBeGreaterThan(0);
  });

  it('accepts a short answer when its one distinctive word is in the source', () => {
    expect(groundEssayAnswer('ميل المحور', source).supported).toBe(true);
  });

  it('leaves an empty answer alone', () => {
    expect(groundEssayAnswer('', source)).toEqual({ answer: '', supported: true, missing: [], instruction: false });
  });
});
