import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { AnalyticsDashboard } from './AnalyticsDashboard';
import type { PlayerStats } from '../lib/playerStats';
import { getUserLevelInfo } from '../lib/levelingSystem';
import type { QuizCompletion } from '../types';

// This page counted the completions array it was handed, so a player whose history is longer
// than one page saw a count of the page: live, the owner's analytics said "0 quizzes completed"
// while the same page printed a real accuracy. Accuracy and xp already prefer the server; these
// two numbers have to prefer it too, and an unread number is a dash, never a zero.

const oneAttempt: QuizCompletion[] = [
  {
    id: 'c1',
    quizId: 'q1',
    quizTitle: 'Quiz',
    takerId: 'u1',
    takerName: 'Player',
    score: 1,
    totalQuestions: 4,
    createdAt: '2026-01-01T00:00:00.000Z',
  },
];

function stats(overrides: Partial<PlayerStats> = {}): PlayerStats {
  const levelInfo = getUserLevelInfo(1200);
  return {
    userId: 'u1',
    xp: 1200,
    level: levelInfo.level,
    levelInfo,
    points: 0,
    coins: 0,
    rewardLevel: 1,
    solved: 32,
    accuracy: 81,
    perfect: 7,
    best: 100,
    created: 2,
    hasData: true,
    ...overrides,
  };
}

function render(playerStats: PlayerStats | null) {
  return renderToStaticMarkup(
    <AnalyticsDashboard
      userId="u1"
      quizzes={[]}
      completions={oneAttempt}
      lang="en"
      playerStats={playerStats}
    />,
  );
}

describe('analytics counts the player, not the page it was handed', () => {
  it('shows the server solved and perfect counts instead of the one loaded row', () => {
    const html = render(stats());
    expect(html).toMatch(/Quizzes Completed<\/span>\s*<span[^>]*>32<\/span>/);
    expect(html).toMatch(/Perfect Matches<\/span>\s*<span[^>]*>7<\/span>/);
  });

  it('shows a dash for both when the read failed, never a zero', () => {
    const html = render(stats({ solved: 0, perfect: 0, accuracy: null, loadFailed: true }));
    expect(html).toMatch(/Quizzes Completed<\/span>\s*<span[^>]*>—<\/span>/);
    expect(html).toMatch(/Perfect Matches<\/span>\s*<span[^>]*>—<\/span>/);
  });

  it('falls back to the loaded rows when no canonical stats were passed at all', () => {
    const html = render(null);
    expect(html).toMatch(/Quizzes Completed<\/span>\s*<span[^>]*>1<\/span>/);
  });
});
