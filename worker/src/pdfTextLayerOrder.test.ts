import { describe, expect, it } from 'vitest';
import { buildPdfTextLines, glyphNoiseRatio, isReversedArabicLine, isUnreadableTextLayer, looksReadable, reverseVisualLine } from './pdfTextLines';

/**
 * The export writes an Arabic line as one glyph per item, right to left, in reading order. The reader
 * must keep that order instead of sorting it back into the visual one.
 */
function item(str: string, x: number, y = 700, width = 6) {
  return { str, x, y, width, transform: [10, 0, 0, 10, x, y] };
}

describe('a text layer already in logical order', () => {
  const logical = [
    item('ﻣ', 400), item('ﺎ', 394), item(' ', 388), item('ﻫ', 382), item('ﻮ', 376),
    item(' ', 370), item('ﺍ', 364), item('ﻟ', 358), item('ﺘ', 352), item('ﻌ', 346), item('ﺮ', 340), item('ﻳ', 334), item('ﻒ', 328),
  ];

  it('is read in the order the file wrote it', () => {
    const [line] = buildPdfTextLines(logical);
    expect(line.text).toBe('ما هو التعريف');
  });

  it('is not reversed by a position sort', () => {
    const [line] = buildPdfTextLines(logical);
    expect(line.text.startsWith('ما')).toBe(true);
  });
});

describe('a text layer in visual order', () => {
  const visual = [
    item('ﻒ', 328), item('ﻳ', 334), item('ﺮ', 340), item('ﻌ', 346), item('ﺘ', 352), item('ﻟ', 358),
    item('ﺍ', 364), item(' ', 370), item('ﻮ', 376), item('ﻫ', 382), item(' ', 388), item('ﺎ', 394), item('ﻣ', 400),
  ];

  it('is still put back into reading order', () => {
    const [line] = buildPdfTextLines(visual);
    expect(line.text).toBe('ما هو التعريف');
  });
});

describe('isReversedArabicLine', () => {
  it('flags a line stored backwards', () => {
    expect(isReversedArabicLine('ددعتم نم رايتخالا ةلئسأ كنب')).toBe(true);
  });

  it('leaves a line that already reads correctly', () => {
    expect(isReversedArabicLine('بنك أسئلة الاختيار من متعدد')).toBe(false);
  });

  it('does not fire on short fragments', () => {
    expect(isReversedArabicLine('الدرجة')).toBe(false);
  });
});

describe('reverseVisualLine', () => {
  it('restores the words and keeps a number the right way round', () => {
    expect(reverseVisualLine('ررقم 50 ناسنإلا قوقح')).toBe('حقوق الإنسان 50 مقرر');
  });
});

describe('looksReadable', () => {
  it('rejects detached single letters', () => {
    expect(looksReadable('ن ا س ن ا ل ج ه ا ز ا ل د و ر ي')).toBe(false);
  });

  it('accepts a sentence', () => {
    expect(looksReadable('يتكون الجهاز الدوري من القلب والأوعية الدموية والدم')).toBe(true);
  });

  it('rejects a layer that came back as symbol noise', () => {
    const noisy = '±ϓ hε̅ʛ.ּ± ʞהǠ ˍ ӷǣȓ εƣӵʛ.הβ ʙˁʅ ӱ/ גϓғӵʛ.ֻ ϒּӵе×ʛ.';
    expect(glyphNoiseRatio(noisy)).toBeGreaterThan(0.12);
    expect(looksReadable(noisy)).toBe(false);
  });
});

describe('isUnreadableTextLayer', () => {
  const arabicPage = 'يتكون الجهاز الدوري من القلب والأوعية الدموية والدم';
  // The shape that was thrown away whole: a bilingual page whose Arabic is a heading over clean English.
  const bilingualPage = 'Chapter 1: Basics, Traits and Gene Frequency (1 - 29) المراجعة النهائية لبنك الأسئلة Epistasis Animal Breeding Variation Genetic potential mating system Population';

  it('accepts a readable Arabic page', () => {
    expect(isUnreadableTextLayer(arabicPage)).toBe(false);
  });

  it('accepts an English page', () => {
    expect(isUnreadableTextLayer('Epistasis Animal Breeding Variation Genetic potential mating system Population')).toBe(false);
  });

  it('accepts a bilingual page whose Arabic is the minority of its letters', () => {
    expect(isUnreadableTextLayer(bilingualPage)).toBe(false);
  });

  it('accepts a short Arabic title on a page of numbers', () => {
    expect(isUnreadableTextLayer('2026 / 1 - 29 المراجعة النهائية')).toBe(false);
  });

  it('rejects detached single letters', () => {
    expect(isUnreadableTextLayer('ن ا س ن ا ل ج ه ا ز ا ل د و ر ي')).toBe(true);
  });

  it('rejects an Arabic page that came back as symbol noise', () => {
    const noisy = 'يتكون ±ϓ الجهاز ʛ.ּ± الدوري ʞהǠ من ˍ القلب ӷǣȓ والأوعية εƣӵʛ والدم ʙˁʅ';
    expect(isUnreadableTextLayer(noisy)).toBe(true);
  });
});
