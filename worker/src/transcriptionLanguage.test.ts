import { describe, expect, it } from 'vitest';
import {
  detectOutputLanguage,
  fieldScript,
  findLanguageMismatches,
  languageDirective,
  languageExamples,
} from './transcriptionLanguage';
import { parseTextProtocolQuestions } from './transcriptionTextProtocol';

const ARABIC_PAGE = 'يقع السد العالي جنوب مدينة أسوان، وتبلغ السعة القصوى للبحيرة نحو 169 مليار متر مكعب عند منسوب 183 مترًا.';
const ENGLISH_PAGE = 'The High Dam lies south of the city of Aswan, and the lake holds about 169 billion cubic metres at a level of 183 metres.';

describe('detectOutputLanguage', () => {
  it('reads the language of the page', () => {
    expect(detectOutputLanguage(ARABIC_PAGE)).toBe('ar');
    expect(detectOutputLanguage(ENGLISH_PAGE)).toBe('en');
  });

  it('refuses to guess from a page of numbers and symbols', () => {
    expect(detectOutputLanguage('169 31.6 47.7 183 1960 % 500')).toBe('unknown');
  });

  it('is not fooled by a short English header on an Arabic page', () => {
    expect(detectOutputLanguage('VETERINARY ECONOMICS\n' + ARABIC_PAGE + ARABIC_PAGE)).toBe('ar');
  });
});

describe('fieldScript', () => {
  it('labels a field by the script it is written in', () => {
    expect(fieldScript('ما عاصمة السعودية؟')).toBe('ar');
    expect(fieldScript('What is the capital of Saudi Arabia?')).toBe('en');
    expect(fieldScript('169')).toBe('none');
    expect(fieldScript('ما عاصمة Saudi Arabia؟')).toBe('mixed');
  });
});

describe('findLanguageMismatches', () => {
  const arabicRows = [
    { text: 'ما عاصمة السعودية؟', options: ['الدمام', 'الرياض'], correctAnswer: 'الرياض' },
    { text: 'كم تبلغ السعة؟', options: ['169', '183'], correctAnswer: '169' },
  ];
  const englishRows = [
    { text: 'What is the capital of Saudi Arabia?', options: ['Dammam', 'Riyadh'], correctAnswer: 'Riyadh' },
  ];

  it('flags an Arabic reply to an English page, naming the fields', () => {
    const mismatches = findLanguageMismatches(arabicRows, 'en');
    expect(mismatches).toHaveLength(2);
    expect(mismatches[0].index).toBe(1);
    expect(mismatches[0].fields).toContain('text');
    expect(mismatches[0].fields).toContain('option 1');
    // The numeric row is flagged for its Arabic stem only; a number carries no language.
    expect(mismatches[1].fields).toEqual(['text']);
  });

  it('flags an English reply to an Arabic page', () => {
    const mismatches = findLanguageMismatches(englishRows, 'ar');
    expect(mismatches).toHaveLength(1);
    expect(mismatches[0].fields).toContain('correctAnswer');
  });

  it('passes a reply in the source language, and leaves numeric fields alone', () => {
    expect(findLanguageMismatches(arabicRows, 'ar')).toEqual([]);
    expect(findLanguageMismatches(englishRows, 'en')).toEqual([]);
  });

  it('does not judge a page whose language could not be read', () => {
    expect(findLanguageMismatches(arabicRows, 'unknown')).toEqual([]);
  });

  it('does not flag a single loanword inside an otherwise correct field', () => {
    const rows = [{ text: 'ما معنى مصطلح Welfare في الدرس؟', options: ['الرفاهية', 'الإنتاج'], correctAnswer: 'الرفاهية' }];
    expect(findLanguageMismatches(rows, 'ar')).toEqual([]);
  });
});

describe('the directive and the examples follow the source language', () => {
  it('states the rule in English for an English page, with an English example that parses', () => {
    expect(languageDirective('en')).toContain('Write every question, every option and every answer in English');
    const parsed = parseTextProtocolQuestions(languageExamples('en'));
    expect(parsed.questions).toHaveLength(3);
    expect(parsed.questions.map(question => question.type)).toEqual(['mcq', 'tf', 'essay']);
    expect(parsed.byType).toEqual({ mcq: 1, tf: 1, essay: 1 });
  });

  it('states the rule in Arabic for an Arabic page, with an Arabic example that parses', () => {
    expect(languageDirective('ar')).toContain('اكتب كل سؤال وكل خيار وكل إجابة بالعربية');
    const parsed = parseTextProtocolQuestions(languageExamples('ar'));
    expect(parsed.questions.map(question => question.type)).toEqual(['mcq', 'tf', 'essay']);
  });
});
