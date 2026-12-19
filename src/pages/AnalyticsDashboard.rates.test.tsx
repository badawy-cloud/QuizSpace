import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { AnalyticsDashboard } from './AnalyticsDashboard';
import type { PlayerStats } from '../lib/playerStats';
import { getUserLevelInfo } from '../lib/levelingSystem';

// The page printed "أفضل دقة وصلت إلى -%Infinity-%": the solved count came from the server while
// the attempt rows had not loaded, and Math.max() over an empty array is -Infinity. A rate is a
// number or nothing; nothing must never be formatted into the sentence.

function stats(overrides: Partial<PlayerStats> = {}): PlayerStats {
  const levelInfo = getUserLevelInfo(106755);
  return {
    userId: 'u1',
    xp: 106755,
    level: levelInfo.level,
    levelInfo,
    points: 0,
    coins: 0,
    rewardLevel: 1,
    solved: 126,
    accuracy: 69,
    perfect: 77,
    best: 100,
    created: 67,
    hasData: true,
    ...overrides,
  };
}

function render(playerStats: PlayerStats | null) {
  return renderToStaticMarkup(
    <AnalyticsDashboard userId="u1" quizzes={[]} completions={[]} lang="en" playerStats={playerStats} />,
  );
}

describe('a rate on the analytics page is a number or nothing', () => {
  it('never prints -Infinity when the server count is known but the rows are not', () => {
    const html = render(stats());
    expect(html).not.toContain('Infinity');
    expect(html).not.toContain('NaN');
    expect(html).toContain('69%');
  });

  it('takes the best attempt from the server when there are no rows to take it from', () => {
    const html = render(stats({ best: 100 }));
    expect(html).toContain('Best 100%');
  });

  it('drops the best-attempt figure rather than inventing one when nothing knows it', () => {
    const html = render(stats({ solved: 0, perfect: 0, accuracy: null, best: 0 }));
    expect(html).not.toContain('Infinity');
    expect(html).not.toContain('Best ');
    // With nothing to read the insight card is not rendered at all: the sentence is dropped
    // rather than printed with a placeholder.
    expect(html).toContain('No Study Records Found');
  });
});
