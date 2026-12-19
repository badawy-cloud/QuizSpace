/**
 * A row that is not a question and carries no answer is a description of the document, not a
 * question from it. A live extraction put the topic line in as row 1. This keeps every row that has
 * choices, an answer, or a type that says it is a question, and drops a bare sentence that is not
 * shaped as a question.
 */
const INTERROGATIVE_START = /^(?:ما|ماذا|متى|كيف|كم|هل|أين|اين|لماذا|أي|اي|من|إلى|الى|عند|حسب|اشرح|اشرحي|اذكر|اذكري|علل|وضح|وضحي|قارن|قارني|عدد|عدّد|اكتب|صف|عرف|بيّن|بين|دلل|احسب|أوجد|اوجد|استنتج|حلل|ناقش|عرّف|عبّر|what|which|when|where|who|why|how|is|are|do|does|did|can|explain|describe|define|list|compare|discuss|calculate|state|give|mention|write|name)\b/iu;

export function isQuestionRow(row: { text?: unknown; options?: unknown; correctAnswer?: unknown; explanation?: unknown; type?: unknown; correctIndex?: unknown }): boolean {
  const options = Array.isArray(row?.options) ? row.options.filter(option => String(option ?? '').trim().length > 0) : [];
  if (options.length >= 2) return true;
  const text = String(row?.text ?? '').trim();
  if (!text) return false;
  // An essay or a true/false row carries its type, and that type is the fact that says it is a
  // question. Two essay rows of a live bank were dropped here because their model answer had been
  // correctly removed as unsupported, which left a stem with no options and no answer.
  const type = String(row?.type ?? '').trim();
  if ((type === 'essay' || type === 'tf') && text.length >= 8) return true;
  if (String(row?.correctAnswer ?? '').trim() || String(row?.explanation ?? '').trim()) return true;
  if (/[?؟]/u.test(text)) return true;
  return INTERROGATIVE_START.test(text);
}
