import { describe, expect, it } from 'vitest';
import { numberedQuestionLines } from './coverageGap';

// The scan reading of his own exported paper, verbatim: the paper's numbers arrive in markdown
// emphasis, which is the reader's markup and not the paper's.
const MARKED_UP = `**1.** صدر الإعلان العالمي لحقوق الإنسان في عام:
(أ) 1948 (ب) 1945 (ج) 1954 (د) 1966

**2.** عدد مواد الإعلان العالمي لحقوق الإنسان:
(أ) 20 مادة (ب) 50 مادة (ج) 10 مواد (د) 30 مادة`;

describe('the paper\'s own numbers when the reading marks them up', () => {
  it('reads numbers written in markdown bold', () => {
    const questions = numberedQuestionLines(MARKED_UP);
    expect(questions.map(question => question.number)).toEqual([1, 2]);
    expect(questions[0].stem).toContain('صدر الإعلان العالمي');
    expect(questions[1].stem).toContain('عدد مواد الإعلان');
  });

  it('reads a number that stands alone in bold, taking the next line as its stem', () => {
    const questions = numberedQuestionLines('**3.**\n\nما هي أهداف الإعلان العالمي لحقوق الإنسان؟');
    expect(questions.map(question => question.number)).toEqual([3]);
    expect(questions[0].stem).toContain('أهداف الإعلان');
  });

  it('still reads the plain forms the text layer writes', () => {
    const questions = numberedQuestionLines('40 ليس من أبعاد المشكلة السيكانية:\n41) من صاحب نظرية الدفعة القوية:\n42 - ما مداخل تعريف التنمية:');
    expect(questions.map(question => question.number)).toEqual([40, 41, 42]);
  });

  it('still refuses a key grid that opens with numbers', () => {
    expect(numberedQuestionLines('1 أ 11 د 21 أ 31 أ 41 أ')).toEqual([]);
  });

  it('refuses a check-mark page: the numbers are there, the questions are not', () => {
    const checkMarks = '**1.** ✓\n\n**2.** ☑ 20 (d) 50 (b)\n\n**3.** ☑';
    expect(numberedQuestionLines(checkMarks)).toEqual([]);
  });
});
