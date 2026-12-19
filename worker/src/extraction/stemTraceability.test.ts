import { describe, expect, it } from 'vitest';
import { filterUntraceableStems } from './stemTraceability';

const source = `امتحان مقرر الإنتاج الحيواني والصحة العامة
1. الهرمون المسؤول عن تحفيز نمو الجريبات في حيوانات المزرعة
أ) LH ب) FSH ج) البرولاكتين د) الأوكسيتوسين
2. المدة الطبيعية لدورة الشبق في الأبقار
أ) 18 يوم ب) 21 يوم ج) 24 يوم د) 28 يوم`;

describe('filterUntraceableStems', () => {
  it('keeps a stem copied from the document', () => {
    const kept = filterUntraceableStems([
      { text: 'الهرمون المسؤول عن تحفيز نمو الجريبات في حيوانات المزرعة', correctAnswer: 'FSH' },
    ], source);
    expect(kept.questions).toHaveLength(1);
    expect(kept.dropped).toHaveLength(0);
  });

  it('drops a stem the document does not contain', () => {
    const result = filterUntraceableStems([
      { text: 'هل القراءة مفيدة للصحة النفسية؟', correctAnswer: 'False' },
      { text: 'المدة الطبيعية لدورة الشبق في الأبقار', correctAnswer: '21 يوم' },
    ], source);
    expect(result.questions).toHaveLength(1);
    expect(result.dropped).toHaveLength(1);
    expect(result.dropped[0].reason).toBe('not-in-source');
    expect(result.dropped[0].index).toBe(1);
  });

  it('drops a copy of the prompt example by name', () => {
    const example = `*[mcq] Which city stands on the river Nile?\n+A) Aleppo\n+B) Aswan= ✓\n+C) Sanaa`;
    const result = filterUntraceableStems([
      { text: 'Which city stands on the river Nile?', correctAnswer: 'Aswan' },
      { text: 'الهرمون المسؤول عن تحفيز نمو الجريبات في حيوانات المزرعة', correctAnswer: 'FSH' },
    ], source, { exampleText: example });
    expect(result.dropped).toHaveLength(1);
    expect(result.dropped[0].reason).toBe('prompt-example');
    expect(result.questions).toHaveLength(1);
  });

  it('keeps a short stem made only of function words rather than guessing', () => {
    const result = filterUntraceableStems([{ text: 'ما هو؟', correctAnswer: '' }], source);
    expect(result.questions).toHaveLength(1);
  });
});

describe('filterUntraceableStems: option phrases', () => {
  const source = `الهرمون المسؤول عن تحفيز نمو الجريبات في حيوانات المزرعة
أ) الهرمون الأول ب) الهرمون الثاني ج) الهرمون الثالث د) الهرمون الرابع`;

  it('keeps an option that appears as a phrase in the document', () => {
    const result = filterUntraceableStems([
      { text: 'الهرمون المسؤول عن تحفيز نمو الجريبات في حيوانات المزرعة', options: ['الهرمون الثاني'], correctAnswer: 'الهرمون الثاني' },
    ], source, { requireOptionPhrases: true, strict: true });
    expect(result.dropped).toHaveLength(0);
  });

  it('drops an option that is not a phrase in the document', () => {
    const result = filterUntraceableStems([
      { text: 'الهرمون المسؤول عن تحفيز نمو الجريبات في حيوانات المزرعة', options: ['الهرمون السابع', 'الهرمون الثاني'], correctAnswer: 'الهرمون الثاني' },
    ], source, { requireOptionPhrases: true, strict: true });
    expect(result.dropped).toHaveLength(1);
    expect(result.dropped[0].reason).toBe('option-not-in-source');
  });
});
