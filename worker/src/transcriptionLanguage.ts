/**
 * The output has to be in the language of the file it came from: an English sheet yields an English
 * quiz, an Arabic one an Arabic quiz, and nothing is translated. Translation is a different claim
 * about the source, so a reply that comes back in another language is a defect to report, never a
 * result to ship quietly.
 *
 * Two things enforce it: the composer is told the rule in the source's own language, with examples
 * in that language (an Arabic-only prompt with an Arabic example is what taught the model to answer
 * an English sheet in Arabic), and the reply is checked by script before it is accepted.
 */

export type OutputLanguage = 'ar' | 'en' | 'unknown';

const ARABIC_LETTERS = /[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]/gu;
const LATIN_LETTERS = /[A-Za-z]/gu;

/** Below this many letters a field carries no language signal: a number, a date, a symbol. */
const MIN_LETTERS = 4;
/** A field is in one language when that script holds at least this share of its letters. */
const DOMINANCE = 0.8;

export function letterCounts(text: string): { arabic: number; latin: number } {
  const value = String(text ?? '');
  return {
    arabic: (value.match(ARABIC_LETTERS) || []).length,
    latin: (value.match(LATIN_LETTERS) || []).length,
  };
}

/**
 * The language a document is written in. `unknown` when it carries too few letters to tell, which
 * keeps a page of numbers and symbols from being labelled either way.
 */
export function detectOutputLanguage(text: string): OutputLanguage {
  const { arabic, latin } = letterCounts(text);
  const total = arabic + latin;
  if (total < 8) return 'unknown';
  if (arabic >= latin * 1.25) return 'ar';
  if (latin >= arabic * 1.25) return 'en';
  return 'unknown';
}

export type FieldScript = 'ar' | 'en' | 'mixed' | 'none';

/** Which script a single field is written in. */
export function fieldScript(text: string): FieldScript {
  const { arabic, latin } = letterCounts(text);
  const total = arabic + latin;
  if (total < MIN_LETTERS) return 'none';
  if (arabic / total >= DOMINANCE) return 'ar';
  if (latin / total >= DOMINANCE) return 'en';
  return 'mixed';
}

export interface LanguageMismatch {
  index: number;
  fields: string[];
  /** What was found, for the report: the field and the script it came back in. */
  detail: Array<{ field: string; script: FieldScript }>;
}

/**
 * Rows whose text is written in a different language from the source.
 *
 * A row is flagged, not dropped and not rewritten: the words are still the model's answer to the
 * source, and a person can see it is in the wrong language. Replacing them with a translation would
 * be inventing a second version of the source.
 */
export function findLanguageMismatches<T extends Record<string, any>>(
  questions: T[],
  expected: OutputLanguage,
): LanguageMismatch[] {
  if (expected === 'unknown') return [];
  const wrong = (text: string): boolean => {
    const script = fieldScript(text);
    if (script === 'none') return false;
    if (script === 'mixed') {
      // A field that mixes both scripts is wrong when the foreign one holds the majority.
      const { arabic, latin } = letterCounts(text);
      return expected === 'ar' ? latin > arabic : arabic > latin;
    }
    return expected === 'ar' ? script === 'en' : script === 'ar';
  };
  const mismatches: LanguageMismatch[] = [];
  questions.forEach((question, index) => {
    const fields: Array<{ field: string; value: unknown }> = [
      { field: 'text', value: question?.text },
      { field: 'correctAnswer', value: question?.correctAnswer },
      ...(Array.isArray(question?.options) ? question.options.map((option: unknown, position: number) => ({ field: `option ${position + 1}`, value: option })) : []),
    ];
    const detail = fields
      .filter(({ value }) => wrong(String(value ?? '')))
      .map(({ field, value }) => ({ field, script: fieldScript(String(value ?? '')) }));
    if (detail.length) {
      mismatches.push({ index: index + 1, fields: detail.map(entry => entry.field), detail });
    }
  });
  return mismatches;
}

/** The rule, stated in the language the answer has to be written in. */
export function languageDirective(expected: OutputLanguage): string {
  if (expected === 'en') {
    return 'The document you are reading is written in English. Write every question, every option and every answer in English, exactly as the source is. Do not translate anything into Arabic or any other language, and do not write a single word in another script unless it appears in the source itself.';
  }
  if (expected === 'ar') {
    return 'الملف الذي تقرأه مكتوب بالعربية. اكتب كل سؤال وكل خيار وكل إجابة بالعربية كما هي في المصدر. لا تترجم شيئًا إلى الإنجليزية أو أي لغة أخرى، ولا تكتب أي كلمة بحرف لاتيني إلا إذا كانت في المصدر نفسه.';
  }
  return 'اكتب كل شيء بلغة المصدر كما هي، ولا تترجم شيئًا إلى لغة أخرى.';
}

/**
 * The format example, in the same language as the answer.
 *
 * Every word of an example written in the real output syntax is a question a weak model will copy
 * back out as if it had read it in the document, and nothing downstream could tell the difference.
 * So the examples carry unmistakable placeholders instead of content: they show the shape and nothing
 * else. `PLACEHOLDER_MARKERS` is what the extraction path rejects output on.
 */
export const PLACEHOLDER_MARKERS = ['⟨', '⟩', 'EXAMPLE-'];

export function isPlaceholderText(value: unknown): boolean {
  const text = String(value ?? '');
  return PLACEHOLDER_MARKERS.some(marker => text.includes(marker));
}

export function languageExamples(expected: OutputLanguage): string {
  if (expected === 'en') {
    return `*[mcq] ⟨EXAMPLE-STEM⟩
+⟨EXAMPLE-OPTION-1⟩
+⟨EXAMPLE-OPTION-2⟩=
+⟨EXAMPLE-OPTION-3⟩
+⟨EXAMPLE-OPTION-4⟩

*[tf] ⟨EXAMPLE-STATEMENT⟩
+True=
+False

*[essay] ⟨EXAMPLE-ESSAY-QUESTION⟩`;
  }
  return `*[mcq] ⟨مثال-نص-السؤال⟩
+⟨مثال-الخيار-1⟩
+⟨مثال-الخيار-2⟩=
+⟨مثال-الخيار-3⟩
+⟨مثال-الخيار-4⟩

*[tf] ⟨مثال-العبارة⟩
+صح=
+خطأ

*[essay] ⟨مثال-سؤال-مقالي⟩`;
}

/**
 * The format example for a document that already IS a question paper.
 *
 * The composing prompt carries three worked examples and the literal prompt carried none, which is
 * the difference the providers noticed: asked for the plain-text protocol in words alone, the
 * reasoning models answered in prose and were rejected as invalid JSON. The content here is
 * deliberately about nothing in any real exam, so a copy of it is easy to spot.
 */
export function literalExamples(expected: OutputLanguage): string {
  if (expected === 'en') {
    return `*[mcq] ⟨EXAMPLE-STEM⟩
+⟨EXAMPLE-OPTION-1⟩
+⟨EXAMPLE-OPTION-2⟩= ✓
+⟨EXAMPLE-OPTION-3⟩

*[tf] ⟨EXAMPLE-STATEMENT⟩
+True= ✓
+False

*[essay] ⟨EXAMPLE-ESSAY-QUESTION⟩`;
  }
  return `*[mcq] ⟨مثال-نص-السؤال⟩
+⟨مثال-الخيار-1⟩
+⟨مثال-الخيار-2⟩= ✓
+⟨مثال-الخيار-3⟩

*[tf] ⟨مثال-العبارة⟩
+صح= ✓
+خطأ

*[essay] ⟨مثال-سؤال-مقالي⟩`;
}

/** The closing line, so the rule is the last thing read as well as the first. */
export function languageClosing(expected: OutputLanguage): string {
  if (expected === 'en') return 'Write everything in the language of the source.';
  return 'اكتب بلغة المصدر.';
}
