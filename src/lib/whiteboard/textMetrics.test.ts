import { afterEach, describe, expect, it } from 'vitest';
import { estimateTextWidth, measureTextWidth, setRunMeasurer, textSegments } from './textMetrics';

afterEach(() => setRunMeasurer(null));

describe('board text is measured in the face it is drawn in', () => {
  it('splits a line into the runs the player draws', () => {
    // Latin-only text on an Arabic board is drawn in the monospace face; on an English board it is not.
    expect(textSegments('water', true)).toEqual([{ text: 'water', latin: true }]);
    expect(textSegments('water', false)).toEqual([{ text: 'water', latin: false }]);
    // Inside Arabic text the Latin run keeps the monospace face on either board.
    expect(textSegments('ماء water', true).map(s => s.latin)).toEqual([false, true]);
    expect(textSegments('ماء water', false).map(s => s.latin)).toEqual([false, true]);
  });

  it('measures each run in its own face', () => {
    // The monospace face is ~29% wider than the board font at the same size.
    setRunMeasurer((text, _size, latin) => (latin ? text.length * 10 : text.length * 5));
    expect(measureTextWidth('water', 30, true)).toBe(50);
    expect(measureTextWidth('ماء', 30, true)).toBe(15);
    expect(measureTextWidth('ماء water', 30, true)).toBe(70);
    // An English lesson draws Latin in the board font, so it measures in it.
    expect(measureTextWidth('water', 30, false)).toBe(25);
  });

  it('measures an English line wider on an Arabic board than on an English one', () => {
    setRunMeasurer((text, size, latin) => estimateTextWidth(text, size) * (latin ? 1.29 : 1));
    const line = 'The water cycle begins when the sun heats the sea';
    expect(measureTextWidth(line, 30, true)).toBeGreaterThan(measureTextWidth(line, 30, false) * 1.2);
  });

  it('still measures without a canvas', () => {
    const line = 'The water cycle';
    expect(measureTextWidth(line, 30, true)).toBeCloseTo(estimateTextWidth(line, 30), 5);
  });
});
