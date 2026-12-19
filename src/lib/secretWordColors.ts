/**
 * One colour per word, and never the same colour twice on one board.
 *
 * A found word is marked with a flat, solid stroke in its own colour, and the
 * same colour carries to its chip in the word list, so the two always read as
 * one thing. Two words on one board sharing a colour would say they are linked
 * when they are not, so the palette is long enough for the fullest stage (16
 * words) and each word takes the next colour by its place in the stage.
 *
 * There is a variant per theme. The light board is paper, the dark board is the
 * arcade's own deep petrol, and a colour that reads on one does not read on the
 * other: the light chips are pale with dark text, the dark chips are deep with
 * light text, and the strokes carry more weight on the dark board. Both variants
 * keep the same hue order, so a word keeps its identity across themes.
 *
 * The hues skip the site's teal band and the purple band the owner took out, so
 * a marked word never reads as the board's own light or as a site accent.
 */

export type WordTheme = 'light' | 'dark';

export interface WordColor {
  /** The highlighter stroke over the letters. */
  stroke: string;
  /** The chip behind a found word in the list. */
  chip: string;
  /** The chip's border and text. */
  line: string;
}

export interface WordSurface {
  /** The board the strokes sit on. */
  board: string;
  /** The letters inside the board. */
  letter: string;
}

/** The board each variant is drawn for: the paper board, and the dark surface. */
export const WORD_SURFACE: Record<WordTheme, WordSurface> = {
  light: { board: '#FCF7EA', letter: '#123B2F' },
  dark: { board: '#1A3A2B', letter: '#F1E8D2' },
};

/** Hues the palette uses, in degrees. Teal sits near 174 and is left out. */
const HUES = [352, 20, 38, 52, 78, 96, 118, 136, 152, 196, 212, 228, 244, 8, 44, 88, 128, 208];

function hsl(hue: number, saturation: number, lightness: number): string {
  return `hsl(${hue} ${saturation}% ${lightness}%)`;
}

function hslAlpha(hue: number, saturation: number, lightness: number, alpha: number): string {
  return `hsl(${hue} ${saturation}% ${lightness}% / ${alpha})`;
}

/**
 * The two chip lightnesses a stage alternates between.
 *
 * Two hues eight degrees apart look the same at chip size, so a chip carries a
 * second signal: its lightness steps up and down from one word to the next. The
 * two steps are far enough apart to tell at a glance, and both stay clear of the
 * pale neutral a word wears before it is found, so no word looks found just
 * because it happens to be the lighter one.
 */
export const CHIP_TIERS: Record<WordTheme, { a: number; b: number }> = {
  light: { a: 90, b: 82 },
  dark: { a: 20, b: 28 },
};

export type ChipTier = 'a' | 'b';

function buildVariant(theme: WordTheme, tier: ChipTier): WordColor[] {
  const lightness = CHIP_TIERS[theme][tier];
  if (theme === 'light') {
    return HUES.map((hue) => ({
      stroke: hslAlpha(hue, 72, 46, 0.34),
      chip: hsl(hue, 78, lightness),
      line: hsl(hue, 58, 24),
    }));
  }
  return HUES.map((hue) => ({
    stroke: hslAlpha(hue, 82, 62, 0.34),
    chip: hsl(hue, 46, lightness),
    line: hsl(hue, 74, 84),
  }));
}

/** Built once: the same word gets the same colour on every device. */
export const WORD_COLORS: Record<WordTheme, WordColor[]> = {
  light: buildVariant('light', 'a'),
  dark: buildVariant('dark', 'a'),
};

/** Both chip tiers, for the tests and for anything that paints a whole stage. */
export const WORD_COLORS_BY_TIER: Record<WordTheme, Record<ChipTier, WordColor[]>> = {
  light: { a: buildVariant('light', 'a'), b: buildVariant('light', 'b') },
  dark: { a: buildVariant('dark', 'a'), b: buildVariant('dark', 'b') },
};

/**
 * The hues a stage of this many words uses, chosen so the closest pair is as far
 * apart as the eighteen hues allow. Eighteen words use every hue and the closest
 * pair sits 4 degrees apart; sixteen words can drop the two tightest and reach 8;
 * twelve words reach 16; eight reach 28. These sets were found by trying every
 * combination, and a test holds them to their measured minimum.
 */
const HUE_SETS: Record<number, number[]> = {
  1: [8],
  2: [20, 196],
  3: [8, 128, 244],
  4: [78, 152, 228, 352],
  5: [44, 96, 152, 208, 352],
  6: [38, 88, 136, 196, 244, 352],
  7: [8, 44, 78, 118, 152, 196, 244],
  8: [20, 52, 88, 118, 152, 196, 228, 352],
  9: [20, 38, 78, 96, 118, 136, 196, 228, 352],
  10: [8, 38, 78, 96, 118, 136, 152, 196, 212, 228],
  11: [8, 38, 78, 96, 118, 136, 152, 196, 212, 228, 244],
  12: [8, 38, 78, 96, 118, 136, 152, 196, 212, 228, 244, 352],
  13: [8, 38, 52, 78, 96, 118, 136, 152, 196, 212, 228, 244, 352],
  14: [8, 20, 38, 52, 78, 96, 118, 136, 152, 196, 208, 228, 244, 352],
  15: [8, 20, 38, 52, 78, 88, 96, 118, 128, 136, 152, 196, 208, 228, 244],
  16: [8, 20, 38, 52, 78, 88, 96, 118, 128, 136, 152, 196, 208, 228, 244, 352],
  17: [8, 20, 38, 44, 52, 78, 88, 96, 118, 128, 136, 152, 196, 208, 228, 244, 352],
  18: [8, 20, 38, 44, 52, 78, 88, 96, 118, 128, 136, 152, 196, 208, 212, 228, 244, 352],
};

/** The closest two hues in a stage of this many words can be, in degrees. */
export function minHueGapFor(wordCount: number): number {
  const count = clampCount(wordCount);
  const hues = HUE_SETS[count] ?? HUES;
  if (hues.length < 2) return 360;
  let min = 360;
  for (let i = 0; i < hues.length; i += 1) {
    for (let j = i + 1; j < hues.length; j += 1) {
      min = Math.min(min, hueDistance(hues[i], hues[j]));
    }
  }
  return min;
}

function clampCount(wordCount: number): number {
  const count = Number.isFinite(wordCount) ? Math.trunc(wordCount) : 1;
  return Math.max(1, Math.min(HUES.length, count));
}

function hueDistance(a: number, b: number): number {
  return Math.abs((((a - b) % 360) + 540) % 360 - 180);
}

/**
 * Which palette entry each word of a stage takes.
 *
 * The set is the best-spread one for the stage's word count, and which colour
 * goes to which word is fixed per stage, so two stages of the same size do not
 * look identical and a word keeps its colour between visits.
 */
export function stageColorIndices(stageId: number, wordCount: number): number[] {
  const count = clampCount(wordCount);
  const hues = HUE_SETS[count] ?? HUES;
  const indices = hues.map((hue) => HUES.indexOf(hue)).filter((index) => index >= 0);
  // A fixed shuffle per stage: same stage, same colours, in the same places.
  let state = (Math.abs(Math.trunc(stageId)) * 2654435761 + count * 40503) % 2147483647;
  if (state <= 0) state += 2147483646;
  const order = [...indices];
  for (let i = order.length - 1; i > 0; i -= 1) {
    state = (state * 16807) % 2147483647;
    const j = Math.floor((state / 2147483647) * (i + 1));
    [order[i], order[j]] = [order[j], order[i]];
  }
  return order;
}

/**
 * The colours for a whole stage, in word order, for this theme's board.
 *
 * Which step a word's chip sits on is decided by its hue, not by where the word
 * sits in the list. The steps are laid out around the hue circle and then nudged
 * until the closest pair that still shares a step is as far apart as the split
 * allows, so the pairs a player could confuse are told apart by lightness as
 * well as by hue.
 */
export function colorsForStage(stageId: number, wordCount: number, theme: WordTheme = 'light'): WordColor[] {
  const tiers = WORD_COLORS_BY_TIER[theme] ?? WORD_COLORS_BY_TIER.light;
  const indices = stageColorIndices(stageId, wordCount);
  const assignment = splitTiersByHue(indices);
  return indices.map((index) => tiers[assignment.get(index) ?? 'a'][index]);
}

/**
 * Splits a stage's hues into two lightness steps, keeping the closest pair that
 * shares a step as far apart as possible.
 *
 * Starts from an alternating split around the hue circle, then flips a hue from
 * one step to the other while that pushes the worst shared-step pair further
 * apart. Deterministic: the same stage always gets the same split.
 */
function splitTiersByHue(indices: number[]): Map<number, ChipTier> {
  const ordered = [...indices].sort((a, b) => HUES[a] - HUES[b]);
  const tier = new Map<number, ChipTier>();
  ordered.forEach((index, rank) => tier.set(index, rank % 2 === 0 ? 'a' : 'b'));

  const worstSharedStep = (): number => {
    let worst = 360;
    for (let i = 0; i < ordered.length; i += 1) {
      for (let j = i + 1; j < ordered.length; j += 1) {
        if (tier.get(ordered[i]) !== tier.get(ordered[j])) continue;
        worst = Math.min(worst, hueDistance(HUES[ordered[i]], HUES[ordered[j]]));
      }
    }
    return worst;
  };

  let best = worstSharedStep();
  for (let pass = 0; pass < 6 && best < 24; pass += 1) {
    let improved = false;
    for (const index of ordered) {
      const current = tier.get(index) ?? 'a';
      tier.set(index, current === 'a' ? 'b' : 'a');
      const score = worstSharedStep();
      if (score > best) {
        best = score;
        improved = true;
      } else {
        tier.set(index, current);
      }
    }
    if (!improved) break;
  }
  return tier;
}

/**
 * The owner's six ribbons, in his own order, one per colour: the wash over the
 * letters, the chip behind a found word, and the chip's text.
 *
 * His file cycles these six in the order the words are found, so the first word a
 * player finds is always teal, the second magenta, and so on. Six is all he uses;
 * a board with more words than six repeats the cycle, which is his own behaviour.
 */
export const RIBBONS: Record<WordTheme, WordColor[]> = {
  light: [
    { stroke: 'rgba(45, 212, 191, 0.50)', chip: '#CCFBF1', line: '#0F766E' },
    { stroke: 'rgba(232, 121, 249, 0.42)', chip: '#FAE8FF', line: '#86198F' },
    { stroke: 'rgba(56, 189, 248, 0.46)', chip: '#E0F2FE', line: '#0369A1' },
    { stroke: 'rgba(251, 191, 36, 0.48)', chip: '#FEF3C7', line: '#92400E' },
    { stroke: 'rgba(163, 230, 53, 0.48)', chip: '#ECFCCB', line: '#3F6212' },
    { stroke: 'rgba(251, 113, 133, 0.44)', chip: '#FFE4E6', line: '#BE123C' },
  ],
  dark: [
    { stroke: 'rgba(45, 212, 191, 0.60)', chip: '#99F6E4', line: '#0F766E' },
    { stroke: 'rgba(232, 121, 249, 0.55)', chip: '#F5D0FE', line: '#86198F' },
    { stroke: 'rgba(56, 189, 248, 0.58)', chip: '#BAE6FD', line: '#0369A1' },
    { stroke: 'rgba(251, 191, 36, 0.58)', chip: '#FDE68A', line: '#92400E' },
    { stroke: 'rgba(163, 230, 53, 0.58)', chip: '#D9F99D', line: '#3F6212' },
    { stroke: 'rgba(251, 113, 133, 0.55)', chip: '#FECDD3', line: '#BE123C' },
  ],
};

/** The ribbon the word found at this rank wears: his six colours, in found order. */
export function ribbonForFoundRank(rank: number, theme: WordTheme = 'light'): WordColor {
  const palette = RIBBONS[theme] ?? RIBBONS.light;
  const safe = Number.isFinite(rank) ? Math.max(0, Math.trunc(rank)) : 0;
  return palette[safe % palette.length];
}

/** The colour for the word at this place in the palette, for this theme's board. */
export function colorForWord(index: number, theme: WordTheme = 'light'): WordColor {
  const palette = WORD_COLORS[theme] ?? WORD_COLORS.light;
  const safe = Number.isFinite(index) ? Math.max(0, Math.trunc(index)) : 0;
  return palette[safe % palette.length];
}
