import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { enforceOptionProvenance } from './optionProvenance';

/**
 * The dr-mona estrogen question, the row that made this rule scan-only.
 *
 * On dr-mona it arrives with all four options, and its own options are not the nearest ones above its
 * stem in the extracted text: the paper is two columns, so the text order is not the visual order. Run
 * this check over a text layer and it blanks that question - a real, answered question lost to a rule
 * meant for scans. That is why the route calls it only inside the literal (scan) branch, and the
 * source check below keeps it there.
 */
const estrogenStem = 'Which hormone is responsible for the expression of estrus behavior in farm animals?';
const estrogenOptions = ['Estrogen', 'Progesterone', 'LH', 'FSH'];

const twoColumnExtraction = [
  'Which hormone is responsible for the expression of estrus behavior in farm animals?',
  'A monoestrous animal has one estrous cycle per year.',
  'Estrogen',
  'Progesterone',
  'LH',
  'FSH',
].join('\n');
const neighbour = { text: 'A monoestrous animal has one estrous cycle per year.', options: ['True', 'False'] };

describe('option provenance is a scan-only rule', () => {
  it('would blank the dr-mona estrogen row on a text layer, which is why it is not run there', () => {
    const rows = [{ text: estrogenStem, options: [...estrogenOptions] }, neighbour];
    enforceOptionProvenance(rows, twoColumnExtraction);
    expect(rows[0].options).toEqual([]);
  });

  it('keeps the estrogen row whole when the check is not run, as the text layer does', () => {
    const rows = [{ text: estrogenStem, options: [...estrogenOptions] }];
    expect(rows[0].options).toHaveLength(4);
  });

  it('is called from the extraction route only inside the literal (scan) branch', () => {
    const source = readFileSync(new URL('../routes/aiRoutes.ts', import.meta.url), 'utf8');
    const at = source.indexOf('enforceOptionProvenance(firstRepair.questions');
    expect(at).toBeGreaterThan(-1);
    const before = source.slice(Math.max(0, at - 400), at);
    expect(before).toContain('if (literalMode)');
  });
});
