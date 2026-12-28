// @vitest-environment jsdom
import { describe, expect, it } from 'vitest';
import { saveExtractedQuizDraft, loadExtractedQuizDraft } from './quizCreatorDraft';
import { aiSolveTargets, applyAiSolveProposals, parseAiSolveProposals } from './aiSolveProposals';
import { questionReviewFlags, summariseReview } from './questionReviewState';

const mcq = (over: any = {}) => ({ text: 'Q?', type: 'mcq' as const, options: ['10 meters', '25 meters'], correctIndex: 0, ...over });

describe('aiSolveTargets', () => {
  it('targets unsolved and doubtful, skips clean confirmed and empty', () => {
    const qs = [
      mcq({ answerSource: 'marked' }),
      mcq({ correctIndex: -1, answerSource: 'none' }),
      mcq({ reviewRequired: true }),
      mcq({ text: '  ', correctIndex: -1 }),
      { text: 'Essay?', type: 'essay' as const, options: [], correctAnswer: '' },
    ];
    expect(aiSolveTargets(qs as any)).toEqual([1, 2, 4]);
  });
});

describe('applyAiSolveProposals (accept = review done)', () => {
  const doubtful = () => mcq({
    correctIndex: 1, answerSource: 'reviewed', reviewRequired: true,
    ocrReview: true, textUnclear: 'x', languageMismatch: 'options',
  });
  const proposal = new Map([[0, { correctIndex: 0, correctAnswer: '10 meters', explanation: 'why' }]]);

  it('accepting one clears every doubtful flag and drops counts/button targets', () => {
    const qs = [doubtful(), doubtful()];
    const next = applyAiSolveProposals(qs as any, proposal, [0]);
    expect(next[0].correctIndex).toBe(0);
    expect(next[0].answerSource).toBe('ai-accepted');
    expect(questionReviewFlags(next[0] as any)).toEqual([]);
    expect(summariseReview(next as any).needsReview).toBe(1);
    expect(aiSolveTargets(next as any)).toEqual([1]);
    // untouched row keeps its state; original array not mutated
    expect(qs[0].reviewRequired).toBe(true);
  });

  it('accept-all leaves zero needs-review and zero solve targets', () => {
    const qs = [doubtful(), mcq({ correctIndex: -1, answerSource: 'none', reviewRequired: true })];
    const all = new Map([
      [0, { correctIndex: 0, correctAnswer: '10 meters', explanation: '' }],
      [1, { correctIndex: 1, correctAnswer: '25 meters', explanation: '' }],
    ]);
    const next = applyAiSolveProposals(qs as any, all, [0, 1]);
    const summary = summariseReview(next as any);
    expect(summary.needsReview).toBe(0);
    expect(summary.noKey).toBe(0);
    expect(aiSolveTargets(next as any)).toEqual([]);
    next.forEach(q => expect(questionReviewFlags(q as any)).toEqual([]));
  });

  it('cleared state persists through draft save/reload', () => {
    window.localStorage.clear();
    const next = applyAiSolveProposals([doubtful()] as any, proposal, [0]);
    expect(saveExtractedQuizDraft({
      ownerId: 'qa-user', title: 't', description: '', category: 'c', timeLimit: 10,
      questions: next as any, fileName: 'f.pdf', fileType: 'pdf',
    })).toBe(true);
    const loaded = loadExtractedQuizDraft('qa-user')!.questions[0] as any;
    expect(loaded.reviewRequired).toBe(false);
    expect(loaded.answerSource).toBe('ai-accepted');
    expect(questionReviewFlags(loaded)).toEqual([]);
    expect(aiSolveTargets([loaded])).toEqual([]);
  });
});

describe('parseAiSolveProposals', () => {
  it('validates index/options and drops guesses outside the row', () => {
    const batch = [{ index: 5, question: mcq() as any }, { index: 6, question: mcq() as any }];
    const got = parseAiSolveProposals('{"answers":[{"index":5,"correctIndex":1,"explanation":"why"},{"index":6,"correctIndex":9,"correctAnswer":"nope"},{"index":99,"correctIndex":0}]}', batch);
    expect([...got.keys()]).toEqual([5]);
    expect(got.get(5)?.correctAnswer).toBe('25 meters');
  });
  it('returns empty on garbage', () => {
    expect(parseAiSolveProposals('not json', []).size).toBe(0);
  });
});
