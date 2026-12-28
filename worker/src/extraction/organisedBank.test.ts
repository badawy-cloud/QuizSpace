import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper, analyserToPipelineQuestions, splitOptionsOnOneLine } from './questionPaperAnalyser';
import { buildPdfTextLines } from '../pdfTextLines';

/**
 * The organised-bank shape (Final_bank, 56 pages): options in two columns printed "a- x  b- y" with
 * the answer bold, a true/false table whose answer sits in its own column, and short-notes essay
 * questions whose model answer is a numbered list. The first live run merged every option pair,
 * lost the whole true/false section, and turned enumerate answers into garbled MCQs: 429 of 544.
 */
describe('organised bank shapes', () => {
  it('splits dash options that share a line', () => {
    expect(splitOptionsOnOneLine('a- Buller b- Colour-marked')).toEqual([
      { label: 'a', text: 'Buller' },
      { label: 'b', text: 'Colour-marked' },
    ]);
    expect(splitOptionsOnOneLine('c- Free martin d- Hermaphrodite')).toHaveLength(2);
    // A dash inside ordinary wording is not an option marker.
    expect(splitOptionsOnOneLine('a- A well-known e- mail address')).toEqual([]);
  });

  it('reads side-by-side options as separate lines, each with its own bold', () => {
    const item = (str: string, x: number, width: number, bold = false) => ({
      str, transform: [10, 0, 0, 10, x, 700], width, bold,
    });
    const lines = buildPdfTextLines([
      item('a- Buller', 53, 45),
      item(' ', 98, 210),
      item('b- Doe', 308, 35, true),
    ]);
    expect(lines.map(line => [line.text, line.bold])).toEqual([
      ['a- Buller', false],
      ['b- Doe', true],
    ]);
  });

  it('reads a true/false table, wrapped statements included', () => {
    const paper = [
      'PART 1: MULTIPLE CHOICE QUESTIONS (MCQ)',
      '1. What is an adult female Rabbit called?',
      'a- Boiler', 'b- Doe', 'c- Kindle', 'd- Queen',
      'PART 2: TRUE & FALSE QUESTIONS',
      '# Statement Answer',
      '1 A castrated male horse of any age is called Segg. ✘ FALSE',
      'A group of individuals which have certain common characteristics that distinguish them from',
      '2 ✔ TRUE',
      'other groups of individuals is called species.',
      '3 Pack is the name for the group of dogs. ✔ TRUE',
      'PART 3: SHORT NOTES QUESTIONS',
      '1. Enumerate factors affecting management?',
      'Factors affecting management include:',
      '1- Species.', '2- Breed.', '3- Individuality.',
      '2. What is the difference between hermaphrodite and intersexual animal?',
      'Hermaphrodite: structurally abnormal organs. Intersexual: organs simulating both sexes.',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => row.type)).toEqual(['mcq', 'tf', 'tf', 'tf', 'essay', 'essay']);
    expect(rows.slice(1, 4).map(row => row.correctAnswer)).toEqual(['False', 'True', 'True']);
    expect(rows[2].text).toContain('other groups of individuals is called species.');
    expect(rows[4].options).toEqual([]);
    expect(rows[4].correctAnswer).toContain('1- Species.');
    expect(rows[4].correctAnswer).toContain('3- Individuality.');
    expect(rows[5].correctAnswer).toContain('Hermaphrodite:');
    // Numbering restarts per section, and the section travels with the row.
    expect(rows.map(row => row.paperSection)).toEqual(['mcq', 'tf', 'tf', 'tf', 'essay', 'essay']);
  });

  it('keeps a wrapped bold option as the answer', () => {
    const lines = [
      { text: '28. What is the advantage of spaying in Bitch?', bold: true },
      { text: 'a- Increase the chance of breast cancer', bold: false },
      { text: 'b- Increase the control of owner over Bitch', bold: true },
      { text: 'reproduction', bold: false },
      { text: 'c- Increase the number of pups', bold: false },
      { text: 'd- Increase the number of unwanted Dogs', bold: false },
    ];
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(lines)) as any[];
    expect(rows).toHaveLength(1);
    expect(rows[0].correctAnswer).toBe('Increase the control of owner over Bitch reproduction');
  });
});
