import { describe, expect, it } from 'vitest';
import { axisTicks, niceStep } from './cosmoChart';

describe('chart axis', () => {
  it('picks round steps a person would choose', () => {
    expect(niceStep(20)).toBe(5);
    expect(niceStep(100)).toBe(20);
    expect(niceStep(9)).toBe(2);
    expect(niceStep(0)).toBe(1);
    expect(niceStep(-4)).toBe(1);
  });

  it('never cuts the top of the data off', () => {
    for (const max of [7, 18, 23, 91, 640]) {
      const { top, values } = axisTicks(max);
      expect(top).toBeGreaterThanOrEqual(max);
      expect(values[0]).toBe(0);
      expect(values[values.length - 1]).toBe(top);
    }
  });

  it('keeps a chart with all-zero values drawable instead of dividing by zero', () => {
    const { top, values } = axisTicks(0);
    expect(top).toBeGreaterThan(0);
    expect(values.length).toBeGreaterThan(1);
  });
});
