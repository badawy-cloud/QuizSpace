import { describe, expect, it } from 'vitest';
import { parseAnswerKeyTable, questionNumbersIn, reconcileAnswerKeys } from './transcriptionAnswerKey';

const TABLE = `Veterinary Economics • Questions 1 – 80   Page 27 of 27
QUICK REFERENCE ANSWER KEY (1 – 80)

1 c   2 d   3 a   4 b   5 c
6 c   7 d   8 a   9 a   10 c
11 d  12 a  13 d  14 c  15 b

END OF OFFICIAL SOLUTION KEY`;

describe('parseAnswerKeyTable', () => {
  it('reads a numbered letter table printed under its heading', () => {
    const table = parseAnswerKeyTable(TABLE);
    expect(table?.count).toBe(15);
    expect(table?.entries.get(1)).toBe(2);
    expect(table?.entries.get(2)).toBe(3);
    expect(table?.entries.get(3)).toBe(0);
    expect(table?.entries.get(15)).toBe(1);
  });

  it('reads Arabic option letters', () => {
    const table = parseAnswerKeyTable('مفتاح الإجابة\n1 ج  2 أ  3 ب  4 د  5 ج');
    expect(table?.entries.get(1)).toBe(2);
    expect(table?.entries.get(2)).toBe(0);
    expect(table?.entries.get(4)).toBe(3);
  });

  it('reads fifth and sixth option letters instead of dropping the whole table', () => {
    // Two e/f (or ه/و) answers used to make the table read as sparse, so it was rejected whole
    // and every key answer on the sheet was lost, not only those two.
    const latin = parseAnswerKeyTable('answer key\n1 e  2 f  3 a  4 b  5 c  6 d');
    expect(latin?.count).toBe(6);
    expect(latin?.entries.get(1)).toBe(4);
    expect(latin?.entries.get(2)).toBe(5);
    const arabic = parseAnswerKeyTable('مفتاح الإجابات\n1 ه  2 و  3 أ  4 ب  5 ج  6 د');
    expect(arabic?.count).toBe(6);
    expect(arabic?.entries.get(1)).toBe(4);
    expect(arabic?.entries.get(2)).toBe(5);
  });

  it('does not read the conjunction و after a number in prose as a key', () => {
    expect(parseAnswerKeyTable('يتناول الفصل 1 و 2 و 3 موضوعات عدة، ويقع السد جنوب أسوان.')).toBeNull();
  });

  it('finds no table in prose that happens to contain a few number-letter pairs', () => {
    const prose = 'بدأ المشروع في 9 يناير 1960. ويقع السد جنوب أسوان. وتضم البحيرة 169 مليار متر مكعب. الشكل 3 ب يوضح ذلك.';
    expect(parseAnswerKeyTable(prose)).toBeNull();
  });

  it('ignores a stray pair that repeats a number already read', () => {
    const table = parseAnswerKeyTable('answer key\n1 c 1 a 2 d 3 a 4 b 5 c');
    expect(table?.entries.get(1)).toBe(2);
  });
});

describe('questionNumbersIn', () => {
  it('reads the numbering a section actually uses', () => {
    const section = '   33       The mortality allowance is:\n        a  25%\n        b  2%\n   34     Depreciation is:\n        a  One\n        b  Two';
    expect(questionNumbersIn(section)).toEqual([33, 34]);
  });

  it('reads Arabic-Indic digits', () => {
    expect(questionNumbersIn('٣٣) سؤال\nأ) خيار\nب) خيار')).toEqual([33]);
  });
});

/** A section as the splitter hands it over: each question followed by its own option lines. */
function sectionOf(count: number, start = 1): string {
  return Array.from({ length: count }, (_, offset) => {
    const number = start + offset;
    return `${number}) سؤال رقم ${number}\nأ) خيار\nب) خيار\nج) خيار`;
  }).join('\n');
}

describe('reconcileAnswerKeys', () => {
  const rows = [
    { text: 'سؤال أول', options: ['أ', 'ب', 'ج'], correctIndex: 0, correctAnswer: 'أ' },
    { text: 'سؤال ثان', options: ['أ', 'ب', 'ج'], correctIndex: -1, correctAnswer: '' },
    { text: 'سؤال ثالث', options: ['أ', 'ب', 'ج'], correctIndex: 1, correctAnswer: 'ب' },
  ];

  it('fills a row that arrived with no mark, from the table', () => {
    const table = parseAnswerKeyTable('answer key\n1 a 2 c 3 b 4 a 5 b');
    const result = reconcileAnswerKeys(rows, sectionOf(3), table);
    expect(result.filledFromTable).toBe(1);
    expect(result.questions[1].correctIndex).toBe(2);
    expect(result.questions[1].correctAnswer).toBe('ج');
    expect(result.questions[1].answerSource).toBe('key-table');
    expect(result.questions[1].reviewRequired).toBe(false);
  });

  it('keeps the mark and flags the row when the two reads disagree', () => {
    const table = parseAnswerKeyTable('answer key\n1 a 2 c 3 a 4 a 5 b');
    const result = reconcileAnswerKeys(rows, sectionOf(3), table);
    expect(result.conflicts).toEqual([{ question: 3, marked: 1, table: 0 }]);
    expect(result.questions[2].correctIndex).toBe(1);
    expect(result.questions[2].reviewRequired).toBe(true);
  });

  it('maps rows to document numbers when the section starts part-way through the sheet', () => {
    const table = parseAnswerKeyTable('answer key\n1 a 2 b 3 c 4 d 5 a');
    const rows33 = [
      { text: 'q33', options: ['a', 'b', 'c'], correctIndex: -1, correctAnswer: '' },
      { text: 'q34', options: ['a', 'b', 'c'], correctIndex: -1, correctAnswer: '' },
    ];
    const result = reconcileAnswerKeys(rows33, sectionOf(2, 33), table);
    // 33 is not in the table, 34 is "d" which is out of range for three options, so nothing is set.
    expect(result.filledFromTable).toBe(0);
    expect(result.questions.every(question => question.correctIndex === -1)).toBe(true);
  });

  it('refuses to map when the counts differ, and says why', () => {
    const table = parseAnswerKeyTable('answer key\n1 a 2 c 3 b 4 a 5 b');
    const result = reconcileAnswerKeys(rows, sectionOf(2), table);
    expect(result.filledFromTable).toBe(0);
    expect(result.skipped).toContain('numbered questions');
    expect(result.questions).toBe(rows);
  });

  it('does nothing when the sheet has no table', () => {
    const result = reconcileAnswerKeys(rows, sectionOf(3), null);
    expect(result.skipped).toBe('no answer table in the source');
    expect(result.questions).toBe(rows);
  });
});

/**
 * His paper prints its grid letter first, in five columns, and the transcription comes out as the
 * stream «أ 41 | أ 31 | أ 21 | د 11 | أ 1 | د 42 | د 32 | د 22 | ج 12 | د 2 …». Read number-first,
 * every letter pairs with the next number in the stream and the table shifts by one cell: question 1
 * takes the letter meant for 11 and question 5 the letter meant for 15, which re-answered 39 rows of
 * 47 in the editor while every other pass reported healthy. The cells below are that stream, cut to
 * the first five so the table is dense enough to be trusted.
 *
 * The reader also refuses a grid that reads equally well in both orders. That rule is deliberate and
 * is not covered by a test on purpose: a tie leaves each reading with about half the cells, so half a
 * grid never clears the density test above and the refusal is already reached without it. Do not
 * delete it as dead code - it is the guard for a sheet whose grid is dense both ways.
 */
const LETTER_FIRST_TABLE = `مفتاح الإجابات السريع (للمراجعة النهائية)
الإجابة | م | الإجابة | م | الإجابة | م | الإجابة | م | الإجابة | م
أ 1 | د 2 | ج 3 | ب 4 | أ 5`;

describe('a grid printed letter first', () => {
  it('pairs each letter with the number it is printed beside, not the next one', () => {
    const table = parseAnswerKeyTable(LETTER_FIRST_TABLE);
    expect(table?.entries.get(1)).toBe(0);
    expect(table?.entries.get(2)).toBe(3);
    expect(table?.entries.get(3)).toBe(2);
    expect(table?.entries.get(4)).toBe(1);
    expect(table?.entries.get(5)).toBe(0);
  });
  it('still reads a number-first sheet number first', () => {
    const table = parseAnswerKeyTable(TABLE);
    expect(table?.entries.get(1)).toBe(2);
    expect(table?.entries.get(15)).toBe(1);
  });
});
