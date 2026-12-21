/**
 * A question that is not in the document must not be saved, whatever model answered.
 *
 * The grounding filter next door only checks what a question *asserts* (numbers, units, named
 * entities), so a row made entirely of ordinary words passes it. That is how a weak fallback model
 * turned a veterinary exam into questions about reading, and copied the prompt's own worked examples
 * back out as if they were source questions. This filter asks the blunter question: are the words of
 * this stem the document's words?
 *
 * Arabic morphology makes an exact word match too strict, so a stem word counts as supported when its
 * first few letters match the first few letters of a source word (the article `ال` is stripped first).
 * A stem that shares almost nothing with the source is a row the model wrote from its own head.
 */
import { normalizeGroundingText } from '../transcriptionGrounding';
import { isPlaceholderText } from '../transcriptionLanguage';

/** Function words carry no subject matter, so they neither support nor condemn a stem. */
const STOPWORDS = new Set([
  'من', 'في', 'علي', 'على', 'الي', 'الى', 'إلى', 'عن', 'مع', 'هو', 'هي', 'هل', 'ما', 'ماذا', 'اي', 'أي',
  'التي', 'الذي', 'الذين', 'هذا', 'هذه', 'ذلك', 'تلك', 'كان', 'كانت', 'يكون', 'تكون', 'كل', 'بعض', 'بين',
  'بعد', 'قبل', 'عند', 'حتي', 'حتى', 'او', 'أو', 'ثم', 'لا', 'لم', 'لن', 'قد', 'كما', 'ايضا', 'أيضا',
  'فقط', 'حسب', 'وفق', 'اليه', 'إليه', 'عليه', 'لها', 'له', 'لهم', 'فيه', 'فيها', 'منها', 'منه', 'انه',
  'أنه', 'انها', 'أنها', 'اذا', 'إذا', 'كيف', 'لماذا', 'متي', 'متى', 'اين', 'أين', 'كم', 'عدد', 'جميع',
  'صح', 'خطأ', 'صواب', 'خطا', 'true', 'false', 'the', 'and', 'of', 'to', 'is', 'are', 'was', 'were',
  'which', 'what', 'how', 'why', 'does', 'do', 'did', 'in', 'on', 'for', 'with', 'that', 'this', 'these',
  'those', 'following', 'correct', 'answer', 'question', 'from', 'by', 'as', 'at', 'it', 'its', 'be',
]);

/** Letters kept from a word before comparing: enough for an Arabic root, short enough to survive a suffix. */
const PREFIX = 4;

function stripArticle(word: string): string {
  return word.startsWith('ال') && word.length > 4 ? word.slice(2) : word;
}

function contentWords(value: unknown): string[] {
  const words = normalizeGroundingText(value)
    .split(/[^\p{L}\p{N}]+/u)
    .map(word => word.trim())
    .filter(word => word.length >= 3)
    .map(stripArticle)
    .filter(word => !STOPWORDS.has(word));
  return [...new Set(words)];
}

function prefixKey(word: string): string {
  return word.slice(0, Math.min(PREFIX, word.length));
}

export interface StemTraceabilityDrop {
  index: number;
  question: string;
  /** Share of the stem's content words that the source does not contain. */
  unsupportedShare: number;
  /** Why it was dropped: it shares almost nothing with the document, or it repeats a prompt example. */
  reason: 'not-in-source' | 'prompt-example' | 'prompt-placeholder' | 'option-not-in-source' | 'arithmetic-not-in-source';
  missing: string[];
}

/** Below this share of supported content words a stem is treated as written from the model's head. */
const MIN_SUPPORTED_SHARE = 0.5;

/**
 * Keep the stems the document can support.
 *
 * `exampleText` is the format example the prompt itself carried: a model that copies its own
 * instructions back out produces rows that are in no document, and those are dropped by name rather
 * than by score, because a copied example can share most of its words with a real source sentence.
 */
export interface UntraceableOptions {
  /** The prompt's own format example, so a copy of it can be dropped by name. */
  exampleText?: string;
  /**
   * Strict for a fallback model, lighter for the primary composer: a weak model invents, a strong one
   * paraphrases, and the same threshold would either wave junk through or delete good questions.
   */
  strict?: boolean;
  /**
   * Literal extraction only: every option has to appear in the document as a phrase. A copied option
   * is a phrase; an invented one only shares words with the document ("الهرمون الثالث" passes a
   * vocabulary test because "الهرمون" is everywhere in the paper, and it is still invented).
   */
  requireOptionPhrases?: boolean;
  /**
   * A scanned file: its text is a model's reading of an image, not the document's own words, so a stem
   * that shares most of its words with that reading is kept and marked for review instead of dropped.
   * A row that shares almost nothing with it is still not a question about this document.
   */
  soft?: boolean;
}

/** The document's words in order, so a phrase can be looked for as a run rather than as a bag. */
function tokenRun(value: unknown): string[] {
  return normalizeGroundingText(value)
    .split(/[^\p{L}\p{N}]+/u)
    .map(word => word.trim())
    .filter(Boolean)
    .map(stripArticle);
}

/** Whether `phrase` appears in the document as a contiguous run of words. */
function phraseInRun(run: string[], phrase: unknown): boolean {
  const wanted = tokenRun(phrase);
  if (!wanted.length) return true;
  const key = (word: string) => prefixKey(word);
  for (let start = 0; start + wanted.length <= run.length; start += 1) {
    let matched = true;
    for (let offset = 0; offset < wanted.length; offset += 1) {
      if (key(run[start + offset]) !== key(wanted[offset])) { matched = false; break; }
    }
    if (matched) return true;
  }
  return false;
}

export function filterUntraceableStems<T extends Record<string, any>>(
  questions: T[],
  transcript: string,
  options: UntraceableOptions = {},
): { questions: T[]; dropped: StemTraceabilityDrop[]; flagged: StemTraceabilityDrop[]; unsupportedAnswers: Array<{ index: number; answer: string }> } {
  const exampleText = options.exampleText || '';
  const minSupported = options.strict === false ? 0.35 : MIN_SUPPORTED_SHARE;
  const sourcePrefixes = new Set(contentWords(transcript).map(prefixKey));
  const sourceRun = tokenRun(transcript);
  const exampleStems = contentWords(exampleText);
  const examplePrefixes = new Set(exampleStems.map(prefixKey));
  const kept: T[] = [];
  const dropped: StemTraceabilityDrop[] = [];
  const unsupportedAnswers: Array<{ index: number; answer: string }> = [];
  const flagged: StemTraceabilityDrop[] = [];
  // Below this share of supported words a row is not about this document at all, scanned or not.
  const ABSENT_SHARE = 0.2;
  questions.forEach((question, index) => {
    // A placeholder that survived into the output is proof the row was copied from the prompt.
    const fields = [question?.text, question?.correctAnswer, ...(Array.isArray(question?.options) ? question.options : [])];
    if (fields.some(field => isPlaceholderText(field))) {
      dropped.push({
        index: index + 1,
        question: String(question?.text ?? '').slice(0, 140),
        unsupportedShare: 1,
        reason: 'prompt-placeholder',
        missing: [],
      });
      return;
    }
    const words = contentWords(question?.text);
    if (!words.length) {
      kept.push(question);
      return;
    }
    const missing = words.filter(word => !sourcePrefixes.has(prefixKey(word)));
    const supportedShare = (words.length - missing.length) / words.length;
    // A copied example is caught by name even when most of its words are ordinary: the whole stem is
    // compared with the example's own words, not with the document.
    if (examplePrefixes.size) {
      const inExample = words.filter(word => examplePrefixes.has(prefixKey(word))).length / words.length;
      if (inExample >= 0.8 && missing.length > 0) {
        dropped.push({
          index: index + 1,
          question: String(question?.text ?? '').slice(0, 140),
          unsupportedShare: Number((1 - supportedShare).toFixed(2)),
          reason: 'prompt-example',
          missing: missing.slice(0, 6),
        });
        return;
      }
    }
    // A stem that carries an arithmetic expression the document does not contain is not from the
    // document, whatever else it borrows: «ما هي الإجابة الصحيحة للمسألة 2 + 2؟» reuses the paper's
    // own words for "the correct answer" and still came out of a page of dr. Mona's scan.
    const arithmetic = String(question?.text ?? '').match(/\d+\s*[+\-×x÷*/]\s*\d+/g) || [];
    if (arithmetic.length) {
      const normalizedTranscript = String(transcript || '').replace(/\s+/g, ' ');
      const absent = arithmetic.filter(expression => !normalizedTranscript.includes(expression.replace(/\s+/g, ' ')));
      if (absent.length) {
        dropped.push({
          index: index + 1,
          question: String(question?.text ?? '').slice(0, 140),
          unsupportedShare: 1,
          reason: 'arithmetic-not-in-source',
          missing: absent.slice(0, 3),
        });
        return;
      }
    }
    if (supportedShare < minSupported) {
      const record: StemTraceabilityDrop = {
        index: index + 1,
        question: String(question?.text ?? '').slice(0, 140),
        unsupportedShare: Number((1 - supportedShare).toFixed(2)),
        reason: 'not-in-source',
        missing: missing.slice(0, 6),
      };
      if (options.soft && supportedShare >= ABSENT_SHARE) {
        // A scanned reading is imperfect; the question may still be the document's. Keep it, mark it.
        flagged.push(record);
        kept.push(question);
        return;
      }
      dropped.push(record);
      return;
    }
    // A weak model can copy the stem and invent the options, so the options are checked too: an
    // option that is in no source and in the prompt's example is a copied example, not a distractor.
    const optionTexts = Array.isArray(question?.options) ? question.options.map(option => String(option ?? '')) : [];
    if (examplePrefixes.size) {
      const copiedOption = optionTexts.find(option => {
        const optionWords = contentWords(option);
        if (!optionWords.length) return false;
        const fromExample = optionWords.filter(word => examplePrefixes.has(prefixKey(word))).length / optionWords.length;
        const fromSource = optionWords.filter(word => sourcePrefixes.has(prefixKey(word))).length / optionWords.length;
        return fromExample >= 0.8 && fromSource < 0.5;
      });
      if (copiedOption) {
        dropped.push({
          index: index + 1,
          question: String(question?.text ?? '').slice(0, 140),
          unsupportedShare: 1,
          reason: 'prompt-example',
          missing: [copiedOption.slice(0, 40)],
        });
        return;
      }
    }
    if (options.requireOptionPhrases) {
      const invented = optionTexts.find(option => String(option).trim() && !phraseInRun(sourceRun, option));
      if (invented && options.soft) {
        flagged.push({
          index: index + 1,
          question: String(question?.text ?? '').slice(0, 140),
          unsupportedShare: 1,
          reason: 'option-not-in-source',
          missing: [String(invented).slice(0, 40)],
        });
      } else if (invented) {
        dropped.push({
          index: index + 1,
          question: String(question?.text ?? '').slice(0, 140),
          unsupportedShare: 1,
          reason: 'option-not-in-source',
          missing: [String(invented).slice(0, 40)],
        });
        return;
      }
    }
    // The answer is a claim about the document. When the document cannot support it, the row is kept
    // with no answer and flagged for review instead of being graded against a guess.
    const answer = String(question?.correctAnswer ?? '').trim();
    const answerWords = contentWords(answer);
    if (answerWords.length) {
      const supported = answerWords.filter(word => sourcePrefixes.has(prefixKey(word))).length / answerWords.length;
      if (supported < minSupported) unsupportedAnswers.push({ index: index + 1, answer: answer.slice(0, 80) });
    }
    kept.push(question);
  });
  return { questions: kept, dropped, flagged, unsupportedAnswers };
}
