import { describe, expect, it } from 'vitest';
import { cairoDateKey } from './cairoDate';
import { compactCountdown } from '../components/rewards/DailyBoxWidget';

describe('cairoDateKey', () => {
  it('reads the Cairo date, not the UTC date, just after Cairo midnight', () => {
    // 22:30 UTC on 10 Dec is already 00:30 on 11 Dec in Cairo.
    expect(cairoDateKey(new Date('2026-12-10T22:30:00Z'))).toBe('2026-12-11');
  });

  it('reads the same date as UTC in the middle of the Cairo day', () => {
    expect(cairoDateKey(new Date('2026-12-11T08:21:38Z'))).toBe('2026-12-11');
  });

  it('follows Cairo summer time, so a July evening keeps its own date', () => {
    // 21:30 UTC on 1 July is 00:30 on 2 July in Cairo under DST (UTC+3).
    expect(cairoDateKey(new Date('2026-07-01T21:30:00Z'))).toBe('2026-07-02');
    expect(cairoDateKey(new Date('2026-07-01T20:30:00Z'))).toBe('2026-07-01');
  });
});

describe('the daily box countdown', () => {
  it('reaches zero at Cairo midnight, which is what the server sends back', () => {
    // The server returns the next Cairo midnight: 2026-12-12T00:00+02:00.
    const target = new Date('2026-12-11T22:00:00Z').getTime();
    expect(compactCountdown(target, new Date('2026-12-11T21:59:00Z').getTime())).toBe('1:00');
    expect(compactCountdown(target, new Date('2026-12-11T21:59:30Z').getTime())).toBe('0:30');
    expect(compactCountdown(target, new Date('2026-12-11T18:00:00Z').getTime())).toBe('4:00');
    expect(compactCountdown(target, target)).toBe('0:00');
  });
});
