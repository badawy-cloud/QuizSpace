import { describe, expect, it } from 'vitest';
import fs from 'node:fs';
import { readPdfTextLayer } from './pdfTextLayer';
import { analyseQuestionPaper, analyserToPipelineQuestions } from './questionPaperAnalyser';

/**
 * A question bank a customer gets out of Gemini: a canvas document exported to PDF from the browser.
 * Its text layer is in logical order and its answer sits on its own line under the options
 * («الإجابة الصحيحة: ب( 1948»), which is what the analyser's label rule is for. This file is the
 * contract for that class: ten questions, four options each, ten answers, no model.
 */
describe('a Gemini-exported Arabic question bank', () => {
  const data = new Uint8Array(fs.readFileSync('worker/src/fixtures/gemini-arabic-mcq.pdf'));

  it('is read from its own text layer', async () => {
    const layer = await readPdfTextLayer(data);
    expect(layer?.path).toBe('text');
    expect((layer?.chars || 0)).toBeGreaterThan(2000);
  });

  it('gives ten questions with four options and ten answers', async () => {
    const layer = await readPdfTextLayer(data);
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(layer?.lines || []));
    expect(rows.length).toBe(10);
    expect(rows.filter(row => (row.options as unknown[]).length === 4).length).toBe(10);
    expect(rows.filter(row => Number(row.correctIndex) >= 0).length).toBe(10);
  });

  it('reads the answer the sheet prints', async () => {
    const layer = await readPdfTextLayer(data);
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(layer?.lines || []));
    expect(String(rows[0].correctAnswer)).toContain('1948');
  });
});
