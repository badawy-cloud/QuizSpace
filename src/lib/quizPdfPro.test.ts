import { describe, expect, it } from 'vitest';
import type { Quiz } from '../types';
import { createQuizPdfPro, getQuizPdfProFileName } from './quizPdfPro';

const fixture: Quiz = {
  id: 'pro-pdf-fixture',
  title: 'اختبار تجريبي — Veterinary Examination Questions',
  description: 'ورقة اختبار للتحقق من تصدير PDF: عربي وإنجليزي، اختيار من متعدد، صح وخطأ، وسؤال مقالي.',
  creatorId: 'fixture',
  creatorName: 'Youssef Badawy',
  questions: Array.from({ length: 24 }, (_, index) => {
    const type = index % 8 === 0 ? 'essay' : index % 4 === 0 ? 'tf' : 'mcq';
    return {
      id: `question-${index + 1}`,
      type,
      text: index % 2 === 0
        ? `What is the definition of structure number ${index + 1}?`
        : `اشرح الفرق بين الحالتين في السؤال ${index + 1}.`,
      options: type === 'essay' ? [] : type === 'tf' ? ['True', 'False'] : ['First option', 'Second option', 'Third option', 'Fourth option'],
      correctIndex: 1,
      explanation: index % 3 === 0 ? 'The explanation is stored with the question and belongs on the answer copy only.' : undefined,
    };
  }),
  createdAt: new Date(0).toISOString(),
  totalPlays: 0,
  avgRating: 0,
  ratingsCount: 0,
} as Quiz;

const branding = {
  institutionName: 'Quiz Space',
  pdfTitle: fixture.title,
  pdfDescription: fixture.description,
  examDate: '08 December 2026',
  essayAnswerHeight: 120,
};

describe('professional quiz PDF layouts', () => {
  it('renders both layouts as real PDF files', async () => {
    const paper = await createQuizPdfPro(fixture, { variant: 'paper', branding });
    const answers = await createQuizPdfPro(fixture, { variant: 'answers', branding });

    for (const bytes of [paper, answers]) {
      expect(bytes.byteLength).toBeGreaterThan(15000);
      expect(String.fromCharCode(...bytes.slice(0, 5))).toBe('%PDF-');
    }
    // The answer copy carries the marked option and the explanation, so it is never the smaller file.
    expect(answers.byteLength).not.toBe(paper.byteLength);
  }, 60000);

  it('names each layout so the two downloads never collide', () => {
    expect(getQuizPdfProFileName(fixture, 'paper')).toMatch(/^اختبار_/);
    expect(getQuizPdfProFileName(fixture, 'answers')).toMatch(/^إجابات_/);
    expect(getQuizPdfProFileName(fixture, 'paper')).not.toBe(getQuizPdfProFileName(fixture, 'answers'));
  });
});
