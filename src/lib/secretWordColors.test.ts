import { describe, expect, it } from 'vitest';
import { compositeOver, contrastRatio, hueOf as hueOfColor, lightnessOf as lightnessOfColor } from './colorContrast';
import {
  CHIP_TIERS,
  colorForWord,
  colorsForStage,
  minHueGapFor,
  WORD_COLORS,
  WORD_COLORS_BY_TIER,
  WORD_SURFACE,
  type WordColor,
  type WordTheme,
} from './secretWordColors';
import { SECRET_WORD_STAGES } from './secretWordStages';

// A colour is a link between the board and the word list, so two words on one
// board must never share one: that would say they belong together. And a colour
// is only usable if the word and the mark can be read on the board it sits on,
// which is a different board in each theme.

const over = compositeOver;
const contrast = contrastRatio;

/** The palette's hue order, as the module builds it. */
const HUES_FOR_TEST = [352, 20, 38, 52, 78, 96, 118, 136, 152, 196, 212, 228, 244, 8, 44, 88, 128, 208];

const lightnessOf = lightnessOfColor;

/** Hue of a palette entry, read off its chip. */
function hueOf(colour: WordColor): number {
  return hueOfColor(colour.chip);
}

const THEMES: WordTheme[] = ['light', 'dark'];

describe('the word colours', () => {
  it('has a colour for the fullest stage, in both themes', () => {
    const fullest = Math.max(...SECRET_WORD_STAGES.map((stage) => stage.words.length));
    expect(fullest).toBeGreaterThan(0);
    for (const theme of THEMES) {
      expect(WORD_COLORS[theme].length).toBeGreaterThanOrEqual(fullest);
    }
  });

  it('gives every word on every stage its own colour, in both themes', () => {
    for (const theme of THEMES) {
      for (const stage of SECRET_WORD_STAGES) {
        const lines = stage.words.map((_, index) => colorForWord(index, theme).line);
        const strokes = stage.words.map((_, index) => colorForWord(index, theme).stroke);
        expect(new Set(lines).size, `${theme} stage ${stage.id} repeats a colour`).toBe(stage.words.length);
        expect(new Set(strokes).size, `${theme} stage ${stage.id} repeats a stroke`).toBe(stage.words.length);
      }
    }
  });

  it('keeps the same hue order in both themes, so a word keeps its identity', () => {
    WORD_COLORS.light.forEach((colour, index) => {
      expect(hueOf(WORD_COLORS.dark[index])).toBe(hueOf(colour));
    });
  });

  it('never hands out the site teal or the purple the owner removed', () => {
    for (const theme of THEMES) {
      for (const colour of WORD_COLORS[theme]) {
        const hue = hueOf(colour);
        // The site's own light is #2AC3BB, hue 174.
        expect(Math.abs(((hue - 174 + 540) % 360) - 180), `${theme} hue ${hue} is too close to the site teal`).toBeGreaterThan(18);
        // Purple and magenta sit between 265 and 330.
        expect(hue >= 265 && hue <= 330, `${theme} hue ${hue} is in the purple band`).toBe(false);
      }
    }
  });

  it('keeps every chip readable on its own surface, in both themes and both tiers', () => {
    for (const theme of THEMES) {
      for (const tier of ['a', 'b'] as const) {
        for (const colour of WORD_COLORS_BY_TIER[theme][tier]) {
          // The word in the list is small text, so it needs AA: 4.5 to 1.
          expect(
            contrast(colour.line, colour.chip),
            `${theme}/${tier} chip ${colour.chip} vs ${colour.line}`,
          ).toBeGreaterThanOrEqual(4.5);
        }
      }
    }
  });

  it('keeps the letters readable under every stroke, on both boards', () => {
    for (const theme of THEMES) {
      const surface = WORD_SURFACE[theme];
      for (const colour of WORD_COLORS_BY_TIER[theme].a) {
        const painted = over(colour.stroke, surface.board);
        // The letter has to stay readable where the highlighter sits on it.
        expect(
          contrast(surface.letter, painted),
          `${theme}: letter on stroke ${colour.stroke} over ${surface.board}`,
        ).toBeGreaterThanOrEqual(4.5);
        // And the mark itself has to be visible against the board.
        expect(
          contrast(painted, surface.board),
          `${theme}: stroke ${colour.stroke} is invisible on ${surface.board}`,
        ).toBeGreaterThanOrEqual(1.2);
      }
    }
  });

  it('spreads a stage colours as far apart as the palette allows', () => {
    const dist = (a: number, b: number) => Math.abs((((a - b) % 360) + 540) % 360 - 180);
    for (const stage of SECRET_WORD_STAGES) {
      const colours = colorsForStage(stage.id, stage.words.length, 'light');
      expect(colours).toHaveLength(stage.words.length);
      let min = 360;
      for (let i = 0; i < colours.length; i += 1) {
        for (let j = i + 1; j < colours.length; j += 1) {
          min = Math.min(min, dist(hueOf(colours[i]), hueOf(colours[j])));
        }
      }
      expect(min, `stage ${stage.id} (${stage.words.length} words)`).toBeGreaterThanOrEqual(
        minHueGapFor(stage.words.length),
      );
      // The same stage always hands a word the same colour.
      expect(colorsForStage(stage.id, stage.words.length, 'light')).toEqual(colours);
    }
  });

  it('keeps the tightest stages honest: sixteen words at 8 degrees, eighteen at 4', () => {
    // The three sixteen-word stages and the two eighteen-word ones are the only
    // places a pair can sit close. The numbers are the measured best the palette
    // allows; a wider palette or a second axis would be needed to do better.
    expect(minHueGapFor(16)).toBe(8);
    expect(minHueGapFor(18)).toBe(4);
    expect(minHueGapFor(12)).toBe(16);
    expect(minHueGapFor(8)).toBe(28);
  });

  it('steps the chip lightness from word to word, as the second signal', () => {
    for (const theme of THEMES) {
      const step = Math.abs(CHIP_TIERS[theme].a - CHIP_TIERS[theme].b);
      expect(step, `${theme} tiers are too close to see`).toBeGreaterThanOrEqual(6);
      for (const stage of SECRET_WORD_STAGES) {
        const colours = colorsForStage(stage.id, stage.words.length, theme);
        // Every chip sits on one of the two steps, and nothing else.
        for (const colour of colours) {
          expect([CHIP_TIERS[theme].a, CHIP_TIERS[theme].b]).toContain(Math.round(lightnessOf(colour.chip)));
        }
        // Two chips are always told apart by one signal or the other: either
        // their hues are far enough on their own, or they sit on different steps.
        for (let i = 0; i < colours.length; i += 1) {
          for (let j = i + 1; j < colours.length; j += 1) {
            const gap = Math.abs((((hueOf(colours[i]) - hueOf(colours[j])) % 360) + 540) % 360 - 180);
            const step = Math.abs(lightnessOf(colours[i].chip) - lightnessOf(colours[j].chip));
            expect(
              gap >= 14 || step >= 6,
              `${theme} stage ${stage.id}: ${stage.words[i]}/${stage.words[j]} at ${gap} degrees, ${step} lightness apart`,
            ).toBe(true);
          }
        }
      }
    }
  });

  it('keeps a chip clear of the pale neutral a word wears before it is found', () => {
    // An unfound chip is #FBFAF6 on the paper board, so a found chip must not look
    // like it, or the second signal would read as a state.
    const neutral = lightnessOf('#FBFAF6');
    for (const tier of ['a', 'b'] as const) {
      expect(Math.abs(neutral - CHIP_TIERS.light[tier])).toBeGreaterThanOrEqual(6);
    }
  });

  it('paints the stroke in the same hue as its chip', () => {
    for (const theme of THEMES) {
      for (const tier of ['a', 'b'] as const) {
        WORD_COLORS_BY_TIER[theme][tier].forEach((colour, index) => {
          expect(hueOf(colour)).toBe(HUES_FOR_TEST[index]);
          expect(colour.stroke.match(/hsl\((\d+)/)![1]).toBe(String(HUES_FOR_TEST[index]));
        });
      }
    }
  });

  it('keeps a word on the same colour whatever the index does', () => {
    expect(colorForWord(0)).toBe(colorForWord(WORD_COLORS.light.length));
    expect(colorForWord(-4)).toBe(colorForWord(0));
    expect(colorForWord(2.7)).toBe(colorForWord(2));
    expect(colorForWord(0, 'dark')).toBe(colorForWord(WORD_COLORS.dark.length, 'dark'));
  });
});
