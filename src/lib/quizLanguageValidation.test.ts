import { describe, expect, it } from 'vitest';
import { GeneratedQuiz } from '../types';
import { hasRealContent, hasUnexpectedForeignLanguage, lacksArabicContent, normalizeArabicGeneratedQuiz, requiresArabicGeneration } from './quizLanguageValidation';

const arabicQuiz: GeneratedQuiz = {
  title: 'اختبار النظام الشمسي',
  description: 'ثلاثة أسئلة للمراجعة',
  questions: [{
    text: 'ما أكبر كوكب في النظام الشمسي؟',
    type: 'mcq',
    options: ['المريخ', 'المشتري'],
    correctIndex: 1,
    correctAnswer: '',
    explanation: 'المشتري أكبر كواكب النظام الشمسي.',
  }],
};

describe('Arabic quiz language validation', () => {
  it('requires Arabic-only content checks for an Arabic topic', () => {
    expect(requiresArabicGeneration('النظام الشمسي')).toBe(true);
    expect(requiresArabicGeneration('Solar system')).toBe(false);
  });

  it('removes foreign-script leakage from a generated explanation', () => {
    const leaked = {
      ...arabicQuiz,
      questions: [{ ...arabicQuiz.questions[0], explanation: 'تكوّن النظام الشمسي قبل 약 4.6 مليار سنة عبر proceso Contains مستمر.' }],
    };
    expect(hasUnexpectedForeignLanguage(leaked)).toBe(true);
    const normalized = normalizeArabicGeneratedQuiz(leaked);
    // Non-Latin leakage is stripped; Latin science terms inside Arabic are kept.
    expect(normalized.questions[0].explanation).toBe('تكوّن النظام الشمسي قبل 4.6 مليار سنة عبر proceso Contains مستمر.');
    expect(hasUnexpectedForeignLanguage(normalized)).toBe(false);
  });

  it('flags an English reply to an Arabic topic instead of stripping it to punctuation', () => {
    const english = {
      title: 'Digestive system',
      description: 'Questions about cattle digestion.',
      questions: [{
        text: 'What is the function of the rumen?',
        type: 'mcq' as const,
        options: ['Fermentation', 'Absorption'],
        correctIndex: 0,
        correctAnswer: 'Fermentation',
        explanation: 'Microbes ferment fibre.',
      }],
    };
    expect(lacksArabicContent(english)).toBe(true);
    expect(lacksArabicContent(arabicQuiz)).toBe(false);
    // The sanitiser no longer empties a wrong-language field.
    expect(normalizeArabicGeneratedQuiz(english).questions[0].text)
      .toBe('What is the function of the rumen?');
  });

  it('treats punctuation-only fields as no content', () => {
    expect(hasRealContent('.')).toBe(false);
    expect(hasRealContent(',.')).toBe(false);
    expect(hasRealContent('ما وظيفة الكرش؟')).toBe(true);
  });

  it('allows Latin terms and unit options inside an Arabic quiz', () => {
    const mixed = {
      ...arabicQuiz,
      questions: [{
        ...arabicQuiz.questions[0],
        text: 'ما وظيفة الكرش (rumen) في الأبقار؟',
        options: ['التخمير', '10 meters', 'DNA', 'الامتصاص'],
        explanation: 'تخمّر الميكروبات الألياف وينتج عنها VFA.',
      }],
    };
    expect(hasUnexpectedForeignLanguage(mixed)).toBe(false);
    expect(normalizeArabicGeneratedQuiz(mixed).questions[0].text).toContain('rumen');
  });

  it('keeps clean Arabic content unchanged', () => {
    const cleanArabic = {
      ...arabicQuiz,
      questions: [{ ...arabicQuiz.questions[0], explanation: 'تساعد الصور الفضائية على دراسة الكواكب.' }],
    };
    expect(normalizeArabicGeneratedQuiz(cleanArabic)).toEqual(cleanArabic);
  });
});
