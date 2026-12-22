/**
 * Reading a page one card at a time, when the whole page has already failed to read.
 *
 * The bands themselves are decided in `pageCardBands` from the page's own rules; this module is the
 * two browser steps around it: draw the page and find those rules, then crop each band out of it.
 */
import { renderPdfPageImage } from './renderPdfPageImage';
import { cardBandsFromRules, type CardBand } from './pageCardBands';

/** A row counts as a rule when its longest continuous dark run spans this share of the page width. */
export const RULE_RUN_SHARE = 0.6;
/** A pixel darker than this is ink. */
export const INK_LEVEL = 235;

/**
 * The rows of a rendered page that carry a full-width rule.
 *
 * `pixels` is one grayscale value per pixel, row by row, and `width` is the page's pixel width.
 */
export function ruleRowsFromPixels(pixels: ArrayLike<number>, width: number, height: number): number[] {
  const rows: number[] = [];
  if (!width || !height) return rows;
  const needed = width * RULE_RUN_SHARE;
  for (let row = 0; row < height; row += 1) {
    let run = 0;
    let longest = 0;
    const start = row * width;
    for (let column = 0; column < width; column += 1) {
      if (pixels[start + column] < INK_LEVEL) {
        run += 1;
        if (run > longest) longest = run;
      } else {
        run = 0;
      }
    }
    if (longest >= needed) rows.push(row);
  }
  return rows;
}

/** The page's cards, found by drawing it once at the reader's own width. */
export async function findPageCardBands(file: File, pageNumber: number): Promise<CardBand[]> {
  if (typeof document === 'undefined') return [];
  const rendered = await renderPdfPageImage(file, pageNumber);
  const image = new Image();
  image.src = `data:${rendered.mimeType};base64,${rendered.data}`;
  if (typeof image.decode === 'function') await image.decode();
  const canvas = document.createElement('canvas');
  canvas.width = image.naturalWidth || image.width;
  canvas.height = image.naturalHeight || image.height;
  const context = canvas.getContext('2d');
  if (!context || !canvas.width || !canvas.height) return [];
  context.drawImage(image, 0, 0);
  const { data } = context.getImageData(0, 0, canvas.width, canvas.height);
  const gray = new Uint8Array(canvas.width * canvas.height);
  for (let index = 0, pixel = 0; index < gray.length; index += 1, pixel += 4) {
    // Luma, so a coloured band reads as ink the same way a black rule does.
    gray[index] = (data[pixel] * 299 + data[pixel + 1] * 587 + data[pixel + 2] * 114) / 1000;
  }
  return cardBandsFromRules(ruleRowsFromPixels(gray, canvas.width, canvas.height), canvas.height);
}
