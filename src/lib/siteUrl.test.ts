import { describe, expect, it } from 'vitest';
import { isPrimaryAppHost } from './siteUrl';

describe('primary app hosts', () => {
  it('accepts the canonical hosts', () => {
    expect(isPrimaryAppHost('www.quiz-space.live')).toBe(true);
    expect(isPrimaryAppHost('quiz-space.live')).toBe(true);
  });
  it('no longer treats the old dashboard subdomain as an app host', () => {
    expect(isPrimaryAppHost('dashboard.quiz-space.live')).toBe(false);
  });
});
