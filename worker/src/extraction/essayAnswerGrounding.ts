/**
 * An essay answer the source does not support is fiction, and fiction in the key is worse than no
 * key: the player would grade a student against it instead of showing the needs-grading state. A
 * live sheet that printed «No model answer is printed for this question» came back with an invented
 * answer in parentheses, so this is a guard, not a nicety.
 */
export interface GroundedAnswer {
  answer: string;
  supported: boolean;
  missing: string[];
  /** True when the answer is shaped like an instruction rather than a quotation from the source. */
  instruction: boolean;
}

const STOPWORDS = new Set([
  'the', 'and', 'that', 'with', 'this', 'from', 'have', 'has', 'are', 'was', 'were', 'will', 'would', 'should',
  'which', 'when', 'what', 'their', 'there', 'then', 'than', 'them', 'they', 'into', 'also', 'about', 'because',
  'في', 'من', 'على', 'إلى', 'عن', 'أن', 'إن', 'التي', 'الذي', 'هذا', 'هذه', 'ذلك', 'تلك', 'كان', 'كانت', 'يكون',
  'مع', 'بين', 'حتى', 'كل', 'بعض', 'هو', 'هي', 'هم', 'كما', 'أو', 'ثم', 'لا', 'ما', 'قد', 'بعد', 'قبل', 'عند',
]);

function normalize(value: string): string {
  return String(value || '')
    .replace(/[إأآا]/g, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/[ىي]/g, 'ي')
    .replace(/[\u064B-\u0652]/g, '')
    .toLowerCase();
}

export function distinctiveTokens(text: string): string[] {
  const words = String(text || '').match(/[\u0621-\u064A]{3,}|[A-Za-z]{4,}/g) || [];
  return words.map(word => normalize(word)).filter(word => word.length >= 3 && !STOPWORDS.has(word));
}

/** The instruction shapes a model produces when it has no answer to quote. */
export function looksLikeInstruction(answer: string): boolean {
  const text = String(answer || '').trim();
  if (!text) return false;
  if (text.includes('—')) return true;
  if (/^\(.*\)$/s.test(text)) return true;
  return /answer should|should describe|should explain|يجب أن (?:تصف|تشرح|تذكر)|ينبغي أن (?:تصف|تشرح)/iu.test(text);
}

/**
 * The cheapest honest test for free text: the answer's distinctive tokens have to come from the
 * source. Sixty percent of them, so a paraphrase still passes, and one token when the answer is too
 * short to have more. An instruction-shaped answer is never supported.
 */
export function groundEssayAnswer(answer: string, sourceText: string): GroundedAnswer {
  const text = String(answer || '').trim();
  if (!text) return { answer: '', supported: true, missing: [], instruction: false };
  if (looksLikeInstruction(text)) return { answer: text, supported: false, missing: [], instruction: true };
  const source = new Set(distinctiveTokens(sourceText));
  const tokens = distinctiveTokens(text);
  if (!tokens.length) return { answer: text, supported: false, missing: [], instruction: false };
  const missing = tokens.filter(token => !source.has(token));
  const present = tokens.length - missing.length;
  const needed = tokens.length >= 3 ? Math.ceil(tokens.length * 0.6) : 1;
  return { answer: text, supported: present >= needed, missing: missing.slice(0, 8), instruction: false };
}
