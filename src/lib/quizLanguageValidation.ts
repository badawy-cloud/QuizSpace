import { GeneratedQuiz } from '../types';

const ARABIC_LETTER = /[\u0621-\u064A]/u;
// Latin terms inside Arabic text are normal science vocabulary (DNA, pH, rumen): only non-Latin
// foreign scripts are leakage worth stripping.
const FOREIGN_TEXT = /[\p{Script=Cyrillic}\p{Script=Han}\p{Script=Hangul}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]+/gu;

export function requiresArabicGeneration(topic: string): boolean {
  return ARABIC_LETTER.test(topic);
}

function contentFields(quiz: GeneratedQuiz): string[] {
  return [
    quiz.title,
    quiz.description,
    ...quiz.questions.flatMap((question) => [
      question.text,
      question.explanation || '',
      question.correctAnswer || '',
      ...(question.options || []),
    ]),
  ].filter((value): value is string => typeof value === 'string');
}

export function hasUnexpectedForeignLanguage(quiz: GeneratedQuiz): boolean {
  // Mixed Arabic + Latin terms is allowed. A field is foreign only when it carries no Arabic and
  // reads as a foreign sentence (3+ Latin words), or carries a non-Latin foreign script at all.
  // The old any-Latin-letter rule rejected good Arabic quizzes over one option like "10 meters".
  return contentFields(quiz).some((value) => {
    if (/[\p{Script=Cyrillic}\p{Script=Han}\p{Script=Hangul}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]/u.test(value)) return true;
    if (ARABIC_LETTER.test(value)) return false;
    const latinWords = value.match(/[A-Za-z]{2,}/g) || [];
    return latinWords.length >= 3;
  });
}

/** True when a field carries real letters/digits, not punctuation alone («.», «,.»). */
export function hasRealContent(value: unknown): boolean {
  return /[\p{L}\p{N}]/u.test(String(value ?? ''));
}

export function hasArabicContent(value: unknown): boolean {
  return ARABIC_LETTER.test(String(value ?? ''));
}

/**
 * An Arabic-topic quiz whose questions/description carry no Arabic at all:
 * the provider answered in another language. Stripping that language (the
 * old cleanArabicField behaviour) left punctuation-only questions in the
 * editor, so this must be rejected and retried, never sanitised into shape.
 */
export function lacksArabicContent(quiz: GeneratedQuiz): boolean {
  const fields = [
    quiz.description,
    ...quiz.questions.flatMap((question) => [
      question.text,
      question.correctAnswer || '',
      ...(question.options || []),
    ]),
  ].filter((value): value is string => typeof value === 'string' && value.trim());
  if (!fields.length) return true;
  const arabicFields = fields.filter(hasArabicContent).length;
  return arabicFields < Math.ceil(fields.length / 2);
}

function cleanArabicField(value: string): string {
  // Only strip foreign-script leakage from a field that actually contains
  // Arabic. A field with no Arabic is a wrong-language answer, not leakage;
  // stripping it would leave punctuation pretending to be a question.
  if (!hasArabicContent(value)) return value.trim();
  return value
    .replace(/，/gu, '،')
    .replace(FOREIGN_TEXT, ' ')
    .replace(/\s{2,}/gu, ' ')
    .replace(/\s+([،,.!?])/gu, '$1')
    .trim();
}

export function normalizeArabicGeneratedQuiz(quiz: GeneratedQuiz): GeneratedQuiz {
  return {
    ...quiz,
    title: cleanArabicField(quiz.title),
    description: cleanArabicField(quiz.description),
    questions: quiz.questions.map((question) => ({
      ...question,
      text: cleanArabicField(question.text),
      explanation: cleanArabicField(question.explanation || ''),
      correctAnswer: cleanArabicField(question.correctAnswer || ''),
      options: (question.options || []).map(cleanArabicField).filter(Boolean),
    })),
  };
}
