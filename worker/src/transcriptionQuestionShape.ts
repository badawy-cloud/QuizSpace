/**
 * Is this row a question, or a sentence that was never turned into one?
 *
 * The composer is told in the prompt that every row must be a question, and it still returns the odd
 * statement ("السد العالي يقع جنوب أسوان."), which reaches the editor as a question card nobody can
 * answer. The rule here is deliberately narrow: a row is called a statement only when it ends in a
 * full stop and carries no question form at all. An exam question is often an imperative ("اشرح…",
 * "Explain…") and a stem often ends in a colon ("Depreciation is defined as:"), so neither of those
 * is a statement, and a false accusation would be worse than a missed one.
 */

import type { OutputLanguage } from './transcriptionLanguage';

/** Words that open a question or an exam instruction, in either language. */
const AR_QUESTION_START = /^(?:هل|ماذا|لماذا|لم|كيف|كم|متى|أين|أي|بأي|في\s+أي|عند\s+أي|من\s|ما\s|اذكر|عدّد|عدد|عرّف|اشرح|وضّح|وضح|قارن|ناقش|علّل|علل|احسب|بيّن|بين|صنّف|صنف|اكتب|أكمل|اكتب|اختر|أجب|ضع|رتب|أكّد|انفِ|اذكر|سمِّ|اذكر)(?:\s|$)/u;
const EN_QUESTION_START = /^(?:what|which|who|whom|whose|when|where|why|how|is|are|was|were|do|does|did|can|could|will|would|should|shall|has|have|had|explain|describe|define|compare|discuss|list|state|give|mention|calculate|name|identify|outline|choose|select|write|complete|define|why|according|based)(?:\s|$)/iu;

const ENDS_WITH_STOP = /[.۔]\s*$/u;
const HAS_QUESTION_MARK = /[?؟]/u;

/** True when the row reads as a declarative sentence rather than a question. */
export function looksLikeStatement(text: string, language: OutputLanguage = 'unknown'): boolean {
  const value = String(text ?? '').trim();
  if (!value) return false;
  if (HAS_QUESTION_MARK.test(value)) return false;
  if (!ENDS_WITH_STOP.test(value)) return false;
  if (AR_QUESTION_START.test(value)) return false;
  if (EN_QUESTION_START.test(value)) return false;
  void language;
  return true;
}

export interface StatementRow {
  index: number;
  text: string;
}

/** The rows that read as statements, so they can be flagged instead of shipped as questions. */
export function findStatementRows<T extends Record<string, any>>(
  questions: T[],
  language: OutputLanguage = 'unknown',
): StatementRow[] {
  const rows: StatementRow[] = [];
  questions.forEach((question, index) => {
    if (looksLikeStatement(question?.text, language)) {
      rows.push({ index: index + 1, text: String(question?.text ?? '').slice(0, 200) });
    }
  });
  return rows;
}
