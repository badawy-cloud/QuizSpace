import { describe, expect, it } from 'vitest';
import { filterStemsNotInSource } from './verbatimStem';

const paper = `--- صفحة 1 ---
Which of the following hormones stimulate follicular development in farm animals?
A) LH
B) FSH
C) Progesterone
D) Prolactin
The uterine glands secrete uterine milk under the effect of .......
Prostaglandin F2 alpha cause vasoconstrictor effect on the blood vessels
Enumerate types of ovulation`;

describe('a stem that is not in the transcription', () => {
  it('keeps the paper\'s own question', () => {
    const report = filterStemsNotInSource([
      { text: 'Which of the following hormones stimulate follicular development in farm animals?' },
      { text: 'The uterine glands secrete uterine milk under the effect of .......' },
    ], paper);
    expect(report.rows).toHaveLength(2);
    expect(report.dropped).toHaveLength(0);
  });

  it('drops the three shapes that came back from dr. Mona\'s scan', () => {
    const report = filterStemsNotInSource([
      { text: 'According to the source, what stimulates the LH & FSH surge after mating?' },
      { text: 'ماذا تفعل هذه الصفحة من التفريغ؟' },
      { text: 'ما هي الإجابة الصحيحة للمسألة 2 + 2؟' },
    ], paper);
    expect(report.rows).toHaveLength(0);
    expect(report.dropped).toHaveLength(3);
  });

  it('matches across punctuation, case and Arabic forms', () => {
    const report = filterStemsNotInSource([
      { text: 'which of the following HORMONES stimulate follicular development in farm animals' },
    ], paper);
    expect(report.rows).toHaveLength(1);
  });

  it('keeps a short stem it cannot judge', () => {
    const report = filterStemsNotInSource([{ text: 'Ovulation' }, { text: 'Define puberty' }], paper);
    expect(report.rows).toHaveLength(2);
  });

  it('reports which rows it dropped', () => {
    const report = filterStemsNotInSource([
      { text: 'Which of the following hormones stimulate follicular development in farm animals?' },
      { text: 'What is the capital of France and why does it matter here?' },
    ], paper);
    expect(report.dropped).toHaveLength(1);
    expect(report.dropped[0].stem).toContain('capital of France');
    expect(report.dropped[0].index).toBe(2);
  });
});

describe('OCR damage to a real question', () => {
  const ocr = `The regression of the corpus luteum in non-pregnant farm animals is caused by:
A) Prostaglandin F2a
B) Prolactin
The life span of corpus luteum in primates is about ............days.
Mention the role prostaglandin in regression of corpus luteum (Luotelysis)?`;

  it('keeps a stem the model cleaned up', () => {
    const report = filterStemsNotInSource([
      { text: 'Mention the role prostaglandin in regression of corpus luteum (Luteolysis)?' },
      { text: 'The regression of the corpus luteum in non-pregnant farm animals is caused by:' },
    ], ocr);
    expect(report.rows).toHaveLength(2);
    expect(report.dropped).toHaveLength(0);
  });

  it('still drops a comprehension question that borrows the page\'s words', () => {
    const report = filterStemsNotInSource([
      { text: 'According to the text, what is the regression of the corpus luteum caused by in farm animals?' },
    ], ocr);
    expect(report.rows).toHaveLength(0);
    expect(report.dropped[0].share).toBeLessThan(0.8);
  });
});
