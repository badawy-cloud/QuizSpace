import { describe, expect, it } from 'vitest';
import { findEssayHeadings, headingsAsRows } from './essayHeadings';

const page9 = `Enumerate 3 function of estrogen hormone
1-Responsible for the appearance of the secondary female sex characters like, fat distribution, wide pelvic, thinner skin.
2-Produce estrus in all species and appearance of female sexual behaviour during heat.
3-It stimulates the development and growth of duct system of the udder.

Role of estradiol (estrogen) in fertilization
1. Increase movement of cilia in fallopian tube and push the ova toward the site of fertilization.
2. Induce watery thin mucus secretion from the cervix and vagina.

Enumerate 3 function of progesterone
1-Stimulate growth and activity of endometrial gland.
2. Stimulate true growth of oviduct and uterus.`;

const page4 = `What hormone is used to synchronize estrus in farm animals by regressing the corpus luteum?
A) LH
B) FSH
C) Prostaglandin F2α
D) GnRH

The lifespan of the corpus luteum in a non-pregnant cow is approximately:
A) 3 days
B) 7 days`;

describe('a page that is a list of essay headings', () => {
  it('finds all three headings of page 9', () => {
    const headings = findEssayHeadings(page9);
    expect(headings.map(h => h.text)).toEqual([
      'Enumerate 3 function of estrogen hormone',
      'Role of estradiol (estrogen) in fertilization',
      'Enumerate 3 function of progesterone',
    ]);
  });

  it('gives each heading its own body as the model answer', () => {
    const headings = findEssayHeadings(page9);
    expect(headings[0].answer).toContain('secondary female sex characters');
    expect(headings[1].answer).toContain('movement of cilia');
    expect(headings[2].answer).toContain('endometrial gland');
  });

  it('reads no headings on an MCQ page', () => {
    expect(findEssayHeadings(page4)).toHaveLength(0);
  });

  it('adds the headings the rows do not already carry', () => {
    const result = headingsAsRows<any>([{ text: 'Enumerate 3 function of estrogen hormone' }], page9);
    expect(result.added).toBe(3);
    expect(result.rows).toHaveLength(3);
    expect(result.rows[1].type).toBe('essay');
    expect(result.rows[1].reviewRequired).toBe(true);
  });

  it('adds nothing when every heading is already there', () => {
    const result = headingsAsRows<any>([
      { text: 'Enumerate 3 function of estrogen hormone', type: 'essay', options: [] },
      { text: 'Role of estradiol (estrogen) in fertilization', type: 'essay', options: [] },
      { text: 'Enumerate 3 function of progesterone', type: 'essay', options: [] },
    ], page9);
    // The rows carry the headings but no model answer, and the page prints one under each: filling
    // them is the change, so the count is the three answers that were missing.
    expect(result.added).toBe(3);
    expect(result.rows.every(row => String(row.correctAnswer || '').trim().length > 0)).toBe(true);
    const answered = headingsAsRows([
      { text: 'Enumerate 3 function of estrogen hormone', type: 'essay', options: [], correctAnswer: 'Follicle growth and estrus behaviour.' },
      { text: 'Role of estradiol (estrogen) in fertilization', type: 'essay', options: [], correctAnswer: 'Thickens the endometrium.' },
      { text: 'Enumerate 3 function of progesterone', type: 'essay', options: [], correctAnswer: 'Prepares the uterus and maintains pregnancy.' },
    ], page9);
    expect(answered.added).toBe(0);
  });

  it('leaves a page with a single heading alone', () => {
    expect(findEssayHeadings('Define puberty\nIt is the age at which gonads produce gametes.')).toHaveLength(0);
  });
});

describe('the page marker the create flow writes', () => {
  it('is not a heading', () => {
    const withMarker = `--- صفحة 1 ---\n${page9}`;
    expect(findEssayHeadings(withMarker)).toHaveLength(3);
  });
});

describe('a short answer line under a heading', () => {
  it('is not a heading of its own', () => {
    const page = `Enumerate 3 function of estrogen hormone
Estrogen
Role of estradiol (estrogen) in fertilization
Increase movement of cilia in fallopian tube and push the ova toward the site of fertilization.
Enumerate 3 function of progesterone
Stimulate growth and activity of endometrial gland.`;
    const headings = findEssayHeadings(page);
    expect(headings.map(h => h.text)).toEqual([
      'Enumerate 3 function of estrogen hormone',
      'Role of estradiol (estrogen) in fertilization',
      'Enumerate 3 function of progesterone',
    ]);
  });
});

describe('a heading the model returned as a multiple-choice row', () => {
  it('is corrected to an essay with no options', () => {
    const result = headingsAsRows<any>([
      { text: 'Enumerate 3 function of progesterone', type: 'mcq', options: ['A', 'B', 'C', 'D'], correctIndex: 1, correctAnswer: 'B' },
    ], page9);
    const row = result.rows.find(r => r.text.startsWith('Enumerate 3 function of progesterone'));
    expect(row.type).toBe('essay');
    expect(row.options).toEqual([]);
    expect(row.correctIndex).toBe(-1);
    expect(row.correctAnswer).toContain('endometrial gland');
  });
});

describe('a line that is the tail of the previous sentence', () => {
  it('is not a heading, and neither is a table row', () => {
    const page6 = `ESSAY QUESTIONS

Enumerate types of ovulation

1- Spontaneous ovulation (not need stimulation).

- This type of ovulation occurs in most domestic species around the end of
estrus phase
- In mare ovulation often coincide with the peak of prolonged LH surge,

2- Induced (reflex) ovulation (need mating).`;
    // The section label is skipped, and one heading alone is left to the model.
    expect(findEssayHeadings(page6)).toEqual([]);
    const page8 = `Ovulation

| | Follicular phase | Luteal phase |
| :--- | :--- | :--- |

The process of release egg cell (oocyte) from the ovary.

Monoestrous animal:

Are those having one estrous cycle per year, such as wild animals.`;
    expect(findEssayHeadings(page8).map(h => h.text)).toEqual([
      'Ovulation',
      'Monoestrous animal:',
    ]);
  });
});
