import type { WordTheme } from './secretWordColors';

/**
 * The surfaces «كلمة السر» is drawn on, one set per theme.
 *
 * Both sets are the games family's paper: cream sheet, deep ink green and
 * brass in the light; the same sheet after dark — ink-green black paper,
 * cream ink, brighter brass. The material here is the sealed envelope: the
 * riddle card is the flap, the password slots its wax-stamped seal, and the
 * shadows are the family's hard letterpress offset, never a blur.
 *
 * Everything the game paints comes from here, including the password slots, the
 * tray and the clue, so the stage list and the victory panel cannot drift away
 * from the board they sit next to.
 */
export interface SurfaceTokens {
  /** The page behind the game. */
  canvas: string;
  /** The cards on it. */
  card: string;
  /** A card's edge. */
  border: string;
  /** A step off the canvas, for a pressed or hovered control. */
  subtle: string;
  /** The hairline between rows inside a card. */
  hairline: string;
  /** The board's own edge. */
  edge: string;
  /** Body text. */
  text: string;
  /** Secondary text. */
  muted: string;
  /** The quietest text, still readable. */
  faint: string;
  /** The board sheet. */
  sheet: string;
  /** The board's hairline edge, one step lighter than the sheet. */
  sheetEdge: string;
  /** The line between two board cells. */
  cellLine: string;
  /** The board's shadow, which is what lifts it off the page. */
  sheetShadow: string;
  /** The stage's accent, as text. */
  accent: string;
  /** The stage's accent, as a wash behind it. */
  accentWash: string;
  /** That wash's edge. */
  accentWashBorder: string;
  /** A stronger edge for the same wash, on the live chip. */
  accentWashBorderStrong: string;
  /** The ochre the owner uses for the password: its ink, tint and edges. */
  ochre: string;
  ochreTint: string;
  ochreBorder: string;
  ochreText: string;
  /** The olive he uses for a letter the game filled in for you. */
  olive: string;
  oliveTint: string;
  oliveBorder: string;
  oliveText: string;
  /** The password card's wash while its phase is open. */
  clueFrom: string;
  clueTo: string;
  /** A card's own shadow, and the floating shadow a panel takes. */
  shadowCard: string;
  shadowFloat: string;
  /** A password cell that no word uses. */
  spareBg: string;
  spareText: string;
  slotEmptyBg: string;
  slotEmptyBorder: string;
  slotEmptyText: string;
  slotFilledBg: string;
  slotFilledBorder: string;
  slotFilledText: string;
  slotWrongBg: string;
  slotWrongBorder: string;
  slotWrongText: string;
  trayBg: string;
  trayBorder: string;
  trayText: string;
  /** A word's chip before it is found. */
  chipNeutral: string;
  /** The bar behind the level's progress. */
  track: string;
  star: string;
  coin: string;
  /** Text drawn on the stage accent. */
  onAccent: string;
  toastBg: string;
  toastText: string;
  /** The victory panel, which covers the board. */
  overlay: string;
}

export const SURFACES: Record<WordTheme, SurfaceTokens> = {
  light: {
    canvas: '#F7F0DF',
    card: '#FCF7EA',
    border: '#D8C9A3',
    subtle: '#EFE3C8',
    hairline: '#E7DCC0',
    edge: '#C9B586',
    text: '#123B2F',
    muted: '#2E5748',
    faint: '#5C7568',
    sheet: '#FCF7EA',
    sheetEdge: '#C9B586',
    cellLine: '#E7DCC0',
    sheetShadow: '3px 3px 0 rgba(18, 59, 47, 0.28)',
    accent: '#123B2F',
    accentWash: '#EFE3C8',
    accentWashBorder: '#C9A24B',
    accentWashBorderStrong: '#A87F33',
    ochre: '#A87F33',
    ochreTint: '#F3E5C3',
    ochreBorder: '#C9A24B',
    ochreText: '#7A5A1E',
    olive: '#1E7A4F',
    oliveTint: '#DFF0E4',
    oliveBorder: '#9CCBAA',
    oliveText: '#14532D',
    clueFrom: '#FCF7EA',
    clueTo: '#F7F0DF',
    shadowCard: '3px 3px 0 rgba(18, 59, 47, 0.22)',
    shadowFloat: '5px 5px 0 rgba(18, 59, 47, 0.30)',
    spareBg: '#F3E5C3',
    spareText: '#7A5A1E',
    slotEmptyBg: '#EFE3C8',
    slotEmptyBorder: '#C9B586',
    slotEmptyText: '#5C7568',
    slotFilledBg: '#F3E5C3',
    slotFilledBorder: '#A87F33',
    slotFilledText: '#123B2F',
    slotWrongBg: '#F6DDD3',
    slotWrongBorder: '#B3402A',
    slotWrongText: '#8F2F1D',
    trayBg: '#FCF7EA',
    trayBorder: '#C9B586',
    trayText: '#123B2F',
    chipNeutral: '#EFE3C8',
    track: '#E7DCC0',
    star: '#7A5A1E',
    coin: '#7A5A1E',
    onAccent: '#F7F0DF',
    toastBg: '#123B2F',
    toastText: '#F7F0DF',
    overlay: 'rgba(247, 240, 223, 0.97)',
  },
  dark: {
    canvas: '#0B1E17',
    card: '#12291F',
    border: '#2A4A3A',
    subtle: '#16301F',
    hairline: '#1E3A2C',
    edge: '#4A6B52',
    text: '#F1E8D2',
    muted: '#C9BC9C',
    faint: '#9AA88F',
    sheet: '#1A3A2B',
    sheetEdge: '#4A6B52',
    cellLine: '#1E3A2C',
    sheetShadow: '3px 3px 0 rgba(0, 0, 0, 0.55)',
    accent: '#D4AF5A',
    accentWash: '#1C3527',
    accentWashBorder: '#4A6B52',
    accentWashBorderStrong: '#D4AF5A',
    ochre: '#D4AF5A',
    ochreTint: '#2E2A14',
    ochreBorder: '#8A6D2F',
    ochreText: '#E8C97E',
    olive: '#4CC38A',
    oliveTint: '#14301F',
    oliveBorder: '#2E6B45',
    oliveText: '#A7E8C3',
    clueFrom: '#12291F',
    clueTo: '#0B1E17',
    shadowCard: '3px 3px 0 rgba(0, 0, 0, 0.50)',
    shadowFloat: '5px 5px 0 rgba(0, 0, 0, 0.60)',
    spareBg: '#2E2A14',
    spareText: '#E8C97E',
    slotEmptyBg: '#0B1E17',
    slotEmptyBorder: '#4A6B52',
    slotEmptyText: '#9AA88F',
    slotFilledBg: '#1C3527',
    slotFilledBorder: '#D4AF5A',
    slotFilledText: '#F1E8D2',
    slotWrongBg: '#3A1D14',
    slotWrongBorder: '#E07856',
    slotWrongText: '#F2B49B',
    trayBg: '#16301F',
    trayBorder: '#4A6B52',
    trayText: '#F1E8D2',
    chipNeutral: '#16301F',
    track: '#1E3A2C',
    star: '#E8C97E',
    coin: '#E8C97E',
    onAccent: '#0B1E17',
    toastBg: '#F1E8D2',
    toastText: '#0B1E17',
    overlay: 'rgba(11, 30, 23, 0.97)',
  },
};

/** The tokens as CSS custom properties, for the game's own class names to read. */
export function surfaceVars(theme: WordTheme): Record<string, string> {
  const tokens = SURFACES[theme] ?? SURFACES.light;
  const vars: Record<string, string> = {};
  for (const [key, value] of Object.entries(tokens)) {
    vars[`--sw-${key.replace(/[A-Z]/g, (letter) => `-${letter.toLowerCase()}`)}`] = value;
  }
  return vars;
}
