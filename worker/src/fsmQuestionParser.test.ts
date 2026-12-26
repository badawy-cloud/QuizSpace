import { describe, expect, it } from 'vitest';
import { FsmQuestionParser, linkGlobalAnswerKeys } from './fsmQuestionParser';

const line = (text: string, pageNumber = 1) => ({ text, pageNumber });

describe('FSM question parser', () => {
  it('keeps wrapped stems and options across pages', () => {
    const result = FsmQuestionParser.parseLines([
      line('MCQ'),
      line('15- Which animal has a question stem that', 7),
      line('continues on the next page?', 7),
      line('A- First option', 7),
      line('continues here', 8),
      line('B- Second option', 8),
      line('C- Third option', 8),
      line('D- Fourth option', 8),
      line('Page 8 of 12', 8),
    ]);

    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].rawNumber).toBe('15');
    expect(result.questions[0].stem).toContain('continues on the next page?');
    expect(result.questions[0].options[0].text).toBe('First option continues here');
    expect(result.questions[0].sourcePages).toEqual([7, 8]);
  });

  it('splits inline options and extracts explicit answers', () => {
    const result = FsmQuestionParser.parseLines([
      line('1- Choose the correct answer'),
      line('A- Alpha | B- Beta | C- Gamma | D- Delta'),
      line('Answer: C'),
    ]);

    expect(result.questions[0].options.map(option => option.text)).toEqual(['Alpha', 'Beta', 'Gamma', 'Delta']);
    expect(result.questions[0].correctAnswer).toBe('c- Gamma');
    expect(result.questions[0].options[2].isCorrect).toBe(true);
  });

  it('collects a global answer key and links it by section before number-only fallback', () => {
    const parsed = FsmQuestionParser.parseLines([
      line('Biology MCQ'),
      line('1- First question'),
      line('A- Alpha'),
      line('B- Beta'),
      line('C- Gamma'),
      line('D- Delta'),
      line('Answer Key'),
      line('1-C'),
    ]);

    const linked = linkGlobalAnswerKeys(parsed.questions, parsed.answerKeyEntries);
    expect(parsed.answerKeyEntries).toHaveLength(1);
    expect(linked[0].correctAnswer).toBe('c- Gamma');
    expect(linked[0].options[2].visualCue).toBe('answer_key');
  });
});

describe('linkGlobalAnswerKeys as the authority of a literal (no-image) file', () => {
  const question = (rawNumber: string, correctAnswer: string) => ({
    rawNumber, sectionTitle: '', questionType: 'mcq' as const, stem: `سؤال ${rawNumber}`,
    options: [
      { letter: 'أ', text: 'خيار أول' }, { letter: 'ب', text: 'خيار ثان' },
      { letter: 'ج', text: 'خيار ثالث' }, { letter: 'د', text: 'خيار رابع' },
    ],
    correctAnswer, explanation: '', sourceText: '', rawSpan: '',
  });
  it('lets the printed grid replace the model answer and counts it', () => {
    const report = { fromGrid: 0, supersededModel: 0, modelKept: 0 };
    const rows = linkGlobalAnswerKeys(
      [question('1', 'ب - خيار ثان')] as any,
      [{ rawNumber: '1', answerValue: 'ج', sectionHint: '', sourcePage: 1 }] as any,
      report, { gridIsAuthority: true },
    );
    expect(rows[0].options.find((option: any) => option.isCorrect)?.letter).toBe('ج');
    expect(report).toEqual({ fromGrid: 1, supersededModel: 1, modelKept: 0 });
  });
  it('leaves exactly one flagged option when it supersedes the model, so the index moves', () => {
    // The parser flags the option the model chose. The caller takes the first flagged option, so a
    // superseded row must lose that flag - otherwise the grid adds a second one and the model's wins.
    const report = { fromGrid: 0, supersededModel: 0, modelKept: 0 };
    const row: any = question('1', 'ب - خيار ثان');
    row.options[1] = { ...row.options[1], isCorrect: true };
    const rows = linkGlobalAnswerKeys(
      [row] as any,
      [{ rawNumber: '1', answerValue: 'ج', sectionHint: '', sourcePage: 1 }] as any,
      report, { gridIsAuthority: true },
    );
    const flagged = rows[0].options.map((option: any, index: number) => (option.isCorrect ? index : -1)).filter((index: number) => index >= 0);
    expect(flagged).toEqual([2]);
    expect(rows[0].options.findIndex((option: any) => option.isCorrect)).toBe(2);
    expect(rows[0].correctAnswer).toBe('ج- خيار ثالث');
    expect(report).toEqual({ fromGrid: 1, supersededModel: 1, modelKept: 0 });
  });
  it('keeps the model answer when the grid has no entry for that number', () => {
    const report = { fromGrid: 0, supersededModel: 0, modelKept: 0 };
    const rows = linkGlobalAnswerKeys(
      [question('2', 'ب - خيار ثان')] as any,
      [{ rawNumber: '1', answerValue: 'ج', sectionHint: '', sourcePage: 1 }] as any,
      report, { gridIsAuthority: true },
    );
    expect(rows[0].correctAnswer).toBe('ب - خيار ثان');
    expect(report).toEqual({ fromGrid: 0, supersededModel: 0, modelKept: 1 });
  });
  it('still only fills gaps when the grid is not the authority', () => {
    const rows = linkGlobalAnswerKeys(
      [question('1', 'ب - خيار ثان')] as any,
      [{ rawNumber: '1', answerValue: 'ج', sectionHint: '', sourcePage: 1 }] as any,
    );
    expect(rows[0].correctAnswer).toBe('ب - خيار ثان');
  });
});
