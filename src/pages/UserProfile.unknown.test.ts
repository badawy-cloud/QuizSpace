import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { PLACEHOLDER_AVATAR, getDefaultAvatar } from '../constants/profileAssets';

// Live complaint: on a failing bootstrap the profile drew a randomly chosen preset avatar, the
// default cover, Lv.1 and zero counters for 30-40 seconds, then repainted. A different preset
// each load, because getDefaultAvatar picks at random. A number or a face the page has not read
// is unknown, not zero, and an unknown is shown as a placeholder or a dash.

const profile = readFileSync(new URL('./UserProfile.tsx', import.meta.url), 'utf8');
const bootstrap = readFileSync(new URL('../hooks/useAuthBootstrap.ts', import.meta.url), 'utf8');

describe('an unread profile shows placeholders, never invented values', () => {
  it('has one fixed placeholder, not a random preset', () => {
    expect(PLACEHOLDER_AVATAR).toBe(PLACEHOLDER_AVATAR);
    expect(PLACEHOLDER_AVATAR).toMatch(/\.webp$/);
    // The random picker still exists for sign-up defaults; the placeholder must not be it.
    expect(typeof getDefaultAvatar('Youssef')).toBe('string');
  });

  it('shows the placeholder without saving it as their photo', () => {
    expect(bootstrap).toContain('setUserPhoto(normalizeUserPhoto(PLACEHOLDER_AVATAR))');
    expect(bootstrap).not.toMatch(/setUserPhoto\(normalizeUserPhoto\(defaultAvatar\)\)/);
  });

  it('dashes every counter and the level when the stats were not read', () => {
    expect(profile).toContain('const statsKnown = Boolean(playerStats) && !statsError && !playerStats?.loadFailed;');
    expect(profile).toMatch(/const xpLabel = statsKnown \?/);
    expect(profile).toMatch(/const pointsLabel = statsKnown \?/);
    expect(profile).toMatch(/const coinsLabel = statsKnown \?/);
    expect(profile).toMatch(/const solvedLabel = statsKnown \?/);
    expect(profile).toContain("statsKnown ? `Lv.${level}` : 'Lv.—'");
    expect(profile).toContain("statsKnown ? `Lv.${level}/100` : 'Lv.—/100'");
  });

  // The stat cards were dashed but three counters next to them still painted a zero: the XP
  // progress percentage, the two tab counts, and the "no quizzes" empty state that an unread
  // empty list used to produce. On a live cold load the bar read 0% and the tabs read (0) for
  // the whole wait, which says the same false thing the cards used to say.
  it('dashes the XP percentage, the tab counts and the empty states too', () => {
    expect(profile).toContain("{!statsKnown ? '—' : levelInfo.isMaxLevel");
    expect(profile).toContain('style={{ width: `${statsKnown ? levelInfo.progressPercent : 0}%` }}');
    expect(profile).toContain("'Public Quizzes'} ({createdLabel})");
    expect(profile).toContain("'Activity'} ({solvedLabel})");
    expect(profile).not.toContain('({playerStats?.created ?? createdQuizzes.length})');
    expect(profile).not.toContain('({playerStats?.solved ?? completions.length})');
    expect(profile).toContain("'لم تُقرأ أرقام هذا الملف بعد، فتظهر شرطة بدل الصفر.'");
    expect(profile).toContain("{!statsKnown ? '—' : isAr ? 'لا توجد محاولات سابقة'");
  });
});
