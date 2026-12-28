import { describe, expect, it } from 'vitest';
import { aiSolveTargets, parseAiSolveProposals } from './aiSolveProposals';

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
