import { describe, expect, it } from 'vitest';
import { speedScore, speedStars, speedSummary, speedTier } from './speedScore';

describe('speed scoring', () => {
  it('bands the clock into fast, middle, slow and timeout', () => {
    expect(speedTier(20, 120)).toBe('fast');
    expect(speedTier(60, 120)).toBe('fast');
    expect(speedTier(61, 120)).toBe('middle');
    expect(speedTier(96, 120)).toBe('middle');
    expect(speedTier(97, 120)).toBe('slow');
    expect(speedTier(120, 120)).toBe('timeout');
  });

  it('pays the most for the fastest finish and nothing for a timeout', () => {
    expect(speedScore(200, 'fast')).toBe(300);
    expect(speedScore(200, 'middle')).toBe(240);
    expect(speedScore(200, 'slow')).toBe(200);
    expect(speedScore(200, 'timeout')).toBe(0);
  });

  it('gives the same stars as the clock, and a hint costs one', () => {
    expect(speedStars('fast')).toBe(3);
    expect(speedStars('fast', 1)).toBe(2);
    expect(speedStars('slow', 2)).toBe(1);
    expect(speedStars('timeout')).toBe(0);
  });

  it('writes the summary the screen shows', () => {
    expect(speedSummary('fast')).toBe('سريع ×1.5');
    expect(speedSummary('timeout')).toBe('الوقت خلص: من غير نقاط');
  });
});
