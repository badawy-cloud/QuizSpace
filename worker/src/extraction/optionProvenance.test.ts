import { describe, expect, it } from 'vitest';
import { enforceOptionProvenance, type ProvenanceRow } from './optionProvenance';

const section = [
  '1. المدة الطبيعية لدورة الشبق في الأبقار؟',
  'أ) 21 يومًا',
  'ب) 15 يومًا',
  'ج) 30 يومًا',
  'د) 45 يومًا',
  '2. المرض الذي يصيب الضرع ويسبب تغير لون اللبن؟',
  'أ) التهاب الضرع',
  'ب) الزنك',
  'ج) الموسفور',
  'د) مشيمة متعددة الأطباق',
].join('\n');

describe('enforceOptionProvenance', () => {
  it('keeps a row whose options sit under its own stem', () => {
    const rows: ProvenanceRow[] = [{
      number: 1,
      text: 'المدة الطبيعية لدورة الشبق في الأبقار؟',
      options: ['أ) 21 يومًا', 'ب) 15 يومًا', 'ج) 30 يومًا', 'د) 45 يومًا'],
    }];
    const report = enforceOptionProvenance(rows, section);
    expect(report.dropped).toHaveLength(0);
    expect(rows[0].options).toHaveLength(4);
  });

  it('takes the options away when they came from another question', () => {
    const rows: ProvenanceRow[] = [{
      number: 1,
      text: 'المدة الطبيعية لدورة الشبق في الأبقار؟',
      options: ['أ) التهاب الضرع', 'ب) الزنك', 'ج) الموسفور', 'د) مشيمة متعددة الأطباق'],
    }];
    const report = enforceOptionProvenance(rows, section);
    expect(report.dropped).toHaveLength(1);
    expect(rows[0].options).toEqual([]);
    expect(rows[0].optionsUnreadable).toBe(true);
    expect(rows[0].reviewRequired).toBe(true);
  });

  it('judges each row against its own block, not the whole page', () => {
    const rows: ProvenanceRow[] = [
      { number: 2, text: 'المرض الذي يصيب الضرع ويسبب تغير لون اللبن؟', options: ['أ) التهاب الضرع', 'ب) الزنك', 'ج) الموسفور', 'د) مشيمة متعددة الأطباق'] },
      { number: 1, text: 'المدة الطبيعية لدورة الشبق في الأبقار؟', options: ['أ) التهاب الضرع', 'ب) الزنك', 'ج) الموسفور', 'د) مشيمة متعددة الأطباق'] },
    ];
    enforceOptionProvenance(rows, section);
    expect(rows[0].options).toHaveLength(4);
    expect(rows[1].options).toEqual([]);
  });

  it('takes the options away when the stem is not in the source at all', () => {
    const rows: ProvenanceRow[] = [{ number: 1, text: 'سؤال ليس في النص إطلاقًا؟', options: ['أ) واحد', 'ب) اثنان'] }];
    const report = enforceOptionProvenance(rows, section);
    expect(report.dropped).toHaveLength(1);
    expect(report.dropped[0].reason).toBe('stem-not-located');
    expect(rows[0].options).toEqual([]);
    expect(rows[0].optionsUnreadable).toBe(true);
  });
});

describe('numeric options are compared as numbers, not glyphs', () => {
  it('keeps p8\'s four numeric choices when the page prints them in Arabic-Indic numerals', () => {
    const rows: any[] = [{
      number: 7,
      text: 'يرتفع السعر من 20 إلى 25 وتنخفض الكمية المطلوبة بنسبة 10%. معامل المرونة يساوي:',
      options: ['0.2', '0.4', '0.5', '2.5'],
    }];
    const section = 'يرتفع السعر من 20 إلى 25 وتنخفض الكمية المطلوبة بنسبة 10%. معامل المرونة يساوي: أ) ٠٫٢ ب) ٠٫٤ ج) ٠٫٥ د) ٢٫٥';
    const report = enforceOptionProvenance(rows, section);
    expect(report.dropped).toHaveLength(0);
    expect(rows[0].options).toEqual(['0.2', '0.4', '0.5', '2.5']);
  });

  it('still drops a foreign option set of numbers the page does not state', () => {
    const rows: any[] = [{ number: 3, text: 'كم عدد الأبقار في القطيع؟', options: ['0.2', '0.4'] }];
    const section = 'كم عدد الأبقار في القطيع؟ أ) ٢٤ ب) ٣٠ ج) ٣٦ د) ٤٨';
    const report = enforceOptionProvenance(rows, section);
    expect(report.dropped).toHaveLength(1);
    expect(rows[0].options).toEqual([]);
  });
});
