/**
 * The cards a page is made of, so a page that reads badly can be read one card at a time.
 *
 * Page 1 of his paper is the same layout as the six pages that read well: a header banner, then seven
 * bordered cards, each with a stem, four chips and a green answer band under them. It is the page
 * that has read worst all evening - seven stems followed by one repeated answer line under one build,
 * nothing at all under another - so it is where the card crop is aimed.
 *
 * The first attempt found cards from the blank gaps between them, and it was wrong on this page: the
 * gaps are about twenty pixels of a 2405-pixel page, so the detector found nine thin strips - the
 * answer bands - instead of seven cards. What the page does have is a full-width rule at the top and
 * bottom of every card. Measured on the real render, those rules come out as sixteen clean rows, and
 * every card is a pair of them. So the cards are read from their own borders, which is exact and
 * costs no model call.
 */

export interface CardBand {
  /** Top of the band as a fraction of the page height. */
  from: number;
  /** Bottom of the band as a fraction of the page height. */
  to: number;
}

export interface CardBandOptions {
  /** Rows closer together than this share of the page are one rule, not two. */
  ruleMergeShare?: number;
  /** A card is at least this tall, as a share of the page: anything shorter is a stray rule. */
  minCardShare?: number;
  /** Rules in the top share of the page belong to a header banner, not to a card. */
  headerShare?: number;
  /** Never read more cards than this off one page: past it the page is named unread instead. */
  maxBands?: number;
}

export const DEFAULT_CARD_BAND_OPTIONS: Required<CardBandOptions> = {
  ruleMergeShare: 0.002,
  minCardShare: 0.06,
  headerShare: 0.06,
  maxBands: 10,
};

/**
 * The cards on a page, from the rows that carry a full-width rule.
 *
 * `ruleRows` are the row numbers where a horizontal rule spans most of the page, in any order. A card
 * is a pair of rules far enough apart to hold a question; a rule with no partner that far below it is
 * ignored, which is what keeps a header banner and a stray line from becoming a crop.
 */
export function cardBandsFromRules(ruleRows: number[], pageHeight: number, options: CardBandOptions = {}): CardBand[] {
  const settings = { ...DEFAULT_CARD_BAND_OPTIONS, ...options };
  const height = Math.floor(Number(pageHeight) || 0);
  if (height < 100) return [];
  const rows = (Array.isArray(ruleRows) ? ruleRows : [])
    .filter(row => Number.isFinite(row) && row >= 0 && row < height)
    .sort((left, right) => left - right);
  if (!rows.length) return [];

  const mergeGap = Math.max(1, Math.round(height * settings.ruleMergeShare));
  const merged: number[] = [];
  for (const row of rows) {
    if (merged.length && row - merged[merged.length - 1] <= mergeGap) continue;
    merged.push(row);
  }
  const minCard = Math.max(1, Math.round(height * settings.minCardShare));
  const headerBottom = Math.round(height * settings.headerShare);

  // Rules come in pairs: a card's top border and its bottom border, then a short gap, then the next
  // card's top border. So a rule that closed one card cannot also open the next one, and the walk
  // consumes it. Without that, the gap between two cards reads as a card of its own.
  const bands: CardBand[] = [];
  const pad = Math.max(1, Math.round(height * 0.002));
  let index = 0;
  while (index < merged.length - 1) {
    const top = merged[index];
    const bottom = merged[index + 1];
    if (bottom - top < minCard || (top < headerBottom && bottom < headerBottom * 2)) {
      index += 1;
      continue;
    }
    bands.push({
      from: Math.max(0, (top - pad) / height),
      to: Math.min(1, (bottom + pad) / height),
    });
    index += 2;
  }
  if (bands.length < 2 || bands.length > settings.maxBands) return [];
  return bands;
}
