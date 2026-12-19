import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { SNOW_GLOBE_FRAME_ID, canRenderSnowGlobe, isSnowGlobeFrame } from './snowGlobeFrame';

const migration = readFileSync(
  new URL('../../supabase/migrations/20261210220000_snow_globe_frame.sql', import.meta.url),
  'utf8'
);

// The globe is a normal catalog frame, so "hidden until the owner reveals it" is not a
// second flag in the app: it is the catalog row's is_active. These tests hold the two
// halves together, because a code id that drifts from the seeded row would leave the
// frame either invisible forever or live without the owner asking for it.

describe('snow globe frame identity', () => {
  it('matches only its own catalog id', () => {
    expect(isSnowGlobeFrame('frame_snow_globe')).toBe(true);
    expect(isSnowGlobeFrame(' FRAME_SNOW_GLOBE ')).toBe(true);
    expect(isSnowGlobeFrame('frame_free_1')).toBe(false);
    expect(isSnowGlobeFrame('frame_snow_globe_2')).toBe(false);
    expect(isSnowGlobeFrame('')).toBe(false);
    expect(isSnowGlobeFrame(null)).toBe(false);
    expect(isSnowGlobeFrame(undefined)).toBe(false);
  });

  it('looks for exactly the id the migration seeds', () => {
    expect(SNOW_GLOBE_FRAME_ID).toBe('frame_snow_globe');
    expect(migration).toContain(`'${SNOW_GLOBE_FRAME_ID}'`);
  });

  it('ships the catalog row hidden', () => {
    // sort_order, is_featured, is_active — the last two must both be false.
    expect(migration).toMatch(/60\s*,\s*false\s*,\s*false\s*\)\s*ON CONFLICT/i);
    expect(migration).not.toMatch(/60\s*,\s*false\s*,\s*true/i);
  });

  it('reports no WebGL2 outside a browser, so callers fall back to the plain photo', () => {
    expect(canRenderSnowGlobe()).toBe(false);
  });
});
