import { describe, expect, it } from 'vitest';
import { findEssayHeadingsFromLines } from './essayHeadings';

/**
 * p6: one page, a bold title, two bold section labels, six true/false statements each with its answer,
 * and eight bold short-answer headings that each end with a full stop, with the model answer printed
 * underneath. The sentence-shape reader threw away all eight because a line ending in a full stop was
 * treated as body text; a person reads them as headings because they are heavier than the page and set
 * off from the text above.
 */
const page = [
  { text: 'Reproduction - Written Paper', bold: true, size: 18, y: 780 },
  { text: 'Write your answers in the space provided.', bold: false, size: 11, y: 760 },
  { text: 'Section I: True or False', bold: true, size: 13, y: 740 },
  { text: 'The mare is a seasonal polyestrous animal with long-day breeding.', bold: false, size: 11, y: 725 },
  { text: 'Answer: True', bold: false, size: 11, y: 712 },
  { text: 'Section II: Write short answers', bold: true, size: 13, y: 660 },
  { text: 'List the functions of estrogen in the female reproductive tract.', bold: true, size: 11, y: 640 },
  { text: 'Estrogen drives follicle growth, causes estrus behaviour and thickens the endometrium.', bold: false, size: 11, y: 627 },
  { text: 'Define elasticity of demand and state the factors that affect it.', bold: true, size: 11, y: 600 },
  { text: 'It is the percentage change in quantity demanded divided by the percentage change in price.', bold: false, size: 11, y: 587 },
  { text: 'Define puberty and state the main factors that affect its onset.', bold: true, size: 11, y: 560 },
  { text: 'Puberty is the age at which the gonads become capable of producing gametes and hormones.', bold: false, size: 11, y: 547 },
];

describe('headings read from how the page looks', () => {
  it('finds the short-answer headings even though each ends with a full stop', () => {
    const headings = findEssayHeadingsFromLines(page);
    expect(headings.map(heading => heading.text)).toEqual([
      'List the functions of estrogen in the female reproductive tract.',
      'Define elasticity of demand and state the factors that affect it.',
      'Define puberty and state the main factors that affect its onset.',
    ]);
  });

  it('gives each heading the printed answer underneath it', () => {
    const headings = findEssayHeadingsFromLines(page);
    expect(headings[0].answer).toContain('Estrogen drives follicle growth');
    expect(headings[2].answer).toContain('the age at which the gonads');
  });

  it('leaves the paper title, the section labels and the answer lines out', () => {
    const texts = findEssayHeadingsFromLines(page).map(heading => heading.text);
    expect(texts.some(text => /Written Paper/.test(text))).toBe(false);
    expect(texts.some(text => /^Section/.test(text))).toBe(false);
    expect(texts.some(text => /^Answer:/.test(text))).toBe(false);
  });

  it('reads a heading set larger than the body even when it is not bold', () => {
    const larger = [
      { text: 'Define puberty and state its onset factors', bold: false, size: 15, y: 600 },
      { text: 'It is the age at which the gonads produce gametes.', bold: false, size: 11, y: 585 },
      { text: 'Explain the role of the corpus luteum', bold: false, size: 15, y: 560 },
      { text: 'It secretes progesterone after ovulation.', bold: false, size: 11, y: 545 },
      { text: 'Compare the follicular and luteal phases', bold: false, size: 15, y: 520 },
      { text: 'One is estrogen-led, the other progesterone-led.', bold: false, size: 11, y: 505 },
    ];
    expect(findEssayHeadingsFromLines(larger)).toHaveLength(3);
  });

  it('reads no headings on a page that carries options', () => {
    const mcq = [
      { text: 'The corpus luteum secretes which hormone?', bold: true, size: 12, y: 700 },
      { text: 'A) Estrogen', bold: false, size: 11, y: 685 },
      { text: 'B) Progesterone', bold: false, size: 11, y: 670 },
    ];
    expect(findEssayHeadingsFromLines(mcq)).toEqual([]);
  });
});
