import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { FRAME_PAN_LIMIT, clampPan, dragReachFor, normalizeFramePan, panScaleFor } from './snowGlobeFrame';

const root = join(__dirname, '..', '..');
const read = (relative: string) => readFileSync(join(root, relative), 'utf8');

describe('the frame photo placement lives on the member row', () => {
  it('adds one column to users in the same migration that creates the frame', () => {
    const sql = read('supabase/migrations/20261210220000_snow_globe_frame.sql');
    expect(sql).toContain("INSERT INTO public.reward_store_items");
    expect(sql).toContain('frame_snow_globe');
    expect(sql).toMatch(/ALTER TABLE public\.users\s+ADD COLUMN IF NOT EXISTS frame_photo_pan JSONB/);
  });

  it('writes that column when a drag ends and reads it for every viewer', () => {
    const db = read('src/lib/db.ts');
    const saver = db.slice(db.indexOf('export async function saveFramePhotoPan'));
    expect(saver.slice(0, 900)).toContain('frame_photo_pan');
    expect(db).toContain('frame_photo_pan, is_admin');
    expect(db).toContain('framePhotoPan:');
  });

  it('hands the stored placement to the frame and commits drags back to the row', () => {
    const profile = read('src/pages/UserProfile.tsx');
    expect(profile).toContain('initialPan={profileData?.framePhotoPan}');
    expect(profile).toContain('onPanCommit');
    expect(profile).toContain('saveFramePhotoPan');
  });

  it('lets the globe take the gesture, and commits only after a real drag', () => {
    const frame = read('src/components/rewards/SnowGlobeFrame.tsx');
    // The wrapper used to take the pointer in the capture phase. That is what left the frame a
    // still picture with a drag handler: the published component never saw a drag, so it never
    // tilted, never kicked the snow, and the photo slid with no spring at all.
    expect(frame).not.toContain('PointerDownCapture');
    expect(frame).not.toContain('PointerMoveCapture');
    expect(frame).not.toContain('stopPropagation(); startDrag');
    expect(frame).toContain('onPanCommit={commitPan}');
    expect(frame).toContain('panScale={panScale}');
    expect(frame).toContain('dragReach={dragReach}');
    expect(frame).toContain('panLimit={FRAME_PAN_LIMIT}');

    const globe = read('src/components/reactbits/SnowGlobe.tsx');
    // A tap still shakes, a drag commits, and the photo springs with the glass's own constants.
    expect(globe).toMatch(/if \(!drag\.moved\) \{\s*shake\(1\.1\);/);
    expect(globe).toContain('live.current.onPanCommit?.({ x: panState.tx, y: panState.ty })');
    expect(globe).toMatch(/const panK = drag\.active \? 260 : 110;/);
    expect(globe).toMatch(/const panC = drag\.active \? 26 : 9;/);
    // The tilt and the snow's kick come from whatever is actually moving, so a drag on a small
    // globe still tilts the scene and swirls the snow.
    expect(globe).toContain('const vx = globe.vx + panState.vx * panPx;');
    expect(globe).toContain('const jolt = Math.hypot(ax, ay);');
  });
});

describe('the frame keeps the published motion inside an avatar slot', () => {
  it('turns one finger pixel into the same image travel at any size', () => {
    // Half the glass, twice the travel: the photo keeps up with the hand either way.
    expect(panScaleFor(1.6, 50)).toBeCloseTo(1.25 / 1.6 / 100, 10);
    expect(panScaleFor(1.6, 25)).toBeCloseTo(2 * panScaleFor(1.6, 50), 10);
    expect(panScaleFor(0, 50)).toBeCloseTo(1.25 / 100, 10);
    expect(panScaleFor(Number.NaN, 0)).toBeGreaterThan(0);
  });

  it('lets the glass travel only as far as the frame has room for', () => {
    // A 112px slot with the glass at 0.9 of it: the glass is 101px, so a couple of pixels of room.
    const tight = dragReachFor(112, 112 * 0.9 / 2);
    expect(tight).toBeGreaterThan(0);
    expect(tight).toBeLessThan(0.1);
    // The published demo has room for most of a radius; the frame must never allow more than that.
    const roomy = dragReachFor(600, 200);
    expect(roomy).toBeGreaterThan(tight);
    expect(roomy).toBeLessThanOrEqual(0.9);
    expect(dragReachFor(0, 0)).toBe(0);
  });

  it('clamps a committed pan the same way the row is read back', () => {
    expect(clampPan({ x: 0.05, y: -0.02 })).toEqual({ x: 0.05, y: -0.02 });
    expect(clampPan({ x: 4, y: -4 })).toEqual({ x: FRAME_PAN_LIMIT, y: -FRAME_PAN_LIMIT });
  });
});

describe('normalizeFramePan', () => {
  it('centres when the row has nothing', () => {
    expect(normalizeFramePan(null)).toEqual({ x: 0, y: 0 });
    expect(normalizeFramePan(undefined)).toEqual({ x: 0, y: 0 });
    expect(normalizeFramePan({})).toEqual({ x: 0, y: 0 });
  });

  it('keeps a stored placement', () => {
    expect(normalizeFramePan({ x: 0.05, y: -0.03 })).toEqual({ x: 0.05, y: -0.03 });
  });

  it('clamps so no empty glass shows', () => {
    expect(normalizeFramePan({ x: 9, y: -9 })).toEqual({ x: FRAME_PAN_LIMIT, y: -FRAME_PAN_LIMIT });
  });

  it('ignores junk', () => {
    expect(normalizeFramePan({ x: 'abc', y: Number.NaN })).toEqual({ x: 0, y: 0 });
  });
});
