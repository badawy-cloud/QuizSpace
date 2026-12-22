import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper, analyserToPipelineQuestions } from './questionPaperAnalyser';

// A text-layer bank that states "Answer: D." under every question and collects a
// space-separated key table at the end (the 65-question physiology bank shape).
const PAPER = [
  '1. What is the name of the apparatus shown in the figure?',
  'A. Electrocardiograph',
  'B. Sphygmomanometer',
  'C. Haemocytometer',
  'D. Kymograph',
  'Answer: D. The kymograph records the response.',
  'Her point: the picture question',
  '2. In this experiment the heart preparation is taken from:',
  'A. The frog',
  'B. The rabbit',
  'C. The rat',
  'D. The pigeon',
  'Answer: A. The whole section is the frog heart.',
  'Her point: which animal',
  'Answer Key',
  'Q Ans Q Ans',
  '1 D 2 A',
].map(text => ({ text, bold: false }));

describe('english Answer: labels and space-separated key table', () => {
  it('resolves every row from the printed answer, with no key-table pollution', () => {
    const analysis = analyseQuestionPaper(PAPER);
    const rows = analyserToPipelineQuestions(analysis) as any[];
    expect(analysis.summary).toMatchObject({ blocks: 2, withAnswer: 2, needsModel: 0, keyEntries: 2 });
    expect(rows.map(row => row.correctIndex)).toEqual([3, 0]);
    expect(rows[0].options).toEqual(['Electrocardiograph', 'Sphygmomanometer', 'Haemocytometer', 'Kymograph']);
    expect(rows[1].options).toEqual(['The frog', 'The rabbit', 'The rat', 'The pigeon']);
    expect(rows[1].text).not.toContain('Her point');
  });
});
