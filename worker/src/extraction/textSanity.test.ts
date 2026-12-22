import { describe, expect, it } from 'vitest';
import { findUnclearRows, MAX_UNCLEAR_ROWS, maxEditDistance, withinEditDistance, withinOneEdit } from './textSanity';

const source = [
  'كوكب الأرض يدور حول الشمس.',
  'كوكب المريخ أصغر من الأرض.',
  'كوكب الزهرة شديد الحرارة.',
  'الشمس نجم يمد الأرض بالضوء.',
].join('\n');

describe('withinOneEdit', () => {
  it('accepts one substitution, one insertion, one deletion', () => {
    expect(withinOneEdit('كوكب', 'كوكه')).toBe(true);
    expect(withinOneEdit('كوكب', 'كوكبه')).toBe(true);
    expect(withinOneEdit('كوكبه', 'كوكب')).toBe(true);
  });

  it('rejects two edits at one edit, accepts them at two', () => {
    expect(withinOneEdit('كوبي', 'كوكب')).toBe(false);
    expect(withinEditDistance('كوبي', 'كوكب', 2)).toBe(true);
  });

  it('allows two edits only for tokens of four characters or more', () => {
    expect(maxEditDistance('كوبي')).toBe(2);
    expect(maxEditDistance('كوكب')).toBe(2);
    expect(maxEditDistance('كوك')).toBe(1);
    expect(maxEditDistance('كم')).toBe(1);
  });

  it('rejects identical words', () => {
    expect(withinOneEdit('كوكب', 'كوكب')).toBe(false);
  });
});

describe('findUnclearRows', () => {
  it('flags a stem whose rare token is one edit from a common one', () => {
    const rows = [{ text: 'كوكه الأرض يدور حول الشمس مرة كل يوم' }];
    const unclear = findUnclearRows(rows, source).rows;
    expect(unclear).toHaveLength(1);
    expect(unclear[0]).toMatchObject({ index: 0, token: 'كوكه', suggestion: 'كوكب' });
  });

  it('catches the real corruption, two edits away from a common word', () => {
    const mangled = [{ text: 'التمساح كوبي في المجموعة الشمسية' }];
    const unclear = findUnclearRows(mangled, source).rows;
    expect(unclear).toHaveLength(1);
    expect(unclear[0].suggestion).toBe('كوكب');
  });

  it('stops at the ceiling and says the document itself looks badly read', () => {
    const rows = Array.from({ length: 30 }, () => ({ text: 'كوكه الأرض يدور حول الشمس مرة كل يوم' }));
    const report = findUnclearRows(rows, source);
    expect(report.rows).toHaveLength(MAX_UNCLEAR_ROWS);
    expect(report.capped).toBe(true);
  });

  it('does not flag a rare word that has no near twin', () => {
    const rows = [{ text: 'الزئبق سائل فضي في درجة حرارة الغرفة' }];
    expect(findUnclearRows(rows, source).rows).toEqual([]);
  });

  it('says nothing about a clean row', () => {
    const rows = [{ text: 'كوكب الأرض يدور حول الشمس مرة كل يوم' }];
    expect(findUnclearRows(rows, source).rows).toEqual([]);
  });

  it('flags a stem that is a label instead of a question', () => {
    expect(findUnclearRows([{ text: 'الإجابة النموذجية: يمتد الكولوروفيل حول ضوء الشمس' }], source).rows[0]).toMatchObject({ index: 0, suggestion: 'label' });
  });

  it('flags a stem too short to be a question', () => {
    expect(findUnclearRows([{ text: 'ما هذا؟' }], source).rows[0]).toMatchObject({ index: 0, suggestion: 'short' });
  });
  it('does not flag ordinary English morphology', () => {
    const english = 'has has has effects effects effects Phases Phases Phases which which which using using using';
    const rows = [{ text: 'The slowing of the heart was produced by irrigating it with cold saline' }];
    expect(findUnclearRows(rows, english).rows).toEqual([]);
  });
});
