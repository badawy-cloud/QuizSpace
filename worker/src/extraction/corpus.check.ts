import { describe, it } from 'vitest';
import fs from 'node:fs';
import { readPdfTextLayer } from './pdfTextLayer';
import { analyseQuestionPaper, analyserToPipelineQuestions } from './questionPaperAnalyser';

/**
 * Offline scoreboard: what the text-layer analyser reads from each corpus paper, against its truth file.
 * No model, no account: this is the floor a run has to beat.
 */
const PAPERS = [
  ['p1', '/downloads/p1_eng_dot_check-c302f79f.pdf', '/downloads/p1_eng_dot_check-9c4cbec9.json'],
  ['p3', '/downloads/p3_ar_arabicnum_key-9768e083.pdf', '/downloads/p3_ar_arabicnum_key-942b920e.json'],
  ['p4', '/downloads/p4_mixed_twocol-2abb4180.pdf', '/downloads/p4_mixed_twocol-d47f7f30.json'],
  ['p7', '/downloads/p7_table_options-31c888ac.pdf', '/downloads/p7_table_options-41fd6fd6.json'],
];

const norm = (value: unknown) => String(value ?? '')
  .normalize('NFKC')
  .replace(/[\u0660-\u0669]/g, d => String(d.charCodeAt(0) - 0x0660))
  .replace(/[\u200E\u200F\u202A-\u202E\u2066-\u2069]/g, '')
  .replace(/[^\p{L}\p{N}]+/gu, '')
  .toLocaleLowerCase();

describe('corpus: the text layer alone', () => {
  for (const [name, pdfPath, truthPath] of PAPERS) {
    it(`${name}`, async () => {
      const truth = JSON.parse(fs.readFileSync(truthPath, 'utf8'));
      const data = new Uint8Array(fs.readFileSync(pdfPath));
      const layer = await readPdfTextLayer(data);
      const lines = layer?.lines || [];
      const analysis = analyseQuestionPaper(lines);
      const rows = analyserToPipelineQuestions(analysis);
      const byNumber = new Map<number, any>(rows.map((row: any) => [Number(row.number), row]));
      let covered = 0;
      let right = 0;
      let wrong = 0;
      let unanswered = 0;
      const misses: string[] = [];
      for (const question of truth.questions) {
        const row = byNumber.get(Number(question.n));
        if (!row) { misses.push(`missing Q${question.n}`); continue; }
        covered += 1;
        const got = norm(row.correctAnswer);
        const want = norm(question.options?.[question.answer_index]);
        // The index is the answer: a paper's own option text can be spelled differently from the truth
        // file (an OCR'd "البالستيدة" for "البلاستيدة") and that is not a wrong answer.
        const gotIndex = Number.isInteger(row.correctIndex) ? Number(row.correctIndex) : -1;
        if (!got) { unanswered += 1; if (misses.length < 12) misses.push(`Q${question.n} no answer (want ${question.answer})`); }
        else if (gotIndex === Number(question.answer_index) || got === want) right += 1;
        else { wrong += 1; if (misses.length < 12) misses.push(`Q${question.n} got ${gotIndex} "${row.correctAnswer}" want ${question.answer_index} "${question.options?.[question.answer_index]}"`); }
      }
      console.log(`[${name}] truth=${truth.total} rows=${rows.length} covered=${covered} right=${right} wrong=${wrong} unanswered=${unanswered} path=${layer?.path} boldLines=${layer?.boldLines.length} summary=${JSON.stringify(analysis.summary)}`);
      console.log(`[${name}] misses: ${misses.slice(0, 12).join(' | ')}`);
      if (process.env.DUMP === name) {
        for (const row of rows as any[]) console.log(`  ROW ${row.number} src=${row.answerSource} idx=${row.correctIndex} ans=${JSON.stringify(row.correctAnswer)} opts=${JSON.stringify(row.options)} text=${String(row.text).slice(0, 70)}`);
      }
    }, 60_000);
  }
});
