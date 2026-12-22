import { describe, expect, it } from 'vitest';
import { splitOptionsOnOneLine, analyseQuestionPaper } from './questionPaperAnalyser';

/**
 * Two options can share one printed line: "A) 20% B) 25% ✓". Reading the line as a single option lost the
 * second one and gave its tick to the first, which is why p7 answered A on every row where the tick sat
 * after option B - three wrong answers, all the same way.
 */
describe('options that share a line', () => {
  it('splits a Latin line into its options', () => {
    expect(splitOptionsOnOneLine('A) 20% B) 25% ✓')).toEqual([
      { label: 'A', text: '20%' },
      { label: 'B', text: '25% ✓' },
    ]);
  });

  it('splits an Arabic line into its options', () => {
    expect(splitOptionsOnOneLine('أ) الكبد ب) المعدة ج) الرئة')).toEqual([
      { label: 'أ', text: 'الكبد' },
      { label: 'ب', text: 'المعدة' },
      { label: 'ج', text: 'الرئة' },
    ]);
  });

  it('leaves a single-option line alone', () => {
    expect(splitOptionsOnOneLine('A) 20%')).toEqual([]);
  });

  it('reads a paper whose answers are ticks at the end of a two-option line', () => {
    const paper = [
      '1 - In a feedlot trial, 35 of 140 steers gained more than 1.2 kg per day. What percentage is that?',
      'A) 20% B) 25% ✓',
      'C) 30% D) 40%',
      '2 - The average gestation length in cattle is:',
      'A) 183 days B) 240 days',
      'C) 283 days ✓ D) 340 days',
    ].join('\n');
    const analysed = analyseQuestionPaper(paper);
    expect(analysed.questions).toHaveLength(2);
    const marks = analysed.questions.map(q => (q.options || []).find(o => o.marked)?.label);
    expect(marks).toEqual(['B', 'C']);
    expect(analysed.questions.every(q => q.options.length === 4)).toBe(true);
  });
});

describe('a punctuated option whose text holds bare letters', () => {
  it('does not split at the word "a"', () => {
    expect(splitOptionsOnOneLine('A. Placing a large drop of semen on a slide and observing it')).toEqual([]);
    expect(splitOptionsOnOneLine('B. A tail defect, which is a minor abnormality')).toEqual([]);
    expect(splitOptionsOnOneLine('A. A cow with a retained placenta')).toEqual([]);
  });
});

describe('five-option papers and short answer labels', () => {
  it('keeps option E and resolves a key that points at it', () => {
    const paper = [
      '1. Which is the largest ocean?',
      'A. Atlantic', 'B. Indian', 'C. Arctic', 'D. Southern', 'E. Pacific',
      '2. Which is a prime number?',
      'A. 9', 'B. 15', 'C. 17', 'D. 21', 'E. 27',
      'Answer Key', '1-E 2-C',
    ].join('\n');
    const analysed = analyseQuestionPaper(paper);
    expect(analysed.questions.map(q => q.options.length)).toEqual([5, 5]);
    expect(analysed.questions.map(q => q.options[q.correctIndex ?? -1]?.text)).toEqual(['Pacific', '17']);
  });

  it('reads الإجابة: and Ans: as printed answer labels', () => {
    const paper = [
      '1. ما أكبر محيط؟', 'أ) الأطلسي', 'ب) الهندي', 'ج) الهادئ', 'د) المتجمد', 'الإجابة: ج',
      '2. Which is a mammal?', 'A) Shark', 'B) Dolphin', 'C) Octopus', 'D) Penguin', 'Ans: B',
    ].join('\n');
    const analysed = analyseQuestionPaper(paper);
    expect(analysed.questions.map(q => q.options[q.correctIndex ?? -1]?.text)).toEqual(['الهادئ', 'Dolphin']);
  });
});
