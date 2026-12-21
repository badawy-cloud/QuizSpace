import { describe, expect, it } from 'vitest';
import { mergeExtractedRows } from './mergeExtractedQuestions';

describe('merging questions from several pages', () => {
  it('lands a question once when the same stem arrives twice', () => {
    const target: any[] = [];
    mergeExtractedRows(target, [{ id: 'a', text: 'Define puberty' }]);
    const added = mergeExtractedRows(target, [{ id: 'b', text: 'define puberty' }]);
    expect(added).toBe(0);
    expect(target).toHaveLength(1);
  });

  it('lands a question once when the same id arrives twice', () => {
    const target: any[] = [];
    mergeExtractedRows(target, [{ id: 'q28', text: 'Compare between follicular phase and luteal phase' }]);
    const added = mergeExtractedRows(target, [{ id: 'q28', text: 'A different stem entirely' }]);
    expect(added).toBe(0);
    expect(target).toHaveLength(1);
  });

  it('keeps five copies of one question out of the draft', () => {
    const target: any[] = [];
    for (let i = 0; i < 5; i += 1) {
      mergeExtractedRows(target, [{ id: `copy-${i}`, text: 'Monoestrous animal:' }]);
    }
    expect(target).toHaveLength(1);
  });

  it('keeps questions that differ', () => {
    const target: any[] = [];
    const added = mergeExtractedRows(target, [
      { id: 'a', text: 'Define puberty' },
      { id: 'b', text: 'Induced or reflex ovulation' },
      { id: 'c', text: 'Ovulation' },
    ]);
    expect(added).toBe(3);
    expect(target.map(row => row.id)).toEqual(['a', 'b', 'c']);
  });

  it('ignores rows that are not objects and rows with no stem', () => {
    const target: any[] = [];
    expect(mergeExtractedRows(target, [null, undefined, 'x', {}])).toBe(1);
    expect(target).toHaveLength(1);
  });

  it('tolerates a missing rows argument', () => {
    const target: any[] = [];
    expect(mergeExtractedRows(target, undefined)).toBe(0);
    expect(target).toHaveLength(0);
  });
});
