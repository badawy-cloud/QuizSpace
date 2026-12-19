import { describe, expect, it } from 'vitest';
import { buildPlayerStats, playerStatsFromUserStats, summarizeCompletions } from './playerStats';
import { calculateUserLevel } from './levelingSystem';

/**
 * These assertions are the contract the screens depend on: one XP, one level, one accuracy, and
 * reward points that are never allowed to stand in for XP.
 */
describe('playerStats', () => {
  it('counts every attempt and averages each quiz best, the way get_leaderboard does', () => {
    const summary = summarizeCompletions([
      { quizId: 'q1', score: 2, totalQuestions: 2 },
      { quizId: 'q2', score: 1, totalQuestions: 100 },
    ]);
    expect(summary.solved).toBe(2);
    // Best per quiz is 100% and 1%; the board prints the plain mean of those, 51%.
    // A score/total ratio would say 3%.
    expect(summary.accuracy).toBe(51);
    expect(summary.perfect).toBe(1);
    expect(summary.best).toBe(100);
  });

  it('keeps only the best attempt per quiz, so a retake cannot lower accuracy', () => {
    const summary = summarizeCompletions([
      { quizId: 'q1', score: 1, totalQuestions: 4 },
      { quizId: 'q1', score: 4, totalQuestions: 4 },
      { quizId: 'q2', score: 1, totalQuestions: 4 },
    ]);
    expect(summary.solved).toBe(3);
    // q1 best 100, q2 25 -> 62.5 -> 63. Averaging all three attempts would say 50.
    expect(summary.accuracy).toBe(63);
  });

  it('reports accuracy as null, not zero, when nothing was solved', () => {
    expect(summarizeCompletions([])).toEqual({ solved: 0, accuracy: null, perfect: 0, best: 0 });
    expect(summarizeCompletions(null).accuracy).toBeNull();
  });

  it('ignores rows with no question count instead of counting them as failures', () => {
    const summary = summarizeCompletions([
      { score: 3, totalQuestions: 4 },
      { score: 0, totalQuestions: 0 },
    ]);
    expect(summary.accuracy).toBe(75);
    expect(summary.solved).toBe(2);
  });

  it('derives the level from XP on the same ladder as the roadmap and the board', () => {
    const stats = buildPlayerStats({ userId: 'u1', xp: 105555 });
    expect(stats.level).toBe(calculateUserLevel(105555));
    expect(stats.level).toBe(34);
    expect(stats.levelInfo.isMaxLevel).toBe(false);
  });

  it('never lets reward points become the XP figure, or XP become the points figure', () => {
    const stats = buildPlayerStats({ userId: 'u1', xp: 78, points: 1067965, coins: 1012326, rewardLevel: 6 });
    expect(stats.xp).toBe(78);
    expect(stats.points).toBe(1067965);
    expect(stats.coins).toBe(1012326);
    expect(stats.level).toBe(calculateUserLevel(78));
    expect(stats.rewardLevel).toBe(6);
  });

  it('reports a missing balance as zero rather than borrowing another number', () => {
    const stats = buildPlayerStats({ userId: 'u1', xp: 500 });
    expect(stats.points).toBe(0);
    expect(stats.coins).toBe(0);
    expect(stats.created).toBe(0);
    expect(stats.solved).toBe(0);
    expect(stats.accuracy).toBeNull();
  });

  it('builds the same summary from a profile row', () => {
    const stats = playerStatsFromUserStats({
      userId: 'u2',
      name: 'QA',
      xp: 1200,
      points: 40,
      coins: 9,
      rewardLevel: 2,
      createdQuizzes: [{ id: 'q1' }, { id: 'q2' }] as any,
      completions: [
        { score: 4, totalQuestions: 5 },
        { score: 5, totalQuestions: 5 },
      ] as any,
    });
    expect(stats).not.toBeNull();
    expect(stats!.xp).toBe(1200);
    expect(stats!.level).toBe(calculateUserLevel(1200));
    expect(stats!.points).toBe(40);
    expect(stats!.coins).toBe(9);
    expect(stats!.solved).toBe(2);
    expect(stats!.accuracy).toBe(90);
    expect(stats!.created).toBe(2);
    expect(stats!.hasData).toBe(true);
  });

  it('returns null for no profile at all', () => {
    expect(playerStatsFromUserStats(null)).toBeNull();
  });
});
