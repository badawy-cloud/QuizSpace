import { describe, expect, it } from 'vitest';
import { countQuestionMarkers, inspectExtraction, looksLikeTableRow } from './suspicion';

// The five real papers this was built from, reduced to the shape that made them fail.
describe('is this extraction believable', () => {
  it('flags the answer-key table that turned into 22 questions', () => {
    const rows = Array.from({ length: 22 }, (_, index) => ({
      text: index % 2 === 0 ? 'E D E C A E' : 'A D A A B A',
      type: 'essay',
      options: [],
      correctAnswer: '',
      correctIndex: -1,
    }));
    const verdict = inspectExtraction(rows, 'EXAM 2 KEY 1046 All Sections Spring 2014 No. Buff Cherry Green');
    expect(verdict.suspicious).toBe(true);
    expect(verdict.reasons).toContain('table_like_question');
    expect(verdict.reasons).toContain('missing_answers');
  });

  it('flags the scanned exam that lost every answer', () => {
    const rows = Array.from({ length: 31 }, (_, index) => ({
      text: `Question number ${index + 1} asks about the block on the table?`,
      type: 'mcq',
      options: ['a', 'b', 'c'],
      correctAnswer: '',
      correctIndex: -1,
    }));
    const verdict = inspectExtraction(rows, '1) What is the angular frequency? 2) What is the maximum velocity?');
    expect(verdict.reasons).toContain('missing_answers');
    expect(verdict.suspicious).toBe(true);
  });

  it('flags an essay paper shredded into hundreds of questions', () => {
    const rows = Array.from({ length: 175 }, (_, index) => ({
      text: `اشرح بالتفصيل النقطة رقم ${index} من المحتوى المذكور في الفقرة السابقة`,
      type: 'essay',
      options: [],
      correctAnswer: '',
      correctIndex: -1,
    }));
    const source = 'السؤال الأول: تكلم عن التحليل الفني\nالسؤال الثاني: اذكر مبادئ التدريب\n' + '؟ '.repeat(40);
    const verdict = inspectExtraction(rows, source);
    expect(verdict.reasons).toContain('count_mismatch');
  });

  it('flags a clean text exam that produced nothing', () => {
    const verdict = inspectExtraction([], '1) Solve the system. 2) Find the eigenvalues. 3) Compute the rank?');
    expect(verdict.reasons).toContain('no_questions');
    expect(verdict.suspicious).toBe(true);
  });

  it('passes a paper that is actually right', () => {
    const rows = Array.from({ length: 25 }, (_, index) => ({
      text: `What does the block do in case number ${index + 1} when it is released from rest?`,
      type: 'mcq',
      options: ['a', 'b', 'c'],
      correctAnswer: 'b',
      correctIndex: 1,
    }));
    const source = Array.from({ length: 25 }, (_, index) => `${index + 1}) What does the block do?`).join('\n');
    const verdict = inspectExtraction(rows, source, { answersExpected: true });
    expect(verdict).toEqual(expect.objectContaining({ suspicious: false, reasons: [], extracted: 25 }));
  });

  it('does not demand answers from a paper that prints none', () => {
    const rows = Array.from({ length: 14 }, (_, index) => ({
      text: `Problem ${index + 1}: solve the linear system and give the answer in the box`,
      type: 'essay',
      options: [],
      correctAnswer: '',
      correctIndex: -1,
    }));
    const source = Array.from({ length: 14 }, (_, index) => `Problem ${index + 1} (4 %)`).join('\n');
    const verdict = inspectExtraction(rows, source, { answersExpected: false });
    expect(verdict.reasons).not.toContain('missing_answers');
  });

  it('recognises the shapes that are not questions', () => {
    expect(looksLikeTableRow('E D E C A E')).toBe(true);
    expect(looksLikeTableRow('1 2 3 4 5')).toBe(true);
    expect(looksLikeTableRow('A')).toBe(true);
    expect(looksLikeTableRow('')).toBe(true);
    expect(looksLikeTableRow('What is the angular frequency of the oscillation?')).toBe(false);
  });

  it('counts the paper own markers', () => {
    expect(countQuestionMarkers('')).toBe(0);
    expect(countQuestionMarkers('1) a? 2) b? 3) c?')).toBeGreaterThanOrEqual(3);
  });
});
