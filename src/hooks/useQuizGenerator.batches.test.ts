import { describe, expect, it, vi } from 'vitest';

vi.mock('@tanstack/react-query', () => ({
  useQuery: vi.fn(),
  useMutation: vi.fn(),
  useQueryClient: vi.fn(),
}));
vi.mock('../lib/db', () => ({ createQuiz: vi.fn() }));
vi.mock('../services/openrouterService', () => ({ generateWithOpenRouter: vi.fn() }));

import { generateQuestionBatches } from './useQuizGenerator';
import { validateAndCleanQuiz } from './useQuizzes';

const question = (text: string) => ({
  text,
  type: 'mcq' as const,
  options: ['أ', 'ب'],
  correctIndex: 0,
  explanation: '',
});

describe('generateQuestionBatches', () => {
  it('excludes stems already dealt and dedupes repeats across batches', async () => {
    const seenExclusions: string[][] = [];
    const batches = [
      [question('ما عاصمة مصر؟'), question('ما عاصمة فرنسا؟')],
      // The provider repeats batch one despite the exclusion list.
      [question('ما عاصمة مصر؟'), question('ما عاصمة اليابان؟')],
    ];
    let call = 0;
    const generate = vi.fn(async (_prompt: string, _amount: number, excluded?: string[]) => {
      seenExclusions.push([...(excluded || [])]);
      return { title: 'عواصم', description: '', questions: batches[call++] };
    });

    const result = await generateQuestionBatches({
      prompt: 'عواصم',
      totalQuestions: 4,
      batchSize: 2,
      excludedQuestions: [],
      automatic: false,
      onProgress: () => {},
      generate: generate as never,
    });

    expect(seenExclusions[0]).toEqual([]);
    expect(seenExclusions[1]).toEqual(['ما عاصمة مصر؟', 'ما عاصمة فرنسا؟']);
    expect(result.questions.map((q) => q.text)).toEqual([
      'ما عاصمة مصر؟',
      'ما عاصمة فرنسا؟',
      'ما عاصمة اليابان؟',
    ]);
    expect(result.duplicatesRemoved).toBe(1);
  });
});

describe('validateAndCleanQuiz option hygiene', () => {
  it('never fabricates placeholder options for a card without real ones', () => {
    expect(() => validateAndCleanQuiz({
      questions: [{ text: 'سؤال', type: 'mcq', options: ['واحد'], correctIndex: 0 }],
    })).toThrow('مفتاح إجابة موثوق');
  });

  it('collapses a duplicated option and keeps the answer on its text', () => {
    const quiz = validateAndCleanQuiz({
      questions: [{
        text: 'ما عاصمة مصر؟',
        type: 'mcq',
        options: ['القاهرة', 'الإسكندرية', 'القاهرة'],
        correctIndex: 2,
      }],
    });
    expect(quiz.questions[0].options).toEqual(['القاهرة', 'الإسكندرية']);
    expect(quiz.questions[0].correctIndex).toBe(0);
  });
});
