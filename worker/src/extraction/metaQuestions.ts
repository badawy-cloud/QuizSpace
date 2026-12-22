import { COLUMN_BREAK } from '../pdfColumns';
/**
 * A row that asks about the transcription instead of the paper.
 *
 * When a page of a scan has no readable question on it, the model does not return nothing: it asks
 * the reader about the material it was given. Two rows of dr. Mona's paper came back that way -
 * «ماذا تفعل هذه الصفحة من التفريغ؟» and «ما هو المحتوى التعليمي الموجود في هذه الصفحة من التفريغ؟» -
 * and both reached the editor as if they were questions from the paper.
 *
 * The test is a pointer at the machine's own output, not the presence of a word. A question that
 * mentions a page of the chapter («في الصفحة الأولى من الفصل...») is a question a lecturer can set,
 * so it stays. A question has to point at *this* page, *this* file, *this* transcription to go.
 */

const DEMONSTRATIVES = ['هذه', 'هذا', 'هؤلاء', 'ذلك', 'تلك', 'الحالية', 'الحالي', 'المرفوعة', 'المرفوع'];
const OUTPUT_NOUNS = [
  'صفحة', 'صفحات', 'ملف', 'تفريغ', 'استخراج', 'المستخرج', 'نص', 'صورة', 'وثيقة', 'مستند',
  'page', 'pages', 'file', 'transcription', 'transcript', 'extraction', 'extracted', 'text', 'image',
  'document', 'scan', 'upload',
];
/** The English side uses articles and pronouns rather than a separate demonstrative word. */
const ENGLISH_POINTERS = ['this', 'these', 'the uploaded', 'the provided', 'the extracted', 'the scanned'];

function normalize(text: string): string {
  return String(text || '')
    .toLowerCase()
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[أإآ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/[^\p{L}\p{N}\s]/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

export interface MetaQuestionReport {
  rows: any[];
  dropped: number;
  samples: string[];
}

/** True when the stem points at the transcription, the page, the file or the image itself. */
export function isMetaQuestion(text: string): boolean {
  const stem = normalize(text);
  if (!stem) return false;
  const words = stem.split(' ');
  const bare = (word: string) => word.replace(/^ال/, '');
  const nounAt = words.findIndex(word => OUTPUT_NOUNS.some(noun => {
    const target = normalize(noun);
    return bare(word) === target || bare(word).startsWith(target);
  }));
  if (nounAt < 0) return false;
  // A demonstrative within two words of the noun, on either side: «هذه الصفحة», «الصفحة هذه».
  const near = words.slice(Math.max(0, nounAt - 2), nounAt + 3).join(' ');
  const hasPointer = DEMONSTRATIVES.some(word => near.includes(normalize(word)))
    || ENGLISH_POINTERS.some(word => near.includes(normalize(word)));
  if (!hasPointer) return false;
  // «هذه الصفحة من التفريغ» and «this page of the transcription» are the shape that reached the
  // editor. A bare «هذه الصفحة» with no machine noun beside it is still about the material.
  return true;
}

/** Drop the rows whose stem is a question about the transcription rather than about the paper. */
export function dropMetaQuestions(rows: any[]): MetaQuestionReport {
  const input = Array.isArray(rows) ? rows : [];
  const kept: any[] = [];
  const samples: string[] = [];
  for (const row of input) {
    // The column-break marker is ours, not the paper's: it tells the analyser where the second column
    // starts, and a model handed the transcription will happily return it as a question of its own.
    if (String(row?.text || '').trim() === COLUMN_BREAK) {
      if (samples.length < 5) samples.push(String(row?.text || '').slice(0, 120));
      continue;
    }
    if (isAnswerKeyGrid(row)) {
      if (samples.length < 5) samples.push(String(row?.text || '').slice(0, 120));
      continue;
    }
    if (isMetaQuestion(row?.text || '')) {
      if (samples.length < 5) samples.push(String(row?.text || '').slice(0, 120));
      continue;
    }
    kept.push(row);
  }
  return { rows: kept, dropped: input.length - kept.length, samples };
}

/**
 * The answer key grid at the end of a paper, read as a question.
 *
 * "مفتاح الإجابات السريع" followed by rows of "1 أ 11 د 21 أ" is the paper's own key, not a question:
 * it carries many options that are single letters and no answer of its own. Left in, it reaches the
 * editor as a twelve-option question nobody asked, which is exactly what the corpus run reported.
 */
const KEY_GRID_HEADER = /^\s*(?:مفتاح\s+الإجابات|مفتاح\s+الاجابات|جدول\s+الإجابات|جدول\s+الاجابات|answer\s+key|key\s+sheet)\b/iu;

export function isAnswerKeyGrid(row: any): boolean {
  const stem = String(row?.text ?? '').trim();
  if (KEY_GRID_HEADER.test(stem)) return true;
  const options: unknown[] = Array.isArray(row?.options) ? row.options : [];
  if (options.length < 8) return false;
  const letterLike = options.filter(option => {
    const value = String(option ?? '').trim();
    return value.length === 1 && /[أ-يa-dA-D\u0621-\u064A]/u.test(value);
  }).length;
  return letterLike / options.length >= 0.8;
}
