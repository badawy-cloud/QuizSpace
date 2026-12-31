import { repairLeadingDashNumbering } from './extraction/questionPaperAnalyser';
import { extractText as extractPdfText } from 'unpdf';
import { getDocument } from 'unpdf/pdfjs';
import { generateWithProviderChain } from './providerChain';
import { FsmQuestionParser } from './fsmQuestionParser';
import {
  assessDirectExtraction,
  mergeEvidenceAnswers,
  normalizeQuestionsWithModel,
  normalizedIsBetter,
  normalizationEnabled,
  type EvidenceLine,
} from './extraction/canonicalNormalize';
import { pdfItemsToText, isUnreadableTextLayer, isReversedArabicLine, reverseVisualLine } from './pdfTextLines';
import { personalFileGatewayUnavailableError, personalMuseFileMode } from './personalFileGate';

export interface DocumentExtractionEnv {
  INCEPTION_API_KEY?: string;
  XKIRO_API_KEY?: string;
  EXTRACTION_NORMALIZE?: string;
  COSMO_GATEWAY_URL?: string;
  COSMO_GATEWAY?: { fetch: (input: RequestInfo | URL, init?: RequestInit) => Promise<Response> };
  COSMO_CLIENT_TOKEN?: string;
  COSMO_ASSISTANT_TOKEN?: string;
  PERSONAL_MUSE_GATEWAY_MODE?: string;
}

export interface DocumentExtractionResult {
  title: string;
  description: string;
  questions: any[];
  rawResponses: string[];
  chunks: number;
  provider: string;
  /** How many questions were read from the source before repeated ones were collapsed into one. */
  sourceQuestionCount?: number;
  /** Text of each repeated question that was collapsed, so the summary can name what was dropped. */
  duplicateQuestions?: string[];
  /** Honest member-facing notes, e.g. normalization was tried and the direct parse kept. */
  warnings?: string[];
}

/**
 * Lists the repeated questions that a single copy of each one leaves out. A question bank can
 * legitimately contain the same question twice; keeping one copy is right, but a summary that
 * reports only the kept count reads as a complete extraction and hides the drop.
 */
export function duplicateQuestionTexts(questions: any[]): string[] {
  const seen = new Set<string>();
  const duplicates: string[] = [];
  for (const question of questions) {
    const text = String(question?.text ?? '').trim();
    if (!text) continue;
    const key = text.replace(/\s+/g, ' ').toLowerCase();
    if (seen.has(key)) duplicates.push(text);
    else seen.add(key);
  }
  return duplicates;
}

export interface DocumentExtractionProgress {
  processed: number;
  total: number;
  questionsExtracted: number;
}

const DOCUMENT_EXTRACTION_MODELS = ['mercury-3'];

// Keep each provider request bounded: one huge 100–200 question prompt is slow,
// exceeds output limits easily, and makes the whole extraction fail atomically.
const DOCUMENT_SINGLE_REQUEST_LIMIT = 120_000;
const EXTRACTION_OPTIONS = { max_tokens: 12_000, temperature: 0.1, reasoning_effort: 'low' as const };

function extractJson(text: string): unknown {
  const cleaned = text.trim().replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/i, '');
  try { return JSON.parse(cleaned); } catch { /* find a balanced JSON value inside provider prose */ }
  const candidates: unknown[] = [];
  for (let start = 0; start < cleaned.length; start += 1) {
    const char = cleaned[start];
    if (char !== '{' && char !== '[') continue;
    const stack: string[] = [];
    let inString = false;
    let escaped = false;
    for (let index = start; index < cleaned.length; index += 1) {
      const current = cleaned[index];
      if (inString) {
        if (escaped) escaped = false;
        else if (current === '\\\\') escaped = true;
        else if (current === '"') inString = false;
        continue;
      }
      if (current === '"') { inString = true; continue; }
      if (current === '{' || current === '[') stack.push(current);
      else if (current === '}' || current === ']') {
        const opening = stack.pop();
        if ((current === '}' && opening !== '{') || (current === ']' && opening !== '[')) break;
        if (stack.length === 0) {
          try { candidates.push(JSON.parse(cleaned.slice(start, index + 1))); } catch { /* try the next balanced candidate */ }
          break;
        }
      }
    }
  }
  const structured = candidates.find(candidate => Array.isArray(candidate)
    || Boolean(candidate && typeof candidate === 'object' && Array.isArray((candidate as any).questions)));
  if (structured !== undefined) return structured;
  if (candidates.length > 0) return candidates[candidates.length - 1];
  throw new Error('No valid JSON object or array found in model response.');
}

type AllowedQuestionType = 'mcq' | 'tf' | 'essay';

function parseAllowedQuestionTypes(customInstruction?: string): AllowedQuestionType[] {
  const marker = String(customInstruction || '').match(/\[QUESTION_TYPES_ALLOWED:\s*([^\]]+)\]/i);
  if (!marker) return ['mcq', 'tf', 'essay'];
  const allowed = marker[1].split(/[,+\s]+/).filter((type): type is AllowedQuestionType => type === 'mcq' || type === 'tf' || type === 'essay');
  return allowed.length ? [...new Set(allowed)] : ['mcq', 'tf', 'essay'];
}

function sourceLanguageInstruction(text: string): string {
  const sample = text.slice(0, 120_000);
  const arabic = (sample.match(/[\u0600-\u06ff]/g) || []).length;
  const latin = (sample.match(/[A-Za-z]/g) || []).length;
  if (arabic >= 8 && arabic >= latin * 0.2) return 'اكتب كل النصوص بنفس لغة المصدر العربية، ولا تترجم إلى الإنجليزية.';
  if (latin >= 8 && latin >= arabic * 0.2) return 'Write all quiz text in the source language, English. Do not translate it into Arabic.';
  return 'Detect the dominant source language and keep the entire output in that language. Do not translate it.';
}

function buildPrompt(text: string, customInstruction?: string): string {
  const allowed = parseAllowedQuestionTypes(customInstruction);
  const allowedInstruction = `Allowed output types only: ${allowed.join(', ')}. Never return any other type.`;
  const extra = customInstruction?.trim()
    ? `\n\nتعليمات إضافية من المستخدم:\n${customInstruction.slice(0, 2_000)}`
    : '';
  return `أنت أداة استخراج أسئلة دقيقة. اقرأ النص التالي واستخرج كل الأسئلة الموجودة فيه كما هي، من غير تعديل أو إعادة صياغة أو تلخيص.
${sourceLanguageInstruction(text)}
${allowedInstruction}

قواعد صارمة:
- انسخ نص السؤال والاختيارات بالضبط مع الحفاظ على اللغة والترتيب.
- إذا كانت الإجابة الصحيحة مذكورة صراحة، حددها. إذا لم تكن مذكورة، استخدم null ولا تخمّن.
- تجاهل المقدمات والشروحات وأرقام الصفحات وأي نص ليس سؤالاً.
- حوّل اختيار من متعدد إلى type=mcq، والصح/الخطأ إلى type=tf، والمقالي أو الإجابة القصيرة إلى type=essay.
- أعد ترتيب الأسئلة حسب ظهورها، وحافظ على رقم السؤال الأصلي إن وجد.
- أجب بمصفوفة JSON فقط، بلا Markdown أو تعليق إضافي، بهذا الشكل:
[
  {
    "number": 1,
    "text": "نص السؤال",
    "type": "mcq",
    "options": ["أ", "ب", "ج", "د"],
    "correctIndex": null,
    "correctAnswer": null,
    "explanation": ""
  }
]

النص المصدر:
${text}${extra}`;
}

function normalize(value: string): string {
  return value.replace(/\s+/g, ' ').trim().toLocaleLowerCase();
}

function normalizeTrueFalseOptions(questionText: string, options: string[]): string[] {
  const hasArabicQuestion = /[\u0600-\u06ff]/u.test(questionText);
  const hasArabicOptions = options.some(option => /[\u0600-\u06ff]/u.test(option));
  const hasLatinQuestion = /[A-Za-z]/.test(questionText);
  const hasLatinOptions = options.some(option => /[A-Za-z]/.test(option));
  if (hasLatinQuestion && hasArabicOptions) return ['True', 'False'];
  if (hasArabicQuestion && hasLatinOptions) return ['صح', 'خطأ'];
  return options;
}

function normalizeQuestions(raw: any, allowedTypes: AllowedQuestionType[] = ['mcq', 'tf', 'essay'], normalizationOptions: { preserveDuplicates?: boolean } = {}): any[] {
  const source = Array.isArray(raw) ? raw : Array.isArray(raw?.questions) ? raw.questions : [];
  const seen = new Set<string>();
  const questions: any[] = [];

  for (const item of source) {
    if (!item || typeof item !== 'object') continue;
    const text = repairArabicGlyphRuns(String(item.text ?? item.question ?? '').trim());
    if (!text) continue;
    const key = normalize(text);
    if (!normalizationOptions.preserveDuplicates && seen.has(key)) continue;
    seen.add(key);

    const rawType = String(item.type || '').toLowerCase();
    const type = rawType === 'true_false' || rawType === 'true/false' || rawType === 'tf'
      ? 'tf'
      : rawType === 'open' || rawType === 'essay' || rawType === 'short_answer'
        ? 'essay'
        : 'mcq';
    if (!allowedTypes.includes(type)) continue;
    const parsedOptions: string[] = Array.isArray(item.options)
      ? item.options.map((option: unknown) => repairArabicGlyphRuns(String(option ?? '').trim())).filter(Boolean)
      : [];
    const options = type === 'tf' ? normalizeTrueFalseOptions(text, parsedOptions) : parsedOptions;
    const correctAnswer = item.correctAnswer == null ? '' : repairArabicGlyphRuns(String(item.correctAnswer).trim());
    // Number(null) is 0, so a question that arrived with no answer key at all used to be stored
    // with its first option marked correct. Absent means absent: only a real number, or a string of
    // digits, resolves to an index; anything else falls through to the answer-text match below.
    const rawIndex = (item as any).correctIndex;
    const parsedIndex = typeof rawIndex === 'number'
      ? rawIndex
      : typeof rawIndex === 'string' && /^\s*\d+\s*$/.test(rawIndex) ? Number(rawIndex.trim()) : NaN;
    let correctIndex = Number.isInteger(parsedIndex) && parsedIndex >= 0 ? parsedIndex : -1;
    // An index that points past the last option is not a key at all. Left as it was, the row stored a
    // number no option answers and still read as answered, so it was never flagged for review.
    if (correctIndex >= options.length) correctIndex = -1;
    if (correctIndex < 0 && correctAnswer && options.length > 0) {
      const answerKey = normalize(correctAnswer);
      const matchedIndex = options.findIndex(option => normalize(option) === answerKey);
      if (matchedIndex >= 0) correctIndex = matchedIndex;
    }
    // A model that answers with the index alone left the record holding a key and a blank answer, even
    // though the option it points at was right there: every row of the stored quiz carried correctIndex
    // and correctAnswer "". The record has to be complete on its own - the text at the resolved index is
    // the answer - so nothing downstream has to derive it. A row with no resolvable index keeps whatever
    // answer text it arrived with, and reviewRequired already covers it.
    const resolvedAnswer = correctIndex >= 0 && correctIndex < options.length ? options[correctIndex] : correctAnswer;

    const parsedNumber = Number(item.number);
    questions.push({
      number: Number.isInteger(parsedNumber) && parsedNumber > 0 ? parsedNumber : undefined,
      text,
      type,
      options: type === 'essay' ? [] : options,
      correctIndex,
      correctAnswer: resolvedAnswer,
      explanation: item.explanation == null ? '' : repairArabicGlyphRuns(String(item.explanation).trim()),
      extractionMethod: item.extractionMethod === 'direct' ? 'direct' : undefined,
      sourceText: typeof item.sourceText === 'string' ? item.sourceText : undefined,
      reviewRequired: item.reviewRequired === true || (type !== 'essay' && correctIndex < 0),
    });
  }
  return questions;
}

const MODEL_TIMEOUT_MS = 35_000;

type PdfLayoutItem = { text: string; x: number; y: number; width: number };
type PdfLayoutLine = { y: number; items: PdfLayoutItem[] };

type PdfTextItem = { str: string; transform: number[]; width?: number };

function isPdfTextItem(value: unknown): value is PdfTextItem {
  return Boolean(value && typeof value === 'object' && 'str' in value && 'transform' in value);
}

function groupPdfTextLines(items: unknown[]): PdfLayoutLine[] {
  const lines: PdfLayoutLine[] = [];
  for (const value of items) {
    if (!isPdfTextItem(value) || !value.str.trim()) continue;
    const x = Number(value.transform[4]);
    const y = Number(value.transform[5]);
    if (!Number.isFinite(x) || !Number.isFinite(y)) continue;
    const existing = lines.find(line => Math.abs(line.y - y) <= 2);
    const item = { text: value.str.trim(), x, y, width: Number(value.width) || 0 };
    if (existing) existing.items.push(item);
    else lines.push({ y, items: [item] });
  }
  return lines
    .map(line => ({ ...line, items: line.items.sort((a, b) => a.x - b.x) }))
    .sort((a, b) => b.y - a.y);
}

function joinLayoutCell(items: PdfLayoutItem[]): string {
  return items.map(item => item.text).join(' ').replace(/\s+/g, ' ').trim();
}

/**
 * Rebuilds table rows from PDF text coordinates. A plain text extractor loses
 * the relationship between question, A/B/C/D and Correct when cells wrap.
 * This path keeps that relationship and is intentionally limited to tables
 * that expose the standard Question/A/B/C/D/Correct header.
 */
export async function extractTableQuestionsFromPdf(data: Uint8Array): Promise<any[]> {
  const pdf = await getDocument({ data, useWorkerFetch: false }).promise;
  const questions: any[] = [];
  let columnBoundaries: number[] | null = null;
  let pendingQuestionLines: string[] = [];
  let pendingPreNumberRows: PdfLayoutItem[][] = [];
  let current: { number: number; numberY: number; cells: PdfLayoutItem[][]; sourceLines: string[] } | null = null;
  const flush = () => {
    if (!current || !current.cells[0].length) return;
    const cells = current.cells.map(joinLayoutCell);
    const options = cells.slice(1, 5).filter(Boolean);
    const answer = cells[5].match(/[A-H]/i)?.[0]?.toUpperCase() || '';
    const correctIndex = answer ? answer.charCodeAt(0) - 65 : -1;
    if (!cells[0] || options.length < 2 || correctIndex < 0 || correctIndex >= options.length) return;
    const isTrueFalse = options.length === 2 && options.every(option => /^(?:true|false|صح|خطأ)$/i.test(option));
    questions.push({
      number: current.number,
      text: cells[0],
      type: isTrueFalse ? 'tf' : 'mcq',
      options,
      correctIndex,
      correctAnswer: options[correctIndex] || '',
      explanation: '',
      extractionMethod: 'pdf-table',
      sourceText: current.sourceLines.join('\n'),
      reviewRequired: false,
    });
  };

  for (let pageIndex = 1; pageIndex <= pdf.numPages; pageIndex += 1) {
    const page = await pdf.getPage(pageIndex);
    const content = await page.getTextContent();
    const lines = groupPdfTextLines(content.items);
    for (const line of lines) {
      const header = line.items.map(item => item.text.toLowerCase());
      const correctHeaderIndex = header.indexOf('correct');
      const optionHeaderIndex = header.indexOf('a');
      if (correctHeaderIndex >= 0 && optionHeaderIndex >= 0) {
        flush();
        current = null;
        pendingQuestionLines = [];
        const questionHeader = line.items.find(item => item.text.toLowerCase() === 'question');
        const optionHeaders = line.items.filter(item => ['a', 'b', 'c', 'd', 'correct'].includes(item.text.toLowerCase()));
        if (questionHeader && optionHeaders.length >= 3) {
          // Header labels are often centered while cell text is left-aligned.
          // Use midpoints between headers for the inner boundaries and a
          // generous first-cell boundary so wrapped question text remains in
          // column 0. The last boundary is intentionally wide enough to
          // accept a Correct cell whose text is centered farther right.
          const starts = optionHeaders.map(item => item.x).sort((a, b) => a - b);
          columnBoundaries = [
            // Option labels are centered, while option text can begin well
            // to the left of the label (especially short answers). Leave a
            // wider gutter so the first option is not mistaken for question
            // text when the table is rebuilt from coordinates.
            Math.max(questionHeader.x + 8, starts[0] - 45),
            ...starts.slice(0, -1).map((x, index) => (x + starts[index + 1]) / 2),
            starts.at(-1)! - 8,
          ];
        }
        continue;
      }
      const first = line.items[0];
      const numberMatch = first?.text.match(/^(\d{1,4})$/);
      // Some exports omit the header on continuation pages. Infer the five
      // table columns from a numbered row containing an answer marker, so the
      // direct path still covers the complete bank instead of only page one.
      if (!columnBoundaries && numberMatch) {
        const answerItem = line.items.find(item => item.x > first.x + 70 && /^[A-D]$/i.test(item.text));
        const rightItems = line.items.filter(item => item.x > first.x + 45);
        if (answerItem && rightItems.length >= 3) {
          const starts = rightItems.filter(item => !/^[A-D]$/i.test(item.text)).map(item => item.x).sort((a, b) => a - b);
          const answerX = answerItem.x;
          if (starts.length >= 2) {
            const optionStarts = [...new Set(starts)].slice(0, 4);
            columnBoundaries = [
              optionStarts[0] - 24,
              ...optionStarts.slice(0, -1).map((x, index) => (x + optionStarts[index + 1]) / 2),
              answerX - 8,
            ];
          }
        }
      }
      if (!columnBoundaries) continue;
      if (numberMatch && first.x < columnBoundaries[0]) {
        flush();
        current = { number: Number(numberMatch[1]), numberY: line.y, cells: [[], [], [], [], [], []], sourceLines: [] };
        if (pendingQuestionLines.length) {
          current.cells[0].push(...pendingQuestionLines.map(text => ({ text, x: columnBoundaries![0], y: line.y, width: 0 })));
          current.sourceLines.push(...pendingQuestionLines);
          pendingQuestionLines = [];
        }
        if (pendingPreNumberRows.length) {
          for (const row of pendingPreNumberRows) {
            current.sourceLines.push(joinLayoutCell(row));
            for (const item of row) {
              let cell = 0;
              if (item.x >= columnBoundaries[4]) cell = 5;
              else if (item.x >= columnBoundaries[3]) cell = 4;
              else if (item.x >= columnBoundaries[2]) cell = 3;
              else if (item.x >= columnBoundaries[1]) cell = 2;
              else if (item.x >= columnBoundaries[0]) cell = 1;
              current.cells[cell].push(item);
            }
          }
          pendingPreNumberRows = [];
        }
      }
      if (!current) {
        const orphanQuestion = line.items.filter(item => item.x < columnBoundaries![0]);
        if (orphanQuestion.length) pendingQuestionLines.push(joinLayoutCell(orphanQuestion));
        continue;
      }
      const nonEmptyItems = line.items.filter(item => item.text.trim());
      const questionOnly = nonEmptyItems.length > 0 && nonEmptyItems.every(item => item.x < columnBoundaries![0]);
      // PDF exports are not consistent: a question's text may be placed
      // before its number row, after it, or on both sides when it wraps.
      // Keep isolated question-column lines that are clearly closer to the
      // next row pending, then attach them when that number arrives. Small
      // negative offsets are still part of the current wrapped question.
      if (questionOnly && (line.y > current.numberY + 2 || line.y < current.numberY - 16)) {
        pendingQuestionLines.push(joinLayoutCell(nonEmptyItems));
        continue;
      }
      // In several PDF exports the next row's choices are emitted before its
      // number. Defer those option-column items instead of attaching them to
      // the previous question; they are assigned by x-coordinate when the
      // next number starts.
      if (line.y < current.numberY - 14) {
        pendingPreNumberRows.push(nonEmptyItems);
        continue;
      }
      const cellItems: PdfLayoutItem[][] = [[], [], [], [], [], []];
      for (const item of line.items) {
        if (item.text === first?.text && numberMatch && item === first) continue;
        let cell = 0;
        if (item.x >= columnBoundaries[4]) cell = 5;
        else if (item.x >= columnBoundaries[3]) cell = 4;
        else if (item.x >= columnBoundaries[2]) cell = 3;
        else if (item.x >= columnBoundaries[1]) cell = 2;
        else if (item.x >= columnBoundaries[0]) cell = 1;
        cellItems[cell].push(item);
      }
      const lineValues = cellItems.map(joinLayoutCell);
      if (lineValues.some(Boolean)) current.sourceLines.push(lineValues.filter(Boolean).join(' | '));
      cellItems.forEach((items, index) => current?.cells[index].push(...items));
    }
  }
  flush();
  return questions.sort((a, b) => a.number - b.number);
}

/**
 * Last-resort parser for conventional exam layouts. It is intentionally strict:
 * it only accepts numbered questions and clearly labelled options/answers, so
 * it cannot invent content when a document has no question structure.
 */
// Arabic browser-generated PDFs commonly export question labels as
// "س .١." or "س ١." rather than "سؤال ١:". They may also contain bidi
// control marks immediately before punctuation, which otherwise prevents the
// answer-label regex from matching.
const CONTROL_MARKS_PATTERN = `[\\u061c\\u200e\\u200f\\u202a-\\u202e\\u2066-\\u2069\\ufeff]`;
const LITERAL_QUESTION_PATTERN = new RegExp(`^(?:(?:question|q|سؤال|س)\\s*(?:[.．]\\s*)?)?([0-9٠-٩]{1,4})(?:\\s*[.)\\-:：]\\s*|\\s+|(?=\\S))(.+)$`, 'iu');
/**
 * A number at the start of a line is not enough to open a question: "37 mg per kg of body weight"
 * in the middle of an option used to open a phantom question 37 and steal the options that followed.
 * A new question either continues the sequence, restarts at 1, or is punctuated as a marker.
 */
export function startsNextQuestion(line: string, lastNumber: number | null, number: number): boolean {
  if (lastNumber === null) return true;
  if (number === 1) return true;
  if (number === lastNumber + 1) return true;
  const punctuated = /^(?:(?:question|q|\u0633\u0624\u0627\u0644|\u0633)\s*(?:[.\uFF0E]\s*)?)?[0-9\u0660-\u0669]{1,4}\s*[.)\-:\uFF1A]/iu.test(line);
  return punctuated && number > lastNumber;
}

const QUESTION_START_PATTERN = new RegExp(`^(?:(?:question|q|سؤال|س)\\s*(?:[.．]\\s*)?)?[0-9٠-٩]{1,4}(?:\\s*[.)\\-:：]|\\s)\\s*\\S.*$`, 'gim');
const toAsciiDigits = (value: string) => value.replace(/[٠-٩]/g, digit => String('٠١٢٣٤٥٦٧٨٩'.indexOf(digit)));
const MIRROR: Record<string, string> = {
  '(': ')', ')': '(', '[': ']', ']': '[',
  '{': '}', '}': '{', '<': '>', '>': '<', '«': '»', '»': '«',
};

function repairArabicGlyphRuns(value: string): string {
  return value
    .replace(/حقا\s*قولإنساأ?/gu, 'حقوق الإنسان')
    .replace(/تھفد/gu, 'تهدف')
    .replace(/نساسا\s*ً?/gu, 'أساسًا')
    .replace(/إلي/gu, 'إلى')
    .replace(/ا\s*\.\s*حتمار\s+حقوق\s+الإنسانن?\s+يساعد\s+علي\s+تحقي:?ق/gu, 'احترام حقوق الإنسان يساعد على تحقيق')
    .replace(/الاستقاو\s*رارلسلام/gu, 'الاستقرار والسلام')
    .replace(/زياا\s*ةدلنازعات/gu, 'زيادة النزاعات')
    .replace(/انتشاا\s*رلتمييز/gu, 'انتشار التمييز')
    .replace(/ن[ﺎا]ﺳﻧﻹوق\s*[اﻘق]ﺣ/gu, 'حقوق الإنسان')
    .replace(/تھفد\s+حقا\s+قولإنساأ\s+نساسا\s*ً?\s*إلي\s+حماية/gu, 'تهدف حقوق الإنسان أساسًا إلى حماية')
    .replace(/فئة\s+معينة\s+ما\s+نلمجتمع/gu, 'فئة معينة من المجتمع')
    .replace(/كارمة\s+الإنساو\s+نحرياتھ/gu, 'كرامة الإنسان وحرياته')
    .replace(/أصحاا\s+بلمناصب/gu, 'أصحاب المناصب')
    .replace(/المؤسساا\s+تلاقتصادية/gu, 'المؤسسات الاقتصادية')
    .replace(/ﻧﺑﻧك\s*أﺳﺋﻠﺔ\s*ﺣﻗﻭﻕ\s*اﻹﻧﺳﺎﻥ/gu, 'بنك أسئلة حقوق الإنسان')
    .replace(/حقول\s*إنسان/gu, 'حقوق الإنسان')
    .replace(/مب\s*:\s*أد/gu, 'مبادئ')
    .replace(/بيا\s*نلأفدار/gu, 'بين الأفراد')
    .replace(/المسااو\s*ة\s*اولكارمة/gu, 'المساواة والكرامة')
    .replace(/إلغاا\s*ءلحريات/gu, 'إلغاء الحريات')
    .replace(/علي\s+أخير/gu, 'على أخرى');
}

export function normalizeExtractedLine(value: string): string {
  const clean = value.replace(new RegExp(CONTROL_MARKS_PATTERN, 'g'), '');
  const hasPresentationForms = /[\uFB50-\uFDFF\uFE70-\uFEFF]/u.test(clean);

  let text = clean;
  if (hasPresentationForms) {
    // Keep a leading question number in logical order. Some PDF extractors
    // reverse the complete visual line, including `1.` / `س .١.`.
    const prefix = clean.match(/^(\s*(?:(?:question|q|سؤال|س)\s*)?[0-9٠-٩]{1,4}\s*[.)\-:：]?\s*)/iu)?.[0] || '';
    const body = prefix ? clean.slice(prefix.length) : clean;
    text = `${prefix}${Array.from(body).reverse().map(c => MIRROR[c] ?? c).join('')}`
      .replace(/[A-Za-z0-9\u0660-\u0669]+(?:[.,:][A-Za-z0-9]+)*/g,
        run => Array.from(run).reverse().join(''));
  }
  return repairArabicGlyphRuns(text
    .normalize('NFKC')
    .replace(/[یى]/g, 'ي').replace(/ک/g, 'ك')
    .replace(/[\u00a0\u2007\u202f]/g, ' ')
    .replace(/[：﹕]/g, ':')
    .replace(/\s+/g, ' ')
    .trim()
    // A small set of Cairo/PDF glyph maps omit the final joining glyphs in
    // this common phrase; repair only the unambiguous extracted form.
    .replace(/حقو\s+لإنسا(?:ن)?/u, 'حقوق الإنسان'));
}

function isNumberedSectionHeading(line: string): boolean {
  const value = line.trim();
  return /^[0-9٠-٩]{1,3}[.)\-:]\s+/.test(value)
    && /\b(?:MCQ|SECTION|UNIT|CHAPTER)\b/i.test(value)
    && !/[?؟]/.test(value);
}

export function parseLiteralQuestions(text: string): any[] {
  const questions: any[] = [];
  let current: any | null = null;
  const flush = () => {
    if (current) {
      current.reviewRequired = current.type !== 'essay' && current.correctIndex < 0;
      questions.push(current);
    }
    current = null;
  };
  const lines = text.split(/\r?\n/).map(normalizeExtractedLine).filter(Boolean);
  let lastNumber: number | null = null;

  for (const line of lines) {
    if (/^(?:page|صفحة)\s+[0-9٠-٩]+\s+(?:of|من)\s+[0-9٠-٩]+$/iu.test(line)
      || /[0-9٠-٩]\s+(?:egaP|of)\b/iu.test(line)) continue;
    if (isNumberedSectionHeading(line)) {
      flush();
      continue;
    }
    const questionMatch = line.match(LITERAL_QUESTION_PATTERN);
    const candidateNumber = questionMatch ? Number(toAsciiDigits(questionMatch[1])) : NaN;
    if (questionMatch && startsNextQuestion(line, lastNumber, candidateNumber)) {
      flush();
      lastNumber = candidateNumber;
      current = {
        number: candidateNumber,
        text: questionMatch[2].trim(),
        sourceText: line,
        extractionMethod: 'direct',
        type: 'essay',
        options: [],
        correctIndex: -1,
        correctAnswer: '',
        explanation: '',
      };
      continue;
    }
    if (!current) continue;
    // Explanatory prose often follows the answer key in a source PDF. Once the
    // answer is read, keep it out of the final option while waiting for the
    // next numbered question.
    if (current.answerSeen) continue;

    // "A. x", "A) x", "(A) x" and "( A ) x" are all common ways to label a choice.
    const labelledOption = line.match(/^(?:\(\s*([A-H]|[أبجدهوزح])\s*\)|([A-H]|[أبجدهوزح])\s*[().:،\-–—])\s*(.+)$/iu);
    const bulletOption = line.match(/^[-*•▪◦–—]\s+(.+)$/u);
    // Solved sheets often label a choice with a bare letter and a space, with no dot or bracket
    // ("a Cope with its environment   ✓"), which the separators above never match. Accept that
    // shape only while the letters still run in order from a, so a sentence that starts with "A "
    // in the middle of an option is not mistaken for a new choice.
    const expectedLabel = String.fromCharCode(97 + current.options.length);
    const bareLabelOption = !labelledOption && current.options.length < 8
      ? line.match(/^([A-Za-z])[ \t]+(\S.*)$/u)
      : null;
    const bareOptionText = bareLabelOption && bareLabelOption[1].toLocaleLowerCase() === expectedLabel
      ? bareLabelOption[2]
      : null;
    const rawOptionText = labelledOption?.[3] || bulletOption?.[1] || bareOptionText;
    if (rawOptionText) {
      const marked = /[\u2713\u2714\u2611\u2705\u25CF\u25C9]/u.test(rawOptionText);
      const optionText = rawOptionText
        .replace(/[\u2713\u2714\u2611\u2705\u2717\u2718\u25CF\u25C9\u25CB]/gu, ' ')
        .replace(/\s+/gu, ' ')
        .trim();
      if (optionText) {
        current.type = 'mcq';
        current.options.push(optionText);
        if (marked) {
          current.correctIndex = current.options.length - 1;
          current.correctAnswer = optionText;
        }
        current.sourceText = `${current.sourceText}\n${line}`;
        continue;
      }
    }

    const answerMatch = line.match(/^(?:answer|correct\s*answer|الإجابة(?:\s+(?:الصحيحة|النموذجية))?|الاجابة(?:\s+(?:الصحيحة|النموذجية))?|اإلجابة(?:\s+(?:الصحيحة|النموذجية))?)\s*(?:\(\s*)?[:\-]\s*(.+)$/iu);
    if (answerMatch) {
      const answer = answerMatch[1].trim();
      current.answerSeen = true;
      current.correctAnswer = answer;
      current.sourceText = `${current.sourceText}\n${line}`;
      const letter = answer.match(/^[^A-Hأبجدهوزح]{0,3}([A-Hأبجدهوزح])/iu);
      if (letter && current.options.length > 0) {
        const label = letter[1].toLocaleUpperCase();
        const arabicLabels: Record<string, number> = { 'أ': 0, 'ب': 1, 'ج': 2, 'د': 3, 'ه': 4, 'و': 5, 'ز': 6, 'ح': 7 };
        const answerIndex = /^[A-H]$/i.test(label) ? label.charCodeAt(0) - 65 : (arabicLabels[label] ?? -1);
        if (answerIndex >= 0 && answerIndex < current.options.length) {
          current.correctIndex = answerIndex;
          current.correctAnswer = current.options[current.correctIndex];
        } else {
          current.correctAnswer = '';
        }
      } else if (/^(true|false|صح|خطأ)$/iu.test(answer)) {
        current.type = 'tf';
        const isTrue = /^(true|صح)$/iu.test(answer);
        current.options = /^(true|false)$/i.test(answer) ? ['True', 'False'] : ['صح', 'خطأ'];
        current.correctIndex = isTrue ? 0 : 1;
      } else if (current.options.length > 0) {
        const answerKey = normalize(answer);
        const index = current.options.findIndex((option: string) => normalize(option) === answerKey);
        if (index >= 0) current.correctIndex = index;
      }
      continue;
    }

    if (/^(?:(?:section|chapter|page|explanation)\b|(?:الشرح|التعليل|شرح|تعليل|ملاحظة)\s*[:：])/i.test(line)) continue;
    current.sourceText = `${current.sourceText}\n${line}`;
    if (current.options.length > 0) {
      const lastOption = current.options.length - 1;
      current.options[lastOption] = `${current.options[lastOption]} ${line}`.trim();
    } else {
      current.text = `${current.text} ${line}`.trim();
    }
  }
  flush();
  return questions;
}

/**
 * Secondary deterministic parser. The legacy parser remains first so existing
 * output stays byte-compatible; this path only takes over when the legacy
 * parser cannot prove that it captured the complete question structure.
 */
function parseFsmQuestionsForLegacyOutput(text: string, allowedTypes: AllowedQuestionType[]): any[] {
  const parsed = FsmQuestionParser.parseLines(
    text.split(/\r?\n/).map(line => ({ text: line, pageNumber: 1 })),
  );
  return parsed.questions
    .filter(question => allowedTypes.includes(question.questionType === 'true_false' ? 'tf' : question.questionType === 'essay' ? 'essay' : 'mcq'))
    .map((question, index) => {
      const correctIndex = question.options.findIndex(option => option.isCorrect);
      const type = question.questionType === 'true_false' ? 'tf' : question.questionType === 'essay' ? 'essay' : 'mcq';
      return {
        number: Number(question.rawNumber) || index + 1,
        text: question.stem,
        sourceText: question.rawSpan,
        extractionMethod: 'direct',
        type,
        options: type === 'essay' ? [] : question.options.map(option => option.text),
        correctIndex: correctIndex >= 0 ? correctIndex : -1,
        correctAnswer: question.correctAnswer || '',
        explanation: question.explanation || '',
        reviewRequired: type !== 'essay' && correctIndex < 0,
      };
    });
}

export function isReliableLiteralExtraction(text: string, questions: any[]): boolean {
  // PDF text commonly contains bidi control marks, duplicated visual lines,
  // and RTL ordering artifacts. The marker count is only a hint and must not
  // reject a structurally valid parse when it differs from the parsed count.
  // Trust the normalized question objects that the parser actually built.
  return questions.length > 0
    && questions.every(question => Boolean(question?.text?.trim())
      && (question.type === 'essay' || (Array.isArray(question.options) && question.options.length >= 2)));
}

export function splitTextForExtraction(text: string): string[] {
  if (text.length <= DOCUMENT_SINGLE_REQUEST_LIMIT) return [text];
  const chunks: string[] = [];
  let start = 0;
  while (start < text.length) {
    const targetEnd = Math.min(start + DOCUMENT_SINGLE_REQUEST_LIMIT, text.length);
    const remaining = text.slice(start, targetEnd);
    const questionStarts = [...remaining.matchAll(QUESTION_START_PATTERN)];
    const lastQuestionStart = questionStarts.at(-1)?.index;
    const lineBoundary = targetEnd < text.length ? text.lastIndexOf('\n', targetEnd) : targetEnd;
    const questionBoundary = typeof lastQuestionStart === 'number' ? start + lastQuestionStart : -1;
    const end = questionBoundary > start + 50_000
      ? questionBoundary
      : lineBoundary > start + 50_000 ? lineBoundary + 1 : targetEnd;
    chunks.push(text.slice(start, end));
    start = end;
  }
  return chunks;
}

async function callModel(
  text: string,
  env: DocumentExtractionEnv,
  customInstruction?: string,
): Promise<{ raw: string; model: string }> {
  // Personal mode: literal extraction's model fallback carries the member's
  // file text, so it is closed; gateway normalization + the deterministic
  // parser are the only readers.
  if (personalMuseFileMode(env)) throw personalFileGatewayUnavailableError();
  const result = await generateWithProviderChain(env as any, [{ role: 'user', content: buildPrompt(text, customInstruction) }], { ...EXTRACTION_OPTIONS, preferInception: true });
  return { raw: result.text, model: `${result.provider}/${result.model}` };
}

export async function extractQuestionsFromText(
  text: string,
  env: DocumentExtractionEnv,
  customInstruction?: string,
  onProgress?: (progress: DocumentExtractionProgress) => Promise<void> | void,
  options?: { uid?: string; evidenceLines?: EvidenceLine[] | null },
): Promise<DocumentExtractionResult> {
  // A Word file often numbers its questions with the dash in front («-1In animal production...»).
  // The local parser does not see a question number in that shape, so the opening block reads as
  // preamble and those questions are never extracted. Put the number in front first.
  const normalizedText = repairLeadingDashNumbering(text.trim());
  const allowedTypes = parseAllowedQuestionTypes(customInstruction);
  const localFastPath = normalizeQuestions(parseLiteralQuestions(normalizedText), allowedTypes, { preserveDuplicates: true });
  const fsmFallback = normalizeQuestions(parseFsmQuestionsForLegacyOutput(normalizedText, allowedTypes), allowedTypes, { preserveDuplicates: true });
  const directParsed = isReliableLiteralExtraction(normalizedText, localFastPath)
    ? localFastPath
    : isReliableLiteralExtraction(normalizedText, fsmFallback)
      ? fsmFallback
      : localFastPath.length >= fsmFallback.length ? localFastPath : fsmFallback;
  // Answers the file marks in bold/red (or keys/labels) live in the evidence
  // lines, not in plain text: merge them into the direct parse first, so a
  // paper whose only key is formatting is already answered and never needs
  // the model rewrite at all.
  const directRows = mergeEvidenceAnswers(directParsed, options?.evidenceLines).rows;
  const directProvider = directParsed === localFastPath ? 'local-format-parser' : 'local-fsm-parser';
  const directReliable = isReliableLiteralExtraction(normalizedText, directRows);
  const directQuality = assessDirectExtraction(directRows, normalizedText);
  const directResult = (warnings?: string[]): DocumentExtractionResult => ({
    title: 'Extracted Quiz',
    description: 'Questions extracted from the uploaded document.',
    questions: directRows.map((question, index) => ({ ...question, number: question.number || index + 1 })),
    rawResponses: [],
    chunks: 1,
    provider: directProvider,
    ...(warnings?.length ? { warnings } : {}),
  });
  // A clean direct parse is never sent to a model: measured-good papers
  // (Final_bank 544/544) cannot be made worse by a rewrite.
  if (directReliable && !directQuality.needsNormalization) {
    if (onProgress) await onProgress({ processed: 1, total: 1, questionsExtracted: directRows.length });
    return directResult();
  }
  // The owner's pipeline: the file is rewritten by AI into the canonical
  // format the deterministic extractor reads, then extracted and verified
  // against the original. Accepted only when measurably better than the
  // direct parse; otherwise the direct/model path below runs as before.
  const normalizationWarnings: string[] = [];
  if (directQuality.needsNormalization && normalizationEnabled(env)) {
    try {
      const normalized = await normalizeQuestionsWithModel(env, normalizedText, { uid: options?.uid, evidenceLines: options?.evidenceLines });
      const rows = normalized.rows.filter(row => allowedTypes.includes(row.type));
      if (rows.length && normalizedIsBetter(directQuality, { ...normalized.verification, rows })) {
        if (onProgress) await onProgress({ processed: 1, total: 1, questionsExtracted: rows.length });
        return {
          title: 'Extracted Quiz',
          description: 'Questions extracted from the uploaded document.',
          questions: rows.map((question, index) => ({ ...question, number: question.number || index + 1 })),
          rawResponses: [],
          chunks: normalized.chunks,
          provider: `ai-normalized (${normalized.provider}) + deterministic analyser`,
          ...(normalized.verification.flagged
            ? { warnings: [`${normalized.verification.flagged} سؤال لم نتحقق من نصه أو إجابته في الملف الأصلي، فهو معلّم للمراجعة قبل النشر.`] }
            : {}),
        };
      }
      normalizationWarnings.push('أعدنا تنسيق الملف بالذكاء الاصطناعي لكن النتيجة لم تكن أفضل من القراءة المباشرة، فاستخدمنا القراءة المباشرة.');
    } catch (error) {
      console.warn('AI normalization failed; falling back to the direct extractor.', error);
      normalizationWarnings.push('تعذّرت إعادة تنسيق الملف بالذكاء الاصطناعي، فاستخدمنا القراءة المباشرة للملف.');
    }
  }
  if (directReliable) {
    if (onProgress) await onProgress({ processed: 1, total: 1, questionsExtracted: directRows.length });
    return directResult(normalizationWarnings);
  }

  if (personalMuseFileMode(env)) throw personalFileGatewayUnavailableError();
  const chunks = splitTextForExtraction(normalizedText);
  if (!chunks.length || !chunks[0]) throw new Error('No extractable text found in the document.');

  const rawResponses: string[] = [];
  const parsedResults: any[] = [];
  const chunkErrors: unknown[] = [];
  const modelsUsed = new Set<string>();
  // Three bounded requests reduce wall-clock time while avoiding provider bursts.
  const CONCURRENCY = chunks.length === 1 ? 1 : 3;
  let processed = 0;

  for (let start = 0; start < chunks.length; start += CONCURRENCY) {
    const batch = chunks.slice(start, start + CONCURRENCY);
    const batchResults = await Promise.all(batch.map(async (chunk) => {
      try {
        return { chunk, result: await callModel(chunk, env, customInstruction) };
      } catch (error) {
        console.error('Document extraction chunk failed; refusing to return a partial result.', error);
        return { chunk, error };
      }
    }));
    for (const item of batchResults) {
      if (item.result) {
        rawResponses.push(item.result.raw);
        modelsUsed.add(item.result.model);
        try {
          let parsed = extractJson(item.result.raw);
          // Count only a sequential run of question numbers: the raw
          // pattern also matches numbered options/rows, which inflated
          // the expectation (94 markers, 0 extracted, whole job failed).
          const markerNumbers = item.chunk.split(/\r?\n/).map(normalizeExtractedLine)
            .map(line => line.match(LITERAL_QUESTION_PATTERN)?.[1])
            .filter(Boolean).map(value => Number(toAsciiDigits(value as string)));
          let markerCount = 0;
          let expectedNext: number | null = null;
          for (const n of markerNumbers) {
            if (expectedNext === null || n === expectedNext) { markerCount += 1; expectedNext = n + 1; }
          }
          let extractedCount = normalizeQuestions(parsed, allowedTypes).length;
          if (extractedCount === 0 && markerCount > 0) {
            // Model returned nothing usable for this chunk: retry once
            // on each half instead of failing the whole document.
            const mid = Math.floor(item.chunk.length / 2);
            const cut = item.chunk.lastIndexOf('\n', mid);
            const halves = [item.chunk.slice(0, cut > 0 ? cut : mid), item.chunk.slice(cut > 0 ? cut : mid)];
            const retryParsed: any[] = [];
            for (const half of halves) {
              if (!half.trim()) continue;
              const retry = await callModel(half, env, customInstruction);
              rawResponses.push(retry.raw);
              modelsUsed.add(retry.model);
              retryParsed.push(extractJson(retry.raw));
            }
            parsed = retryParsed.flatMap(part => normalizeQuestions(part, allowedTypes, { preserveDuplicates: true }));
            extractedCount = normalizeQuestions(parsed, allowedTypes).length;
          }
          if (markerCount > extractedCount && extractedCount === 0) throw new Error(`Expected at least ${markerCount} source questions in a chunk, got ${extractedCount}.`);
          parsedResults.push(parsed);
        } catch (error) {
          console.error('Document extraction response was incomplete or invalid.', error);
          chunkErrors.push(error);
        }
      } else {
        chunkErrors.push(item.error);
      }
      processed += 1;
      if (onProgress) {
        const currentQuestionCount = parsedResults.reduce((count, parsed) => count + normalizeQuestions(parsed, allowedTypes).length, 0);
        await onProgress({ processed, total: chunks.length, questionsExtracted: currentQuestionCount });
      }
    }
  }

  if (chunkErrors.length > 0) {
    const literalQuestions = normalizeQuestions(parseLiteralQuestions(normalizedText), allowedTypes, { preserveDuplicates: true });
    if (isReliableLiteralExtraction(normalizedText, literalQuestions)) {
      return {
        title: 'Extracted Quiz',
        description: 'Questions extracted from the uploaded document.',
        questions: literalQuestions.map((question, index) => ({ ...question, number: question.number || index + 1 })),
        rawResponses,
        chunks: chunks.length,
        provider: `${[...modelsUsed].join(', ') || 'none'}, local-format-parser`,
      };
    }
    // The per-chunk reason only ever went to console.error, which nobody outside the worker can
    // read, so the job stored a message that named no cause. Carry the first one into the message.
    const firstChunkError = chunkErrors[0] instanceof Error ? chunkErrors[0].message : String(chunkErrors[0] ?? '');
    const reasonSuffix = firstChunkError ? ` (السبب: ${firstChunkError.slice(0, 300)})` : '';
    throw new Error(`لم تكتمل قراءة جميع أجزاء المستند؛ لم يتم إرجاع نتيجة جزئية قد تُسقط أسئلة. أعد المحاولة أو قسّم الملف.${reasonSuffix}`);
  }

  // Chunks are non-overlapping, so a question that appears twice in the source arrives twice.
  // Read every occurrence first, then collapse repeats in one pass so the count of what was read
  // and what was collapsed can both be reported. Collapsing per chunk used to hide the repeat.
  const parsedBeforeDedupe = parsedResults.flatMap(result => normalizeQuestions(result, allowedTypes, { preserveDuplicates: true }));
  const duplicateQuestions = duplicateQuestionTexts(parsedBeforeDedupe);
  const questions = normalizeQuestions(parsedBeforeDedupe, allowedTypes);
  if (!questions.length) {
    const literalQuestions = normalizeQuestions(parseLiteralQuestions(normalizedText), allowedTypes, { preserveDuplicates: true });
    if (isReliableLiteralExtraction(normalizedText, literalQuestions)) {
      return {
        title: 'Extracted Quiz',
        description: 'Questions extracted from the uploaded document.',
        questions: literalQuestions.map((question, index) => ({ ...question, number: question.number || index + 1 })),
        rawResponses,
        chunks: chunks.length,
        provider: `${[...modelsUsed].join(', ') || 'none'}, local-format-parser`,
      };
    }
    throw new Error('The document did not contain any valid questions.');
  }

  return {
    title: 'Extracted Quiz',
    description: 'Questions extracted from the uploaded document.',
    questions: questions.map((question, index) => ({ ...question, number: question.number || index + 1 })),
    rawResponses,
    chunks: chunks.length,
    provider: [...modelsUsed].join(', '),
    sourceQuestionCount: parsedBeforeDedupe.length,
    duplicateQuestions,
  };
}

const ARABIC_CHAR = /[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]/u;

/**
 * Puts lines the file stored in visual order back into reading order. A PDF whose Arabic is written
 * right to left as it appears on the page reads backwards, which is not something a model can fix
 * after the fact: «بنك أسئلة» arrives as «ةلئسأ كنب».
 */
function repairVisualOrder(text: string): string {
  return text
    .split('\n')
    .map(line => (isReversedArabicLine(line) ? reverseVisualLine(line) : line))
    .join('\n');
}

/**
 * The code a rejected text layer is reported under. Stable, because clients and logs key on it: the
 * worker used to send it alone, and a phone displayed `PDF_TEXT_LAYER_REJECTED|pdfjs|13890` verbatim.
 */
export const PDF_TEXT_LAYER_REJECTED = 'PDF_TEXT_LAYER_REJECTED';

/**
 * What the reader is told when a file's own layer could not be read, in both languages.
 *
 * The clients render this rather than writing their own wording: the message reaches a member's screen,
 * so it is a sentence, not a token, and it says what was done instead of what failed.
 */
export function pdfTextLayerRejectedMessage(chars: number): { ar: string; en: string } {
  const arSize = chars > 0 ? ` (${chars} حرفًا)` : '';
  const enSize = chars > 0 ? ` (${chars} characters)` : '';
  return {
    ar: `طبقة النص داخل الملف مش مقروءة${arSize}، فقرأنا صفحاته كصور بدلًا منها.`,
    en: `The file's own text layer could not be read${enSize}, so its pages were read as images instead.`,
  };
}

/**
 * The rejection a job reports when a PDF's own layer is not the document.
 *
 * The job's `error_message` is what a member's client renders, so it carries a stable code and the human
 * sentence in both languages. The code is the contract the clients key on; the messages are the words
 * they show. `PDF_TEXT_LAYER_REJECTED|pdfjs|13890` on its own read like a crash when a phone displayed it
 * verbatim, which is what this shape exists to stop.
 */
export class PdfTextLayerRejectedError extends Error {
  constructor(public readonly reader: string, public readonly chars: number) {
    super(JSON.stringify({
      code: PDF_TEXT_LAYER_REJECTED,
      reader,
      chars,
      message: pdfTextLayerRejectedMessage(chars),
    }));
    this.name = 'PdfTextLayerRejectedError';
  }
}

export interface PdfTextLayerRead {
  text: string;
  reader: 'pdfjs' | 'pdf-text-fallback';
  chars: number;
  rejected: boolean;
}

export async function readPdfTextLayer(data: Uint8Array): Promise<PdfTextLayerRead> {
  let pages: string[] | null = null;
  try {
    const pdf = await getDocument({ data: data.slice(), useWorkerFetch: false }).promise;
    pages = [];
    for (let n = 1; n <= pdf.numPages; n += 1) {
      const content = await (await pdf.getPage(n)).getTextContent();
      const items = content.items as Array<{ str?: string; transform?: number[]; width?: number; hasEOL?: boolean }>;
      const hasArabic = items.some(item => ARABIC_CHAR.test(String(item.str ?? '')));
      pages.push(hasArabic ? pdfItemsToText(items) : items.map(item => `${item.str ?? ''}${item.hasEOL ? '\n' : ''}`).join(''));
    }
  } catch {
    pages = null;
  }
  // Which reader produced the text belongs in the result: the guard used to sit inside the first
  // branch only, so when pdf.js could not start (as in the worker runtime) every PDF took the
  // plain-text fallback unguarded and a scrambled layer reached the model as if it were a paper.
  let reader: PdfTextLayerRead['reader'] = 'pdfjs';
  let text: string;
  // One entry per page when the pages could be read one by one, or the whole document when it had to be
  // read in one piece. Readability is judged on these, so a page is never judged by its neighbours.
  let judged: string[];
  if (pages) {
    // Repairing each page and joining is the same text as repairing the join: the repair works line by
    // line, and the blank line between pages is left alone.
    judged = pages.map(page => repairVisualOrder(page));
    text = judged.join('\n\n').trim();
  } else {
    reader = 'pdf-text-fallback';
    const result = await extractPdfText(data, { mergePages: true });
    const raw = result.text as unknown;
    const plain = typeof raw === 'string' ? raw : Array.isArray(raw) ? raw.join('\n') : '';
    text = repairVisualOrder(plain);
    judged = [text];
  }
  // Judged page by page and by each page's own script (see isUnreadableTextLayer). One page that is not
  // the document rejects the layer: the alternative is sending six pages and silently dropping the
  // seventh, and the browser redraws all of them with nothing lost but a vision pass.
  const unreadablePages = judged.filter(page => isUnreadableTextLayer(page)).length;
  if (unreadablePages > 0) {
    // Saying so is the point: the caller reads the pages as images instead, and a run that drops
    // the text has to say why rather than report an empty paper.
    console.warn(
      `[extraction] PDF text layer is not readable (${unreadablePages} of ${judged.length} pages, ${text.length} characters read via ${reader}); reading the pages as images instead.`,
    );
    // Keep the read text for callers that gate on `rejected` themselves:
    // generation can fall back to it when page OCR returns nothing
    // (Sections: 18,760 chars rejected over 1 of 9 pages, then OCR empty
    // reported 'no material' for a file full of material).
    return { text, reader, chars: text.length, rejected: true };
  }
  return { text, reader, chars: text.length, rejected: false };
}

export async function extractPdfTextContent(data: Uint8Array): Promise<string> {
  const layer = await readPdfTextLayer(data);
  return layer.rejected ? '' : layer.text;
}
