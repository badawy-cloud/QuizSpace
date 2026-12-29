import type { AllowedQuestionType } from './types';

export function sourceFileBaseName(sourceFileName: string | null | undefined): string {
  const baseName = String(sourceFileName || '').split(/[\\/]/).pop() || '';
  return baseName
    .replace(/\.[a-z0-9]{1,8}$/i, '')
    .replace(/[._-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 100);
}

const TITLE_STOPWORDS = new Set([
  'the', 'a', 'an', 'of', 'and', 'or', 'to', 'in', 'on', 'at', 'by', 'for', 'from', 'with', 'as', 'is', 'are',
  'was', 'were', 'be', 'been', 'being', 'this', 'that', 'these', 'those', 'it', 'its', 'if', 'not', 'no', 'but',
  'so', 'which', 'while', 'when', 'where', 'who', 'whom', 'whose', 'what', 'how', 'why', 'then', 'than', 'also',
  'such', 'would', 'could', 'should', 'have', 'has', 'had', 'they', 'them', 'their', 'there', 'here', 'you',
  'your', 'we', 'our', 'he', 'she', 'his', 'her', 'one', 'two', 'all', 'any', 'some', 'more', 'most', 'very',
  'من', 'في', 'على', 'إلى', 'عن', 'أن', 'إن', 'هو', 'هي', 'هما', 'هم', 'هذا', 'هذه', 'ذلك', 'تلك', 'التي', 'الذي',
  'الذين', 'ثم', 'قد', 'كان', 'كانت', 'يكون', 'تكون', 'ما', 'لا', 'لم', 'لن', 'لكن', 'كل', 'بعض', 'غير', 'نفس',
  'بين', 'بعد', 'قبل', 'عند', 'لدى', 'حتى', 'أو', 'و', 'مع', 'كما', 'كذلك', 'أيضا', 'أيضًا', 'حيث', 'بل', 'إذا',
  'إذ', 'منذ', 'خلال', 'حول', 'ضمن', 'بينما', 'سوى', 'دون', 'فوق', 'تحت', 'لكي', 'كي', 'وهو', 'وهي', 'وهم',
]);

/**
 * Arabic glues its conjunction to the word, so «وهي» reads as content when it is a stopword with a
 * prefix. Test the word without the prefix; keep the surface form for the title itself.
 */
function isTitleStopword(word: string): boolean {
  if (TITLE_STOPWORDS.has(word)) return true;
  return /^و[\u0600-\u06FF]{2,}$/u.test(word) && TITLE_STOPWORDS.has(word.slice(1));
}

function titleWords(value: string): string[] {
  return (value.toLocaleLowerCase().match(/[\p{L}\p{N}]{3,}/gu) || [])
    // Arabic glues its conjunction to the word ("وبحيرة"), so the same word looks different in a
    // heading and in the body. Compare it without the prefix.
    .map(word => (/^و[\u0600-\u06FF]{3,}$/u.test(word) ? word.slice(1) : word))
    .filter(word => !isTitleStopword(word));
}

/** True when a line reads as a heading rather than a sentence, a list row or a block of capitals. */
function looksLikeHeading(line: string): boolean {
  if (line.length < 3 || line.length > 100) return false;
  // A heading does not end in a question mark. The ASCII '?' was missing from this class, which is why
  // p2's stem "Q3. Which hormone triggers ovulation in cattle?" scored as a heading and named the quiz.
  if (/[.؟!?;،]\s*$/u.test(line)) return false;
  if (/^\d{1,4}[.)\-:]/.test(line)) return false;
  if (/^(?:question|choose the correct|put true|answer the questions|answer key|مفتاح|اختر|ضع|أجب)/i.test(line)) return false;
  if (/^[A-H][.)\-:]/i.test(line)) return false;
  const words = line.split(/\s+/u).filter(Boolean);
  if (words.length < 2 || words.length > 14) return false;
  // A document that is mostly capitals is not a document whose first line is its title: a line of
  // shouted words names a corner of the material, not the whole of it.
  const letters = line.replace(/[^\p{L}]/gu, '');
  if (letters.length > 6) {
    const upper = line.replace(/[^A-Z]/g, '').length;
    const latin = line.replace(/[^A-Za-z]/g, '').length;
    if (latin > 6 && upper / latin > 0.7) return false;
  }
  return true;
}

/**
 * The quiz title, taken from the document as a whole.
 *
 * This used to be the first shortish line of the first twenty, which meant a fragment at the top of
 * the file named the whole quiz — "فيزياء طولية" for a file of general facts. A line only earns the
 * title now when the words it uses recur elsewhere in the document, which is what a real heading
 * does and what a fragment does not. When nothing recurs, the title says what the quiz covers
 * instead of naming one corner of it.
 */
export function deriveQuizTitle(sourceFileName: string | null | undefined, sourceText = ''): string {
  const lines = String(sourceText ?? '').split(/\r?\n/).map(line => line.trim()).filter(Boolean);
  // The last resort names the material, not the file: a Latin file name in front of an Arabic
  // student is worse than saying plainly that this is a quiz from the document.
  const coverageTitle = 'اختبار من محتوى الملف';
  if (!lines.length) return coverageTitle;
  const documentWords = new Set(titleWords(lines.join('\n')));
  let best: { line: string; score: number } | null = null;
  for (const line of lines.slice(0, 400)) {
    if (!looksLikeHeading(line)) continue;
    // A line of the paper is not its title. p2's .docx came back titled "(b) 240 days" from here: the
    // option line recurs ("days" appears in other options), so it scored as a heading and named the
    // whole quiz. The model's title was already guarded; the derived one was not.
    if (titleLooksLikeDocumentLine(line)) continue;
    const words = titleWords(line);
    if (words.length < 2) continue;
    const outside = new Set(titleWords(lines.filter(other => other !== line).join('\n')));
    const recurring = words.filter(word => outside.has(word) && documentWords.has(word)).length;
    const score = recurring / words.length;
    // Two words that run through the document are enough: a real heading shares its subject with the
    // body, while a fragment at the top of a file shares nothing with it.
    if (score >= 0.25 && recurring >= 2 && (!best || score > best.score)) {
      best = { line: line.replace(/\s+/g, ' ').trim(), score };
    }
  }
  return best ? best.line : coverageTitle;
}

/**
 * True when the words of a title actually occur in the source. A model asked for a title sometimes
 * names something else entirely — a large file of general facts came back titled «فيزياء طولية» — and
 * a title that shares almost nothing with its own document is a wrong claim about what it covers.
 */
export function titleIsSupportedBySource(title: unknown, sourceText: string): boolean {
  const words = titleWords(String(title ?? ''));
  if (!words.length) return false;
  const documentWords = new Set(titleWords(String(sourceText ?? '')));
  const supported = words.filter(word => documentWords.has(word)).length;
  // A majority, not just one word: «فيزياء طولية» matched one stray word in the document and passed.
  return supported * 2 > words.length;
}

/**
 * A title that is really one line of the paper: an option ("(b) 240 days"), a fragment of a question,
 * or a bare number with a unit. p2's .docx came back titled "(b) 240 days" on every run - the model
 * had picked an option line, and the title then looks broken in the quiz list.
 */
export function titleLooksLikeDocumentLine(title: unknown): boolean {
  const value = String(title ?? '').trim();
  if (!value) return false;
  // An option label at the front: "(b)", "b)", "أ)", "3.".
  if (/^[\(\[]?\s*(?:[a-dA-D]|[أ-ي]|\d{1,2})\s*[\)\.\-:]\s+/u.test(value)) return true;
  // A question label: "Q3.", "س3.", "Question 3", "السؤال الثالث".
  if (/^\s*(?:q|س|question|السؤال)\s*[\(\[]?\s*(?:\d{1,3}|[أ-ي]{1,12})\s*[\)\.\-:]?\s+/iu.test(value)) return true;
  // A bare value with no sentence in it: "240 days", "12%", "38.5 C".
  if (/^[\d\s.,%٪]+\s*\p{L}{0,6}$/u.test(value)) return true;
  return false;
}

/**
 * The title to keep: the model's when it is specific and describes this document, otherwise one
 * derived from the document itself.
 */
/**
 * The one place a title is allowed to be decided.
 *
 * Every path that can name a quiz - the model's answer, the client's post-run title call, the derived
 * fallback, and any path added later - goes through here before the title is stored or shown. The
 * system kept computing a title correctly and then losing it to a path that wrote its own: p2 was
 * titled "(b) 240 days" three times, once from the model, once from the client call and once from the
 * derived fallback, and each fix guarded the path instead of the value. A new path cannot bypass this
 * one because it does not get to write a title directly.
 */
/** A title compared against the paper: no label, no punctuation, no case. */
function titleForCompare(value: unknown): string {
  return String(value ?? '')
    .toLocaleLowerCase()
    // A label is stripped only when it is followed by its delimiter. The loose form ate the first
    // word of a real title: "ما هي وحدة قياس القوة" lost "ما" as if it were a question label.
    .replace(/^\s*(?:q|س|question|السؤال)\s*[\(\[]?\s*(?:\d{1,3}|[أ-ي]{1,12})\s*[\)\.\-:]\s*/iu, '')
    .replace(/^\s*[\(\[]?\s*(?:\d{1,3}|[a-d])\s*[\)\.\-:]\s*/iu, '')
    .replace(/[.?!؟:؛,،"'«»]/gu, '')
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * True when the candidate is one of the paper's own lines: a question stem, an option, a heading of a
 * section. Comparing against the document's lines is the direct rule - a teacher may well title a quiz
 * "هل تعرف الفيزياء؟", and that must survive, while the paper's own third question must not name the
 * paper whatever label it carries or however it is punctuated.
 */
export function titleIsALineOfThePaper(candidate: unknown, sourceText: string): boolean {
  const target = titleForCompare(candidate);
  if (!target) return false;
  for (const line of String(sourceText ?? '').split(/\r?\n/)) {
    if (titleForCompare(line) !== target) continue;
    // Only a question or an option is disqualified. A heading IS a line of the paper and is exactly
    // what a title should be, so matching one is not a reason to reject it.
    if (isQuestionOrOptionLine(line)) return true;
  }
  return false;
}

/** A line of the paper that asks something or offers a choice: never a title. */
function isQuestionOrOptionLine(line: string): boolean {
  const value = String(line || '').trim();
  if (!value) return false;
  if (/[?؟:]\s*$/u.test(value)) return true;
  if (/^[\(\[]?\s*(?:[a-dA-D]|[أ-ي]|\d{1,2})\s*[\)\.\-:]\s+/u.test(value)) return true;
  if (/^\s*(?:q|س|question|السؤال)\s*[\(\[]?\s*(?:\d{1,3}|[أ-ي]{1,12})/iu.test(value)) return true;
  return false;
}

export function finalizeQuizTitle(
  candidate: unknown,
  sourceFileName: string | null | undefined,
  sourceText: string,
): string {
  const clean = String(candidate ?? '').trim().replace(/\s+/g, ' ');
  if (clean && !isGenericQuizTitle(clean) && !titleLooksLikeDocumentLine(clean)
    && !titleIsALineOfThePaper(clean, sourceText)
    && titleIsSupportedBySource(clean, sourceText)) {
    return clean.slice(0, 120);
  }
  const derived = deriveQuizTitle(sourceFileName, sourceText);
  if (derived && !titleLooksLikeDocumentLine(derived) && !titleIsALineOfThePaper(derived, sourceText)) return derived;
  // Nothing the document offered can name it: say what it is rather than name a corner of it.
  return 'اختبار من محتوى الملف';
}

export function chooseQuizTitle(
  modelTitle: unknown,
  sourceFileName: string | null | undefined,
  sourceText: string,
): string {
  return finalizeQuizTitle(modelTitle, sourceFileName, sourceText);
}

export function isGenericQuizTitle(value: unknown): boolean {
  const normalized = String(value || '').trim().toLocaleLowerCase();
  return !normalized
    || normalized.startsWith('اختبار من محتوى')
    || ['extracted quiz', 'اختبار مستخرج', 'اختبار مستخرج من الملف'].includes(normalized);
}

// A solved sheet marks its answer inside the option text itself (a tick beside the correct choice).
// Those glyphs are layout, not content, so they must not decide whether an answer key resolves.
const SOLUTION_MARKER_CHARS = /[\u2713\u2714\u2611\u2705\u2717\u2718\u25CF\u25C9\u25CB\u25A0\u25A1\u2605\u2606\u2022\u00B7]/gu;
export function hasSolutionMarker(value: unknown): boolean {
  return /[\u2713\u2714\u2611\u2705\u2717\u2718\u25CF\u25C9\u25CB\u25A0\u25A1\u2605\u2606\u2022\u00B7]/u.test(String(value ?? ''));
}
export function stripSolutionMarkers(value: unknown): string {
  return String(value ?? '').replace(SOLUTION_MARKER_CHARS, ' ').replace(/\s+/g, ' ').trim();
}

export function normalizeAnswerText(value: unknown): string {
  return String(value ?? '')
    .normalize('NFKC')
    .replace(SOLUTION_MARKER_CHARS, ' ')
    // Folds layout and spelling noise (tick glyphs, diacritics, tatweel, alef and ya variants,
    // Arabic-Indic digits) but never a character that carries meaning: a decimal point or thousands
    // separator between digits stays, because "3.5" and "35" are different options and used to
    // collapse into the same string, so a correct answer of "35" resolved to "3.5".
    .replace(/[\u0660-\u0669]/g, digit => String(digit.charCodeAt(0) - 0x0660))
    .replace(/[\u06F0-\u06F9]/g, digit => String(digit.charCodeAt(0) - 0x06F0))
    .replace(/\u066B/g, '.')
    .replace(/[\u066C\u060C]/g, ',')
    .replace(/[\u064B-\u065F\u0670\u0640]/gu, '')
    .replace(/[\u0623\u0625\u0622\u0671]/g, '\u0627')
    .replace(/[\u0649\u06CC]/g, '\u064A')
    .replace(/(\d),(?=\d{3}(?!\d))/g, '$1')
    .replace(/[\u061B:!?\u061F"'`()[\]{}]|(?<!\d)[.,]|[.,](?!\d)/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toLocaleLowerCase();
}

export function normalizeTrueFalseOptions(questionText: string, options: string[]): string[] {
  const hasArabicQuestion = /[\u0600-\u06ff]/u.test(questionText);
  const hasArabicOptions = options.some(option => /[\u0600-\u06ff]/u.test(option));
  const hasLatinQuestion = /[A-Za-z]/.test(questionText);
  const hasLatinOptions = options.some(option => /[A-Za-z]/.test(option));
  if (hasLatinQuestion && hasArabicOptions) return ['True', 'False'];
  if (hasArabicQuestion && hasLatinOptions) return ['صح', 'خطأ'];
  return options;
}

function answerOptionMarkerIndex(answer: string): number {
  const value = normalizeAnswerText(answer).replace(/^[([{\s]*|[)\]}\s.,،:؛]+$/gu, '').trim();
  const markers: Record<string, number> = { a: 0, b: 1, c: 2, d: 3, 'أ': 0, 'ا': 0, 'ب': 1, 'ج': 2, 'د': 3 };
  const marker = markers[value] ?? -1;
  // Bare alef counts: an answer written as "ا" is option A, and leaving it out stopped those
  // answers being recognised at all once the normaliser started folding hamza.
  const hasExplicitLabel = /^[\[(]?[a-dأابجد][)\].:：-]?$/u.test(value);
  return hasExplicitLabel ? marker : -1;
}

// Compared in normalized form: normalizeAnswerText folds hamza (خطأ -> خطا), so the literals must be folded too.
const TF_TRUE_WORDS = new Set(['صح', 'صحيح', 'true', 'yes', 'نعم'].map(normalizeAnswerText));
const TF_FALSE_WORDS = new Set(['خطأ', 'خاطئ', 'false', 'no', 'لا'].map(normalizeAnswerText));

export function resolveCorrectIndex(raw: any, options: string[], type: 'mcq' | 'tf'): number {
  const answer = normalizeAnswerText(raw?.correctAnswer ?? raw?.correct_answer ?? raw?.answer ?? raw?.correctOption);
  if (answer) {
    const exactIndex = options.findIndex(option => normalizeAnswerText(option) === answer);
    if (exactIndex >= 0) return exactIndex;
    if (type === 'tf') {
      if (TF_TRUE_WORDS.has(answer)) return 0;
      if (TF_FALSE_WORDS.has(answer)) return 1;
    }
    const markerIndex = answerOptionMarkerIndex(answer);
    if (markerIndex >= 0 && markerIndex < options.length) return markerIndex;
  }
  const rawIndex = raw?.correctIndex;
  const suppliedIndex = typeof rawIndex === 'number'
    ? rawIndex
    : typeof rawIndex === 'string' && /^\s*\d+\s*$/.test(rawIndex) ? Number(rawIndex.trim()) : NaN;
  if (Number.isInteger(suppliedIndex) && suppliedIndex >= 0 && suppliedIndex < options.length) return suppliedIndex;
  // Accept a one-based index when the corresponding zero-based index is out of range.
  if (Number.isInteger(suppliedIndex) && suppliedIndex >= 1 && suppliedIndex <= options.length) return suppliedIndex - 1;
  return -1;
}

export function normalizeQuestions(value: unknown, allowedTypes: AllowedQuestionType[] = ['mcq', 'tf', 'essay']): any[] {
  const container: any = value && typeof value === 'object' ? value as any : null;
  const source = Array.isArray(value)
    ? value
    : Array.isArray(container?.questions)
      ? container.questions
      : Array.isArray(container?.items)
        ? container.items
        : Array.isArray(container?.data)
          ? container.data
          : Array.isArray(container?.quiz?.questions)
            ? container.quiz.questions
            : [];
  const seen = new Set<string>();
  const questions: any[] = [];
  for (const raw of source) {
    if (!raw || typeof raw !== 'object') continue;
    const text = String((raw as any).text ?? (raw as any).question ?? (raw as any).questionText ?? (raw as any).prompt ?? '').trim();
    if (!text) continue;
    // Text alone is not identity: a bank repeats a stem such as "Which of the following is correct?" with
    // different choices, and collapsing on the stem silently threw the later ones away.
    const optionsForKey = Array.isArray((raw as any).options ?? (raw as any).choices)
      ? ((raw as any).options ?? (raw as any).choices).map((option: unknown) => normalizeAnswerText(typeof option === 'object' && option !== null ? ((option as any).text ?? (option as any).label ?? '') : option)).join('|')
      : '';
    const key = `${text.replace(/\s+/g, ' ').toLowerCase()}\u0001${optionsForKey}`;
    if (seen.has(key)) continue;
    seen.add(key);
    // The row's shape is better evidence than its label: a missing or odd type is resolved from the
    // options it carries, so one odd row cannot cost the part its other questions.
    const type = inferQuestionType(raw) ?? 'mcq';
    if (!allowedTypes.includes(type)) continue;
    const rawOptions = (raw as any).options ?? (raw as any).choices ?? (raw as any).answers ?? (raw as any).choiceList;
    const parsedOptions = Array.isArray(rawOptions)
      ? rawOptions.map((option: unknown) => String(typeof option === 'object' && option !== null ? ((option as any).text ?? (option as any).label ?? '') : option ?? '').trim()).filter(Boolean)
      : [];
    const options = type === 'tf' ? normalizeTrueFalseOptions(text, parsedOptions) : parsedOptions;
    const correctIndex = type === 'essay' ? -1 : resolveCorrectIndex(raw, options, type);
    const suppliedAnswer = (raw as any).correctAnswer ?? (raw as any).correct_answer ?? (raw as any).answer ?? (raw as any).correctOption ?? '';
    // A model that answers with the index alone left the row with a key and a blank answer, and the
    // strict validator then dropped the whole question as one whose answer text does not match its
    // option - a lost question, not a blank one. The option at the resolved index is the answer, so the
    // record carries it here and nothing downstream has to derive it.
    const resolvedAnswer = correctIndex >= 0 && correctIndex < options.length ? options[correctIndex] : suppliedAnswer;
    questions.push({
      number: Number.isInteger(Number((raw as any).number)) && Number((raw as any).number) > 0 ? Number((raw as any).number) : questions.length + 1,
      text,
      type,
      options: type === 'essay' ? [] : options,
      correctIndex,
      correctAnswer: resolvedAnswer,
      explanation: (raw as any).explanation == null ? '' : String((raw as any).explanation),
      // Where the key came from and whether a person still has to look at it. The editor needs both
      // to tell "72 with every answer marked" from "72, three of them unchecked".
      ...((raw as any).answerSource ? { answerSource: (raw as any).answerSource } : {}),
      ...((raw as any).generatedBy ? { generatedBy: (raw as any).generatedBy } : {}),
      ...(typeof (raw as any).reviewRequired === 'boolean' ? { reviewRequired: (raw as any).reviewRequired } : {}),
    });
  }
  return questions;
}

/**
 * The type a row actually is, read from the row itself.
 *
 * A model that returns "type": "MCQ" or "multiple-choice" or nothing at all used to sink the whole
 * part: the strict validator rejected the payload, the part was retried, failed again, and a page of
 * the customer's paper came back empty. The row's shape is better evidence than its label - options
 * mean a multiple-choice question, a True/False pair means true-false, and a stem with no options is
 * an essay.
 */
export function inferQuestionType(raw: any): 'mcq' | 'tf' | 'essay' | null {
  if (!raw || typeof raw !== 'object') return null;
  const declared = String(raw.type ?? raw.questionType ?? raw.kind ?? '').toLowerCase().replace(/[\s_-]+/g, '');
  if (declared === 'tf' || declared === 'truefalse' || declared === 'trueorfalse' || declared === 'boolean') return 'tf';
  if (declared === 'essay' || declared === 'shortanswer' || declared === 'open' || declared === 'longanswer' || declared === 'descriptive') return 'essay';
  if (declared === 'mcq' || declared === 'multiplechoice' || declared === 'multiplechoicequestion' || declared === 'choice') return 'mcq';
  const options = raw.options ?? raw.choices ?? raw.answers ?? raw.choiceList;
  if (Array.isArray(options)) {
    const texts = options
      .map((option: unknown) => String(typeof option === 'object' && option !== null ? ((option as any).text ?? (option as any).label ?? '') : option ?? '').trim().toLowerCase())
      .filter(Boolean);
    if (texts.length === 2 && texts.every(text => text === 'true' || text === 'false' || text === 'صح' || text === 'خطأ' || text === 'صواب' || text === 'خطا')) return 'tf';
    if (texts.length >= 2) return 'mcq';
  }
  if (typeof raw.text === 'string' && raw.text.trim()) return 'essay';
  return null;
}

export function validateStrictQuizPayload(value: unknown, allowedTypes: AllowedQuestionType[] = ['mcq', 'tf', 'essay'], options: { allowQuestionAnswerRepair?: boolean } = {}): { valid: boolean; questions: any[]; errors: string[] } {
  const container = value && typeof value === 'object' ? value as any : null;
  const rawQuestions = Array.isArray(container?.questions) ? container.questions : null;
  const errors: string[] = [];
  if (!rawQuestions?.length) return { valid: false, questions: [], errors: ['questions must be a non-empty array'] };
  const required = ['number', 'text', 'type', 'options', 'correctIndex', 'correctAnswer', 'explanation'];
  for (let index = 0; index < rawQuestions.length; index += 1) {
    const q = rawQuestions[index];
    if (!q || typeof q !== 'object' || Array.isArray(q)) { errors.push(`question ${index + 1} is not an object`); continue; }
    for (const key of required) {
      // An essay has no options to index into, so a missing index is not a missing answer: the
      // normalizer supplies -1 and the row still carries its model answer in correctAnswer.
      const repairableAnswerField = options.allowQuestionAnswerRepair && (key === 'correctIndex' || key === 'correctAnswer');
      const repairableExplanation = options.allowQuestionAnswerRepair && key === 'explanation';
      if (!repairableAnswerField && !repairableExplanation && !Object.prototype.hasOwnProperty.call(q, key)) errors.push(`question ${index + 1} missing ${key}`);
    }
    if (!Number.isInteger(q.number) || q.number < 1) errors.push(`question ${index + 1} has invalid number`);
    if (typeof q.text !== 'string' || !q.text.trim()) errors.push(`question ${index + 1} has invalid text`);
    if (!allowedTypes.includes(q.type)) {
      // With repair on, the row's shape decides its type; only a row that resolves to nothing is an
      // error, and then it is that row, not the part.
      const inferred = options.allowQuestionAnswerRepair ? inferQuestionType(q) : null;
      if (!inferred || !allowedTypes.includes(inferred)) errors.push(`question ${index + 1} has invalid type`);
    }
    if (!Array.isArray(q.options) || q.options.some((option: unknown) => typeof option !== 'string')) errors.push(`question ${index + 1} has invalid options`);
    if (q.type === 'essay') {
      // A model that writes an essay row still often fills correctIndex with 0 or leaves its options
      // in place. That is a shape slip on one row, not a broken part: normalizeQuestions sets the
      // index to -1 and the options to [] for every essay, so with repair on the row is taken as it
      // stands. Without repair the strict contract still holds.
      if (Array.isArray(q.options) && q.options.length !== 0 && !options.allowQuestionAnswerRepair) errors.push(`question ${index + 1} essay options must be empty`);
      if (q.correctIndex !== -1 && !options.allowQuestionAnswerRepair) errors.push(`question ${index + 1} essay correctIndex must be -1`);
    } else if (!options.allowQuestionAnswerRepair) {
      if (!Array.isArray(q.options) || q.options.length < 2) errors.push(`question ${index + 1} needs at least two options`);
      if (!Number.isInteger(q.correctIndex) || q.correctIndex < 0 || q.correctIndex >= (Array.isArray(q.options) ? q.options.length : 0)) errors.push(`question ${index + 1} has invalid correctIndex`);
      if (typeof q.correctAnswer !== 'string' || normalizeAnswerText(q.correctAnswer) !== normalizeAnswerText(q.options?.[q.correctIndex])) errors.push(`question ${index + 1} correctAnswer does not match its option`);
    }
    // An explanation is optional in the product, and a solved sheet often has none to copy.
    // With answer repair on, a missing explanation must not invalidate the whole section.
    const explanationMissing = options.allowQuestionAnswerRepair && (q.explanation == null);
    if ((!options.allowQuestionAnswerRepair && typeof q.correctAnswer !== 'string') || (!explanationMissing && typeof q.explanation !== 'string')) errors.push(`question ${index + 1} has invalid answer/explanation`);
  }
  return { valid: errors.length === 0, questions: rawQuestions, errors };
}

export interface RepairedQuestionsResult {
  questions: any[];
  repairedCount: number;
  droppedTooFewOptions: number;
  /** Kept rows whose answer matched no option: the question stands, its answer is left open. */
  answerUnresolved: number;
  droppedUnresolvableAnswerKey: number;
}

export function repairGeneratedQuestionsDetailed(questions: any[]): RepairedQuestionsResult {
  let repairedCount = 0;
  let droppedTooFewOptions = 0;
  let answerUnresolved = 0;
  let droppedUnresolvableAnswerKey = 0;
  const kept = questions.flatMap((question) => {
    if (!question?.text) return [];
    if (question.type === 'essay') return [question];
    if (!Array.isArray(question.options) || question.options.length < 2) {
      droppedTooFewOptions += 1;
      return [];
    }
    const options = question.options.map((option: unknown) => String(option ?? ''));
    const markedOptions = options
      .map((option: string, index: number) => (hasSolutionMarker(option) ? index : -1))
      .filter((index: number) => index >= 0);
    const cleanedOptions = markedOptions.length ? options.map((option: string) => stripSolutionMarkers(option)) : options;
    question = { ...question, options: cleanedOptions };

    const answerValue = question.correctAnswer ?? question.correct_answer ?? question.answer ?? question.correctOption;
    const explicitIndex = Number.isInteger(question.correctIndex) ? question.correctIndex : -1;
    const optionLetterIndex = answerOptionMarkerIndex(String(answerValue ?? ''));
    const effectiveAnswerValue = optionLetterIndex >= 0 && optionLetterIndex < question.options.length
      ? question.options[optionLetterIndex]
      : answerValue;
    const answer = normalizeAnswerText(effectiveAnswerValue);
    let correctIndex = answer
      ? question.options.findIndex((option: unknown) => normalizeAnswerText(option) === answer)
      : -1;
    if (correctIndex < 0) correctIndex = resolveCorrectIndex({ ...question, correctAnswer: answerValue }, question.options, question.type === 'tf' ? 'tf' : 'mcq');
    // The row can arrive with the answer as an index and as text the options do not literally contain
    // (a scan read often does exactly that). The index was computed here and then ignored, so the row
    // was dropped as an unresolvable key even though its own index named a valid option.
    if ((!Number.isInteger(correctIndex) || correctIndex < 0 || correctIndex >= question.options.length)
      && Number.isInteger(explicitIndex) && explicitIndex >= 0 && explicitIndex < question.options.length) {
      correctIndex = explicitIndex;
    }
    if ((!Number.isInteger(correctIndex) || correctIndex < 0 || correctIndex >= question.options.length) && markedOptions.length === 1) {
      // The sheet marked exactly one option as correct, so that marker is the answer key.
      correctIndex = markedOptions[0];
    }
    if (!Number.isInteger(correctIndex) || correctIndex < 0 || correctIndex >= question.options.length) {
      // The key did not match any option. The question itself is readable, so it is kept with its answer
      // left open and the row flagged for review: a question he can answer himself is worth more than a
      // question deleted from his paper. Only an unreadable row (no text, too few options) is dropped.
      answerUnresolved += 1;
      return [{ ...question, correctIndex: null, correctAnswer: '', answerSource: 'none', reviewRequired: true }];
    }

    const correctAnswer = question.options[correctIndex];
    if (question.correctIndex !== correctIndex || question.correctAnswer !== correctAnswer) repairedCount += 1;
    return [{ ...question, correctIndex, correctAnswer }];
  });
  return { questions: kept, repairedCount, droppedTooFewOptions, answerUnresolved, droppedUnresolvableAnswerKey };
}

export function repairGeneratedQuestions(questions: any[]): any[] {
  return repairGeneratedQuestionsDetailed(questions).questions;
}

export function isCompleteGeneratedStem(text: unknown, type?: string): boolean {
  // Strip a leading enumeration ("1. ", "سؤال 2:") models sometimes add.
  const stem = String(text || '').trim().replace(/^(?:سؤال\s*)?\d+\s*[.):\-]\s*/, '');
  const words = stem.split(/\s+/).filter(Boolean);
  // NOTE: \b is ASCII-only in JS, so /^(اشرح|ناقش)\b/ NEVER matches Arabic
  // (Arabic letter + space is not a word boundary). That silently dropped
  // every Arabic essay task stem without ؟ ("اشرح دور الكلى...") while MCQ
  // (ends ؟) and TF (declarative branch) passed — essay-only/pairs/auto
  // returned 0 in production while the English direct test passed
  // (2026-12-29). Arabic starters need a whitespace/punctuation lookahead.
  if (words.length < 3 && !/^(?:explain|describe|discuss)\b/i.test(stem)
    && !/^(?:اشرح|صف|ناقش)(?=\s|$)/.test(stem)) return false;
  // A generated stem must read as a whole question/task, never a lecture
  // fragment such as "Production in economy refers to" or "into outputs".
  if (/[?؟]$/.test(stem) || /_{2,}|\.{3}|…/.test(stem)) return true;
  // A true/false stem is naturally a declarative statement, not a question:
  // requiring '?' dropped every valid TF row and sent generation into
  // correction/split retries until it stalled. Accept a complete statement,
  // still rejecting lecture fragments ending in a dangling connector.
  if (type === 'tf' && words.length >= 4
    && !/\b(?:to|of|in|on|at|for|with|from|by|and|or|the|a|an|is|are|was|were|refers|into)$/i.test(stem.replace(/[.!؟?]+$/, ''))
    && !/(?:^|\s)(?:إلى|في|من|على|عن|مع|و|أو|هو|هي)$/.test(stem.replace(/[.!؟?]+$/, ''))) return true;
  if (/:$/.test(stem) && words.length >= 4) return true;
  // Arabic essay tasks often arrive as a full instruction without ؟ and
  // without a listed starter ("دور الكلى في تنظيم ضغط الدم مع التفسير").
  // Dropping them forced correction rounds that killed the stream; a
  // complete multi-word essay instruction is a task, not a fragment.
  if (type === 'essay' && words.length >= 5
    && !/(?:^|\s)(?:إلى|في|من|على|عن|مع|و|أو|هو|هي|أن|إن|داخل|بين|عند|لدى|نحو|حول|تحت|فوق|بعد|قبل|حتى|لأن|إذا|عندما)$/.test(stem.replace(/[.!؟?]+$/, ''))) return true;
  return /^(which|what|why|how|when|where|who|explain|describe|discuss|define|compare|list|state|identify|calculate|choose|select|true or false)\b/i.test(stem)
    || /^(?:ما|ماذا|لماذا|كيف|متى|أين|من|اشرح|صف|ناقش|عرّف|قارن|اذكر|حدد|احسب|اختر|وضّح|وضح|بيّن|بين|علّل|علل|فسّر|فسر|لخّص|لخص|اكتب|تحدث|تناول|أعد|عدد|صنّف|صنف)(?=\s|$|[؟?.:،])/.test(stem);
}

export function validateGeneratedQuestions(questions: any[]): any[] {
  return questions.filter((question) => {
    if (!isCompleteGeneratedStem(question?.text, question?.type)) return false;
    if (question.type === 'essay') return true;
    if (!Array.isArray(question.options) || question.options.length < 2) return false;
    if (!Number.isInteger(question.correctIndex) || question.correctIndex < 0 || question.correctIndex >= question.options.length) return false;
    const answer = normalizeAnswerText(question.correctAnswer);
    const expected = normalizeAnswerText(question.options[question.correctIndex]);
    return Boolean(answer && expected && answer === expected);
  });
}

export function questionFingerprint(question: any): string {
  const raw = [question?.text, ...(Array.isArray(question?.options) ? question.options : [])]
    .map(value => String(value || '').normalize('NFKC').replace(/\s+/g, ' ').trim().toLocaleLowerCase())
    .join('|');
  let hash = 2166136261;
  for (let index = 0; index < raw.length; index += 1) hash = Math.imul(hash ^ raw.charCodeAt(index), 16777619);
  return (hash >>> 0).toString(16).padStart(8, '0');
}

export function applyRequestedQuestionCount(
  questions: any[],
  extractionMode: 'literal' | 'generate',
  requestedCount: number | null | undefined,
): any[] {
  // The member's requested count is exact for generation: 5 means 5.
  // Extraction keeps every question in the file regardless of any UI count.
  if (extractionMode !== 'generate' || !requestedCount || requestedCount < 1) return questions;
  return questions.slice(0, Math.floor(requestedCount));
}
