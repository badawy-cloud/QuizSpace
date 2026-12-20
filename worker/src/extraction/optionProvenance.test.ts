import { describe, expect, it } from 'vitest';
import { enforceOptionProvenance } from './optionProvenance';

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
    const rows = [{
      number: 1,
      text: 'المدة الطبيعية لدورة الشبق في الأبقار؟',
      options: ['أ) 21 يومًا', 'ب) 15 يومًا', 'ج) 30 يومًا', 'د) 45 يومًا'],
    }];
    const report = enforceOptionProvenance(rows, section);
    expect(report.dropped).toHaveLength(0);
    expect(rows[0].options).toHaveLength(4);
  });

  it('takes the options away when they came from another question', () => {
    const rows = [{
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
    const rows = [
      { number: 2, text: 'المرض الذي يصيب الضرع ويسبب تغير لون اللبن؟', options: ['أ) التهاب الضرع', 'ب) الزنك', 'ج) الموسفور', 'د) مشيمة متعددة الأطباق'] },
      { number: 1, text: 'المدة الطبيعية لدورة الشبق في الأبقار؟', options: ['أ) التهاب الضرع', 'ب) الزنك', 'ج) الموسفور', 'د) مشيمة متعددة الأطباق'] },
    ];
    enforceOptionProvenance(rows, section);
    expect(rows[0].options).toHaveLength(4);
    expect(rows[1].options).toEqual([]);
  });

  it('leaves a row it cannot place alone', () => {
    const rows = [{ text: 'سؤال ليس في النص إطلاقًا؟', options: ['أ) واحد', 'ب) اثنان'] }];
    const report = enforceOptionProvenance(rows, section);
    expect(report.dropped).toHaveLength(0);
    expect(rows[0].options).toHaveLength(2);
  });
});
