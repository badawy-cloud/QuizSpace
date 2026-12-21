import { describe, expect, it } from 'vitest';
import { readColumns } from '../pdfColumns';
import { COLUMN_BREAK } from '../pdfColumns';
import { analyseQuestionPaper } from './questionPaperAnalyser';

/**
 * A two-column sheet stores its text in drawing order, so the columns alternate line by line: every stem
 * was cut in half and paired with a question from the other column. p4 is that sheet.
 */
const line = (text: string, x: number, right: number) => ({ text, bold: false, x, right });

describe('a two-column page is read down each column', () => {
  it('reads the left column, then the right, with a break between', () => {
    const lines = [
      line('1. Which of these is a compartment of the', 40, 300),
      line('2. يرتفع السعر من 20 إلى 25', 320, 560),
      line('ruminant stomach?', 40, 260),
      line('بنسبة كم في المئة؟', 320, 520),
      line('أ) الكبد', 40, 140),
      line('أ) 20%', 320, 400),
      line('ب) المعدة', 40, 150),
      line('ب) 25%', 320, 400),
      line('ج) الرئة', 40, 140),
      line('ج) 50%', 320, 400),
    ];
    const result = readColumns(lines);
    expect(result.columns).toBe(2);
    const texts = result.lines.map((entry: { text: string }) => entry.text);
    expect(texts.indexOf('ruminant stomach?')).toBeGreaterThan(texts.indexOf('1. Which of these is a compartment of the'));
    expect(texts.indexOf(COLUMN_BREAK)).toBeGreaterThan(texts.indexOf('ج) الرئة'));
    expect(texts[texts.length - 1]).toBe('ج) 50%');
  });

  it('keeps a line that crosses the middle in the column it starts in', () => {
    const lines = [
      line('1. Which of these is a compartment of the ruminant stomach?', 40, 560),
      line('2. يرتفع السعر من 20 إلى 25 بنسبة كم في المئة؟', 320, 560),
      line('أ) الكبد', 40, 140),
      line('أ) 20%', 320, 400),
      line('ب) المعدة', 40, 150),
      line('ب) 25%', 320, 400),
      line('ج) الرئة', 40, 140),
      line('ج) 50%', 320, 400),
      line('د) القلب', 40, 140),
      line('د) 75%', 320, 400),
    ];
    const result = readColumns(lines);
    const texts = result.lines.map((entry: { text: string }) => entry.text);
    expect(texts[0]).toContain('compartment of the ruminant stomach?');
    expect(texts[texts.length - 1]).toBe('د) 75%');
  });

  it('leaves a single-column page exactly as it was', () => {
    const lines = [
      line('1. The corpus luteum secretes which hormone?', 60, 540),
      line('a) Estrogen', 60, 200),
      line('b) Progesterone', 60, 220),
      line('2. Which hormone triggers ovulation in cattle?', 60, 540),
      line('a) FSH', 60, 160),
      line('b) LH', 60, 150),
      line('3. Fertilization normally takes place in the:', 60, 540),
      line('a) Uterus', 60, 160),
      line('b) Ampulla', 60, 170),
    ];
    const result = readColumns(lines);
    expect(result.columns).toBe(1);
    expect(result.lines).toBe(lines);
  });

  it('lets the analyser restart numbering at the column break', () => {
    const paper = [
      '1. Which of these is a compartment of the ruminant stomach?',
      'أ) الكبد',
      'ب) المعدة',
      COLUMN_BREAK,
      '2. يرتفع السعر من 20 إلى 25 بنسبة كم في المئة؟',
      'أ) 20%',
      'ب) 25%',
    ].join('\n');
    const analysed = analyseQuestionPaper(paper);
    expect(analysed.questions.length).toBe(2);
    expect(analysed.questions[1].number).toBe(2);
  });
});
