import { describe, expect, it } from 'vitest';
import { applyBadgeIdentity, applyPrintedLetters, parsePageBlocks } from './badgeIdentity';

// Page 1 of his paper, as the reader actually produced questions 1-3: stem, badge alone, chips
// with أ printed last, then the answer in words.
const PAGE = `صدر الإعلان العالمي لحقوق الإنسان في عام:
1
1945 ب)
1954 ج)
1966 د)
1948 (أ) ✓
الإجابة الصحيحة: (أ) 1948
عدد مواد الإعلان العالمي لحقوق الإنسان:
2
أ) 20 مادة
ب) 50 مادة
ج) 10 مواد
30 مادة (د ✓
الإجابة الصحيحة: (د) 30 مادة
الجيل الذي يشمل الحقوق الاقتصادية والاجتماعية والثقافية هو:
3
أ) الجيل الأول
ب) الجيل الثالث
ج) الجيل الثاني ✓
د) الجيل الرابع
الإجابة الصحيحة: (ج) الجيل الثاني`;

describe('the badge is the row identity', () => {
  it('parses stem-before-badge cards with their chips and printed answers', () => {
    const blocks = parsePageBlocks(PAGE);
    expect(blocks.map(block => block.number)).toEqual([1, 2, 3]);
    expect(blocks[0].tickedLetter).toBe(0);
    expect(blocks[0].printedLetter).toBe(0);
    expect(blocks[0].optionsByLetter.get(0)).toBe('1948');
    expect(blocks[1].optionsByLetter.get(3)).toBe('30 مادة');
  });

  it('does not read an option line beginning with a number as a badge', () => {
    const blocks = parsePageBlocks(PAGE);
    expect(blocks.map(block => block.number)).not.toContain(1945);
  });

  it('parses badge-first cards and continuous numbering across a page', () => {
    const page = `48. ما عاصمة الدولة التي وقعت المعاهدة؟
أ) القاهرة
ب) الرياض ✓
ج) دبي
د) الدوحة
49
من كتب الإعلان العالمي لحقوق الإنسان؟
أ) لجنة دولية ✓
ب) دولة واحدة
ج) منظمة محلية
د) فرد واحد`;
    const blocks = parsePageBlocks(page);
    expect(blocks.map(block => block.number)).toEqual([48, 49]);
    expect(blocks[1].stem).toContain('من كتب');
  });

  it('identifies rows by wording even when a row is lost, and names the loss', () => {
    const rows = [
      { text: 'صدر الإعلان العالمي لحقوق الإنسان في عام:', options: ['1948', '1945', '1954', '1966'], correctIndex: 3 },
      // Question 2 never came back; question 3 must still take badge 3, not slide into 2.
      { text: 'الجيل الذي يشمل الحقوق الاقتصادية والاجتماعية والثقافية هو:', options: ['الجيل الأول', 'الجيل الثالث', 'الجيل الثاني', 'الجيل الرابع'], correctIndex: 0 },
    ];
    const result = applyBadgeIdentity(rows, PAGE);
    expect(result.rows.map(row => row.number)).toEqual([1, 3]);
    expect(result.identified).toBe(2);
    expect(result.missing).toEqual([2]);
  });

  it('leaves a row that matches no card without a number', () => {
    const result = applyBadgeIdentity([{ text: 'سؤال مخترع لا علاقة له بالصفحة إطلاقا', options: [] }], PAGE);
    expect(result.identified).toBe(0);
    expect(result.rows[0].number).toBeUndefined();
  });
});

describe('the printed letter attaches by option text, not position', () => {
  it('answers أ where the paper printed it, whatever order the writer returned', () => {
    const rows = [
      // Stream order, as the reader saw the chips: أ is last.
      { text: 'صدر الإعلان العالمي لحقوق الإنسان في عام:', options: ['1945', '1954', '1966', '1948'], correctIndex: 3 },
      { text: 'عدد مواد الإعلان العالمي لحقوق الإنسان:', options: ['20 مادة', '50 مادة', '10 مواد', '30 مادة'], correctIndex: 0 },
      { text: 'الجيل الذي يشمل الحقوق الاقتصادية والاجتماعية والثقافية هو:', options: ['الجيل الأول', 'الجيل الثالث', 'الجيل الثاني', 'الجيل الرابع'], correctIndex: 0 },
    ];
    const identified = applyBadgeIdentity(rows, PAGE);
    const applied = applyPrintedLetters(identified.rows, identified.blocks);
    expect(applied.rows.map(row => row.correctAnswer)).toEqual(['1948', '30 مادة', 'الجيل الثاني']);
    expect(applied.rows.map(row => row.correctIndex)).toEqual([3, 3, 2]);
    expect(applied.fromPrinted).toBe(3);
    expect(applied.filled).toBe(0);
    expect(applied.keptWriter).toBe(0);
    expect(applied.conflicts).toEqual([]);
  });

  it('keeps the writer\'s answer when the print only came close to an option', () => {
    // The card's print says «أزرق», which is not any option word for word: the closest option is
    // «أزرق داكن». That is what a misread chip looks like, and it must not replace the writer's answer.
    const page = `ما لون السماء في يوم صاف؟
7
أ) أحمر ✓
ب) أزرق
ج) أخضر
د) أصفر
الإجابة الصحيحة: (ب) أزرق`;
    const rows = [{ text: 'ما لون السماء في يوم صاف؟', options: ['أحمر', 'أزرق داكن', 'أخضر', 'أصفر'], correctIndex: 0 }];
    const identified = applyBadgeIdentity(rows, page);
    const applied = applyPrintedLetters(identified.rows, identified.blocks);
    expect(applied.rows[0].correctIndex).toBe(0);
    expect(applied.keptWriter).toBe(1);
    expect(applied.filled).toBe(0);
    expect(applied.kept).toEqual([{ number: 7, writer: 0, printed: 1 }]);
  });

  it('still lets a print that names the option word for word overrule a writer guess', () => {
    const page = `ما لون السماء في يوم صاف؟
7
أ) أحمر
ب) أزرق
ج) أخضر
د) أصفر
الإجابة الصحيحة: (ب) أزرق`;
    const rows = [{ text: 'ما لون السماء في يوم صاف؟', options: ['أحمر', 'أزرق', 'أخضر', 'أصفر'], correctIndex: 0 }];
    const identified = applyBadgeIdentity(rows, page);
    const applied = applyPrintedLetters(identified.rows, identified.blocks);
    expect(applied.rows[0].correctIndex).toBe(1);
    expect(applied.rows[0].answerSource).toBe('key');
    expect(applied.keptWriter).toBe(0);
    expect(applied.fromPrinted).toBe(1);
  });

  it('applies nothing when the printed option text is not among the row options', () => {
    const rows = [{ text: 'صدر الإعلان العالمي لحقوق الإنسان في عام:', options: ['1900', '1910', '1920', '1930'], correctIndex: 2 }];
    const identified = applyBadgeIdentity(rows, PAGE);
    const applied = applyPrintedLetters(identified.rows, identified.blocks);
    expect(applied.rows[0].correctIndex).toBe(2);
    expect(applied.fromPrinted + applied.fromTick).toBe(0);
  });
});

describe('a column read that dumps chips at the foot of the page', () => {
  // Generated Arabic paper, page 3 as the reader returned it: right column first, so each
  // card's ج/أ chips land after the last card. The printed line still names the answer.
  const COLUMN_PAGE = `17
في الشكل الموضح، ما اسم الجزء الأخضر المسؤول عن البناء الضوئي؟
ب) الجذر
د) الزهرة
الإجابة الصحيحة: (أ) الورقة
18
كم يوما تستغرق فترة حمل البقرة تقريبا؟
ب) 280 يوما ✓
د) 340 يوما
الإجابة الصحيحة: (ب) 280 يوما
ج) الساق
أ) الورقة ✓`;

  it('resolves the printed answer by its words when the chip is not on the card', () => {
    const rows = [
      { text: 'في الشكل الموضح، ما اسم الجزء الأخضر المسؤول عن البناء الضوئي؟', options: ['الجذر', 'الزهرة', 'الساق', 'الورقة'], correctIndex: 0 },
      { text: 'كم يوما تستغرق فترة حمل البقرة تقريبا؟', options: ['280 يوما', '340 يوما', '200 يوم', '150 يوما'], correctIndex: 0 },
    ];
    const identity = applyBadgeIdentity(rows, COLUMN_PAGE);
    expect(identity.rows.map(row => (row as any).paperNumber)).toEqual([17, 18]);
    const applied = applyPrintedLetters(identity.rows, identity.blocks);
    expect(applied.rows[0].correctAnswer).toBe('الورقة');
    expect(applied.rows[0].correctIndex).toBe(3);
    expect(applied.fromPrinted).toBe(2);
  });
});

describe('five- and six-option cards', () => {
  // The analyser reads أ-و / A-F, but the badge path stopped at د/d: a card whose answer was the
  // fifth or sixth chip lost its printed line and its tick, and the row kept no answer at all.
  const SIX = `1. أي مما يلي من الفواكه؟
أ) الخيار
ب) الجزر
ج) البطاطس
د) البصل
ه) التفاح
و) الخس
الإجابة الصحيحة: (ه) التفاح
2. ما الفرق بين التفاح
و الخس من حيث التصنيف الغذائي؟
أ) كلاهما فاكهة
ب) كلاهما خضار
ج) التفاح فاكهة
د) الخس فاكهة
ه) لا فرق
و) التفاح فاكهة والخس خضار ✓
الإجابة الصحيحة: (و) التفاح فاكهة والخس خضار`;

  it('parses ه/و chips, the printed line and the tick', () => {
    const blocks = parsePageBlocks(SIX);
    expect(blocks.map(block => block.number)).toEqual([1, 2]);
    expect([...blocks[0].optionsByLetter.keys()]).toEqual([0, 1, 2, 3, 4, 5]);
    expect(blocks[0].printedLetter).toBe(4);
    expect(blocks[1].tickedLetter).toBe(5);
    expect(blocks[1].printedLetter).toBe(5);
  });

  it('does not read the bare conjunction و in a wrapped stem as the sixth chip', () => {
    const blocks = parsePageBlocks(SIX);
    expect(blocks[1].stem).toContain('و الخس من حيث التصنيف');
    expect(blocks[1].optionsByLetter.get(5)).toBe('التفاح فاكهة والخس خضار');
  });

  it('attaches the fifth and sixth answers to their rows by option text', () => {
    const rows = [
      { text: 'أي مما يلي من الفواكه؟', options: ['الخيار', 'الجزر', 'البطاطس', 'البصل', 'التفاح', 'الخس'], correctIndex: -1 },
      { text: 'ما الفرق بين التفاح و الخس من حيث التصنيف الغذائي؟', options: ['كلاهما فاكهة', 'كلاهما خضار', 'التفاح فاكهة', 'الخس فاكهة', 'لا فرق', 'التفاح فاكهة والخس خضار'], correctIndex: -1 },
    ];
    const identity = applyBadgeIdentity(rows, SIX);
    const applied = applyPrintedLetters(identity.rows, identity.blocks);
    expect(applied.rows.map(row => row.correctIndex)).toEqual([4, 5]);
    expect(applied.fromPrinted).toBe(2);
  });
});

describe('a badge number printed on two cards identifies neither', () => {
  const card = (number: number, letter: number, text: string) => ({
    number,
    optionsByLetter: new Map([[0, 'أحمر'], [1, 'أزرق'], [2, 'أخضر'], [3, 'أصفر']]),
    printedLetter: letter,
    printedText: text,
    tickedLetter: null,
  });
  it('leaves both rows with the writer answer when their number collides', () => {
    const blocks = [card(1, 2, 'أخضر'), card(1, 0, 'أحمر')] as any;
    const rows = [
      { number: 1, options: ['أحمر', 'أزرق', 'أخضر', 'أصفر'], correctIndex: 0 },
      { number: 1, options: ['أحمر', 'أزرق', 'أخضر', 'أصفر'], correctIndex: 1 },
    ];
    const result = applyPrintedLetters(rows, blocks);
    expect(result.rows[0].correctIndex).toBe(0);
    expect(result.rows[1].correctIndex).toBe(1);
    expect(result.filled).toBe(0);
  });
  it('still applies the print when the number is unique', () => {
    const blocks = [card(1, 2, 'أخضر'), card(2, 0, 'أحمر')] as any;
    const rows = [
      { number: 1, options: ['أحمر', 'أزرق', 'أخضر', 'أصفر'], correctIndex: 0 },
      { number: 2, options: ['أحمر', 'أزرق', 'أخضر', 'أصفر'], correctIndex: 1 },
    ];
    const result = applyPrintedLetters(rows, blocks);
    expect(result.rows[0].correctIndex).toBe(2);
    expect(result.rows[1].correctIndex).toBe(0);
  });
});
