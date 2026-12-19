import { describe, it } from 'vitest';
import fs from 'node:fs';
import { extractPdfTextContent } from '../documentExtraction';
import { analyseQuestionPaper, analyserToPipelineQuestions } from './questionPaperAnalyser';

describe('manual: exam80 through the text layer', () => {
  it('reports what the analyser gets from the PDF text layer', async () => {
    const data = new Uint8Array(fs.readFileSync('/downloads/w/exam80.pdf'));
    const text = await extractPdfTextContent(data);
    fs.writeFileSync('/tmp/exam80_textlayer_worker.txt', text);
    const result = analyseQuestionPaper(text);
    const rows = analyserToPipelineQuestions(result);
    const truth = JSON.parse(fs.readFileSync('/downloads/w/exam80_truth.json', 'utf8')) as Array<{ n: number; answer: string }>;
    const byNumber = new Map(truth.map(t => [t.n, t.answer]));
    let correct = 0, wrong = 0, unanswered = 0;
    const wrongSamples: Array<{ n: number; got: string; want: string }> = [];
    for (const row of rows) {
      const want = byNumber.get(Number(row.number));
      const got = String(row.correctAnswer ?? '').trim();
      if (!got) unanswered += 1;
      else if (want && got === want) correct += 1;
      else { wrong += 1; if (wrongSamples.length < 8) wrongSamples.push({ n: Number(row.number), got, want: String(want) }); }
    }
    console.log('TEXTLEN', text.length);
    console.log('SUMMARY', JSON.stringify(result.summary));
    console.log('ROWS', rows.length, 'CORRECT', correct, 'WRONG', wrong, 'UNANSWERED', unanswered);
    console.log('NEEDSMODEL', result.questions.filter(q => q.needsModel).length);
    console.log('SAMPLES', JSON.stringify(wrongSamples));
    console.log('FIRST', JSON.stringify(rows.slice(0, 3)));
  });
});
