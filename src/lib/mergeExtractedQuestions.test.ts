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

describe('one question read twice', () => {
  it('treats a stem with its question label as the same question as the stem without it', () => {
    // p5's page two came back twice: once plain, once with the Roman numeral still attached.
    const rows = [
      { text: 'A fixed cost changes with the level of output in the short run.', correctIndex: 1 },
      { text: 'XI. A fixed cost changes with the level of output in the short run.', correctIndex: 0 },
    ];
    const target: any[] = [];
    expect(mergeExtractedRows(target, rows)).toBe(1);
    expect(target).toHaveLength(1);
  });

  it('keeps the answer the file supports when the two reads disagree', () => {
    const target: any[] = [{ text: 'A fixed cost changes with the level of output.', correctIndex: 0, answerSource: 'reviewed' }];
    mergeExtractedRows(target, [{ text: 'XI. A fixed cost changes with the level of output.', correctIndex: 1, answerSource: 'key' }]);
    expect(target).toHaveLength(1);
    expect(target[0].correctIndex).toBe(1);
    expect(target[0].answerSource).toBe('key');
  });

  it('never lets a model reading overwrite a file-sourced answer', () => {
    const target: any[] = [{ text: 'A fixed cost changes with the level of output.', correctIndex: 1, answerSource: 'marked' }];
    mergeExtractedRows(target, [{ text: 'A fixed cost changes with the level of output.', correctIndex: 0, answerSource: 'reviewed' }]);
    expect(target[0].correctIndex).toBe(1);
    expect(target[0].answerSource).toBe('marked');
  });

  it('keeps one row and its review flag when both reads are model answers', () => {
    const target: any[] = [{ text: 'A fixed cost changes with the level of output.', correctIndex: 0, answerSource: 'reviewed', reviewRequired: true }];
    mergeExtractedRows(target, [{ text: 'A fixed cost changes with the level of output.', correctIndex: 1, answerSource: 'reviewed' }]);
    expect(target).toHaveLength(1);
    expect(target[0].correctIndex).toBe(0);
    expect(target[0].reviewRequired).toBe(true);
  });
});

describe('a second read of the same page replaces the row instead of adding one', () => {
  it('collapses p8\'s two readings of the same question, one letter apart', () => {
    const target: any[] = [
      { number: 1, text: '١. البّأ غني بشكل أساسي بأي مكون؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 2 },
    ];
    mergeExtractedRows(target, [
      { number: 1, text: 'اللبأ غني بشكل أساسي بأي مكون؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 2 },
    ]);
    expect(target).toHaveLength(1);
    expect(target[0].text).toContain('البّأ');
  });

  it('still keeps two different questions that happen to share a number on different pages', () => {
    const target: any[] = [{ number: 1, text: 'أي عضو يقوم بترشيح الدم لتكوين البول؟' }];
    mergeExtractedRows(target, [{ number: 1, text: 'في قطيع من 240 بقرة، كم عدد الأبقار التي أظهرت شبقًا صامتًا؟' }]);
    expect(target).toHaveLength(2);
  });

  it('lets a file-sourced answer replace a model answer on the row it already has', () => {
    const target: any[] = [{ number: 4, text: 'يحدث الإخصاب في الثدييات عادة في:', correctIndex: 0, answerSource: 'audited' }];
    mergeExtractedRows(target, [{ number: 4, text: 'يحدث الإخصاب في الثدييات عادة في:', correctIndex: 2, answerSource: 'marked' }]);
    expect(target).toHaveLength(1);
    expect(target[0].correctIndex).toBe(2);
    expect(target[0].answerSource).toBe('marked');
  });
});

describe('a second read that renumbers from one still collapses', () => {
  it('pairs p8\'s renumbered duplicates with their originals by stem', () => {
    const target: any[] = [
      { number: 1, text: '١. البّأ غني بشكل أساسي بأي مكون؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 2 },
      { number: 8, text: 'في الحمض النووي DNA، يرتبط الأدنين مع:', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 2 },
      { number: 11, text: 'البروستاجلاندين F2 ألفا يسبب أي تغير في المبيض؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 0 },
      { number: 12, text: 'في قطيع من 240 بقرة، أظهرت 15% منهن شبقًا صامتًا.', options: ['24', '30', '36', '48'], correctIndex: 2 },
    ];
    mergeExtractedRows(target, [
      { number: 13, text: 'اللبأ غني بشكل أساسي بأي مكون؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 2 },
      { number: 20, text: 'في الحمض النووي DNA, يرتبط الأدنين مع:', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 2 },
      { number: 23, text: 'البروستاجلاندين F2 ألفا يسبب أي تغير في المبيض؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 0 },
      { number: 24, text: 'في قطيع من 240 بقرة، أظهرت 15% منهن شبقًا صامتًا.', options: ['24', '30', '36', '48'], correctIndex: 2 },
    ]);
    expect(target).toHaveLength(4);
  });

  it('does not merge two different questions that share a few words', () => {
    const target: any[] = [{ number: 6, text: 'أي هرمون يحفز عملية التبويض في الأبقار؟' }];
    mergeExtractedRows(target, [{ number: 10, text: 'أي هرمون مسؤول عن نزول اللبن؟' }]);
    expect(target).toHaveLength(2);
  });
});

describe('the better reading of a repeated question wins', () => {
  it('keeps the copy that has its four choices over a flagged empty one', () => {
    const target: any[] = [{ number: 7, text: 'يرتفع السعر من 20 إلى 25 وتنخفض الكمية المطلوبة بنسبة 10%.', options: [], optionsUnreadable: true, reviewRequired: true, correctIndex: 1 }];
    mergeExtractedRows(target, [{ number: 7, text: 'يرتفع السعر من 20 إلى 25 وتنخفض الكمية المطلوبة بنسبة 10%.', options: ['0.2', '0.4', '0.5', '2.5'], correctIndex: 1, correctAnswer: '0.4', answerSource: 'audited' }]);
    expect(target).toHaveLength(1);
    expect(target[0].options).toEqual(['0.2', '0.4', '0.5', '2.5']);
    expect(target[0].reviewRequired).toBe(false);
  });
});

describe('rows the paper numbered differently', () => {
  it('keeps identical and near-identical stems as separate questions', () => {
    // The physiology bank: Q1/Q22 share a stem word for word, Q25/Q37 differ by one word. Stem
    // identity and overlap merged all of them and the merge returned 61 of 65.
    const target: any[] = [];
    const added = mergeExtractedRows(target, [
      { number: 1, paperNumber: 1, text: 'What is the name of the apparatus shown in the figure?', options: ['Kymograph'], correctIndex: 0 },
      { number: 22, paperNumber: 22, text: 'What is the name of the apparatus shown in the figure?', options: ['Sphygmomanometer'], correctIndex: 0 },
      { number: 25, paperNumber: 25, text: 'What is the name of the instrument shown in the figure?', options: ['Stethoscope'], correctIndex: 0 },
      { number: 37, paperNumber: 37, text: 'What is the name of the counting chamber shown in the figure?', options: ['Haemocytometer'], correctIndex: 0 },
    ]);
    expect(added).toBe(4);
    expect(target.map(row => row.paperNumber)).toEqual([1, 22, 25, 37]);
  });

  it('still merges a repeat of the same paper number', () => {
    const target: any[] = [{ number: 22, paperNumber: 22, text: 'What is the name of the apparatus shown in the figure?' }];
    const added = mergeExtractedRows(target, [
      { number: 22, paperNumber: 22, text: 'What is the name of the apparatus shown in the figure?' },
    ]);
    expect(added).toBe(0);
    expect(target).toHaveLength(1);
  });
});

describe('badge-identified rows with alike stems', () => {
  it('keeps both when the paper numbered them differently', () => {
    // Generated Arabic paper: Q1 and Q11 share 7 of 9 stem words; Q11 was merged away
    // because badge identity set badgeNumber while the merge only read paperNumber.
    const target: any[] = [];
    mergeExtractedRows(target, [{ text: 'في الشكل الموضح، ما اسم العضو المسؤول عن ضخ الدم؟', number: 1, badgeNumber: 1, options: ['القلب'] }]);
    const added = mergeExtractedRows(target, [{ text: 'في الشكل الموضح، ما اسم العضو المسؤول عن الإبصار؟', number: 11, badgeNumber: 11, options: ['العين'] }]);
    expect(added).toBe(1);
    expect(target.map(row => row.number)).toEqual([1, 11]);
  });
});
