import { describe, expect, it } from 'vitest';
import { ANSWER_KEY_BAND_FROM, appendAnswerKeyBand, needsAnswerKeyBand, normalizeBandText, readAnswerKeyBands } from './pageAnswerKeyBand';

const GRID = '1 أ  11 ب  21 ج  31 د  41 أ\n2 ب  12 ج  22 د  32 أ  42 ب\n3 ج  13 د  23 أ  33 ب  43 ج\n4 د  14 أ  24 ب  34 ج  44 د\n5 أ  15 ب  25 ج  35 د  45 أ\n6 ب  16 ج  26 د  36 أ  46 ب\n7 ج  17 د  27 أ  37 ب  47 ج\n8 د  18 أ  28 ب  38 ج  48 د\n9 أ  19 ب  29 ج  39 د  49 أ\n10 ب 20 ج  30 د  40 أ  50 ب';

const PAGE_WITH_KEY_HEADING = '**48.** أي مما يلي...\nأ) خيار\nب) خيار\nج) خيار\nد) خيار\n\n**مفتاح الإجابات السريع (المراجعة النهائية)**\n| الإجابة';

/** The same grid as the reader draws it: five column pairs, pipes and a rule under the header. */
const PIPED_GRID = [
  '| م | الإجابة | م | الإجابة | م | الإجابة | م | الإجابة | م | الإجابة |',
  '|---|---|---|---|---|---|---|---|---|---|',
  ...Array.from({ length: 10 }, (_, row) => {
    const cells: string[] = [];
    for (let column = 0; column < 5; column += 1) {
      const number = row + 1 + column * 10;
      cells.push(String(number), ['أ', 'ب', 'ج', 'د', 'أ', 'ب', 'ج', 'د', 'أ', 'ب'][row]);
    }
    return `| ${cells.join(' | ')} |`;
  }),
].join('\n');

const PAGE_WITHOUT_KEY = '**1.** سؤال\nأ) خيار\nب) خيار\nج) خيار\nد) خيار';

describe('the answer key band', () => {
  it('asks for the band only when a key is named and no table came with it', () => {
    expect(needsAnswerKeyBand(PAGE_WITH_KEY_HEADING)).toBe(true);
    expect(needsAnswerKeyBand(PAGE_WITHOUT_KEY)).toBe(false);
  });

  it('stops asking once the reading already holds the table', () => {
    expect(needsAnswerKeyBand(`${PAGE_WITH_KEY_HEADING}\n${GRID}`)).toBe(false);
  });

  it('appends the band under the heading so the route reads it as the table', () => {
    const combined = appendAnswerKeyBand(PAGE_WITH_KEY_HEADING, GRID);
    expect(combined.startsWith(PAGE_WITH_KEY_HEADING)).toBe(true);
    expect(combined).toContain('1 أ 11 ب');
    expect(combined.indexOf('1 أ 11 ب')).toBeGreaterThan(combined.indexOf('**48.**'));
  });

  it('leaves the page alone when the band came back empty', () => {
    expect(appendAnswerKeyBand(PAGE_WITH_KEY_HEADING, '   ')).toBe(PAGE_WITH_KEY_HEADING.trim());
  });

  it('reads one band for the page that needs it and none for the rest', async () => {
    const asked: number[] = [];
    const result = await readAnswerKeyBands({
      pages: [PAGE_WITHOUT_KEY, PAGE_WITH_KEY_HEADING, PAGE_WITHOUT_KEY],
      pageNumbers: [1, 7, 8],
      readPageBand: async pageNumber => { asked.push(pageNumber); return `--- صفحة ${pageNumber} ---\n${GRID}`; },
    });
    expect(asked).toEqual([7]);
    expect(result.read).toEqual([7]);
    expect(result.pages[1]).toContain('1 أ 11 ب');
    expect(result.pages[1]).toContain('50 ب');
    expect(result.pages[1]).not.toContain('--- صفحة 7 ---');
    expect(result.pages[0]).toBe(PAGE_WITHOUT_KEY);
    expect(result.bands).toEqual([{ pageNumber: 7, chars: GRID.length, parsed: true }]);
  });

  it('keeps the page as it was when the band does not parse as a table', async () => {
    const result = await readAnswerKeyBands({
      pages: [PAGE_WITH_KEY_HEADING],
      pageNumbers: [7],
      readPageBand: async () => 'صفحة فيها صور فقط',
    });
    expect(result.read).toEqual([7]);
    expect(result.pages[0]).toBe(PAGE_WITH_KEY_HEADING);
    // The band was read and did not parse: the record has to show that, because the page looks the
    // same either way from the outside.
    expect(result.bands).toEqual([{ pageNumber: 7, chars: 'صفحة فيها صور فقط'.length, parsed: false }]);
  });

  it('turns a piped grid into pairs the route can parse', () => {
    const piped = PIPED_GRID;
    const normalized = normalizeBandText(piped);
    expect(normalized).not.toContain('|');
    const combined = appendAnswerKeyBand(PAGE_WITH_KEY_HEADING, piped);
    expect(combined).toContain('1 أ 11 أ');
  });

  it('reads a piped band as the table it is', async () => {
    const piped = PIPED_GRID;
    const result = await readAnswerKeyBands({
      pages: [PAGE_WITH_KEY_HEADING],
      pageNumbers: [7],
      readPageBand: async () => piped,
    });
    expect(result.pages[0]).toContain('1 أ 11 أ');
  });

  it('starts the band below the cards', () => {
    expect(ANSWER_KEY_BAND_FROM).toBeGreaterThan(0.2);
    expect(ANSWER_KEY_BAND_FROM).toBeLessThan(0.6);
  });
});
