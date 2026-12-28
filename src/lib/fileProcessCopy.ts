/**
 * Copy for the dedicated file-process page.
 *
 * Extraction and generation are separate doors: extraction reads the
 * questions already in the file (answers from the file only), generation
 * writes new questions from the file's explanation. Every title, progress
 * line, result summary and error on that page names the door the member
 * actually chose — a generation run must never be told «مفيش أسئلة اتقرأت»
 * (no questions were read), and an extraction run must never be told the
 * questions were generated.
 */

export type FileProcessMode = 'literal' | 'generate';

export type FileProcessSourceKind = 'file' | 'image';

export function fileModeTitle(mode: FileProcessMode, isAr: boolean, sourceKind: FileProcessSourceKind = 'file'): string {
  if (sourceKind === 'image') {
    if (mode === 'generate') {
      return isAr ? 'توليد أسئلة جديدة من محتوى الصورة' : 'Generate new questions from the image';
    }
    return isAr ? 'استخراج الأسئلة الموجودة في الصورة' : 'Extract the questions in the image';
  }
  if (mode === 'generate') {
    return isAr ? 'توليد أسئلة جديدة من شرح الملف' : 'Generate new questions from the file';
  }
  return isAr ? 'استخراج الأسئلة الموجودة في الملف' : 'Extract the questions in the file';
}

export function fileModeDescription(mode: FileProcessMode, isAr: boolean, sourceKind: FileProcessSourceKind = 'file'): string {
  if (sourceKind === 'image') {
    return mode === 'generate'
      ? (isAr
        ? 'بنقرأ محتوى الصورة ونكتب أسئلة جديدة منه — أسئلة مولّدة، مش منقولة من الصورة، ومش محتاجة أسئلة جاهزة فيها.'
        : 'We read the image and write new questions from it — generated questions, not copied from the image, and no ready-made questions need to be in it.')
      : (isAr
        ? 'بنستخرج الأسئلة الموجودة أصلًا في الصورة زي ما هي، والإجابات منها فقط — من غير أي توليد أو إجابات مخترعة.'
        : 'We extract the questions already in the image as they are, with answers from it only — nothing generated, no invented answers.');
  }
  if (mode === 'generate') {
    return isAr
      ? 'بنقرأ شرح الملف ونكتب أسئلة جديدة منه — أسئلة مولّدة، مش منقولة من الملف، ومش محتاجة أسئلة جاهزة جواه.'
      : 'We read the file\u2019s explanation and write new questions from it \u2014 generated questions, not copied from the file, and no ready-made questions need to be inside it.';
  }
  return isAr
    ? 'بنستخرج الأسئلة الموجودة أصلًا في الملف زي ما هي، والإجابات من الملف نفسه فقط — من غير أي توليد أو إجابات مخترعة.'
    : 'We extract the questions already in the file as they are, with answers from the file itself only \u2014 nothing generated, no invented answers.';
}

export function fileStartLabel(mode: FileProcessMode, isAr: boolean, sourceKind: FileProcessSourceKind = 'file'): string {
  if (mode === 'generate') {
    return sourceKind === 'image'
      ? (isAr ? 'حلّل الصورة وولّد الأسئلة' : 'Analyse the image and generate questions')
      : (isAr ? 'حلّل الملف وولّد الأسئلة' : 'Analyse the file and generate questions');
  }
  return isAr ? 'استخرج الأسئلة الموجودة فقط' : 'Extract the existing questions only';
}

export function fileProgressTitle(mode: FileProcessMode | null, isAr: boolean): string {
  if (mode === 'generate') {
    return isAr ? 'جاري توليد أسئلة جديدة من شرح الملف...' : 'Generating new questions from the file...';
  }
  if (mode === 'literal') {
    return isAr ? 'جاري استخراج الأسئلة الموجودة في الملف...' : 'Extracting the questions in the file...';
  }
  return isAr ? 'جاري معالجة الملف...' : 'Processing the file...';
}

export function fileResultSummary(
  mode: FileProcessMode | null,
  count: number,
  fileName: string,
  isAr: boolean,
): string {
  const name = fileName.trim();
  if (mode === 'generate') {
    return isAr
      ? `اتولّد ${count} سؤال جديد من شرح ${name ? `«${name}»` : 'الملف'} — أسئلة جديدة مكتوبة من المحتوى، مش منقولة من الملف. راجعهم قبل النشر.`
      : `${count} new questions were generated from ${name ? `\u201C${name}\u201D` : 'the file'} \u2014 written from its content, not copied from it. Review them before publishing.`;
  }
  if (mode === 'literal') {
    return isAr
      ? `اتستخرج ${count} سؤال موجود في ${name ? `«${name}»` : 'الملف'} — الأسئلة والإجابات من الملف نفسه، من غير توليد. راجعهم قبل النشر.`
      : `${count} questions were extracted from ${name ? `\u201C${name}\u201D` : 'the file'} \u2014 questions and answers from the file itself, nothing generated. Review them before publishing.`;
  }
  return isAr
    ? `جهز ${count} سؤال من ${name ? `«${name}»` : 'الملف'}. راجعهم قبل النشر.`
    : `${count} questions are ready from ${name ? `\u201C${name}\u201D` : 'the file'}. Review them before publishing.`;
}

/** Errors that describe the other door's failure, in either language. */
const EXTRACTION_COPY = [
  'مفيش أسئلة اتقرأت',
  'أسئلة اتقرأت',
  'اتقرأت',
  'اتقرأ',
  'تعذر استخراج',
  'لم نجد أسئلة موجودة',
  'لم يتم العثور على أسئلة قابلة للحل',
  'استخراج الأسئلة من الملف',
  'بوضع الاستخراج',
  'no existing questions could be extracted',
  'no written questions could be extracted',
  'could not complete question extraction',
  'extraction returned',
];

const GENERATION_COPY = [
  'مفيش أسئلة جديدة اتولّدت',
  'أسئلة جديدة اتولّدت',
  'محرك التوليد لم يرجع',
  'توليد الأسئلة فشل',
  'generation returned too few',
  'generation engine returned no questions',
];

/** Mode-neutral failures keep their own honest wording in both doors. */
const NEUTRAL_COPY = [
  'تسجيل الدخول',
  'سجّل الدخول',
  'login',
  'sign in',
  'تعذر الاتصال',
  'could not reach',
  'مشغول',
  'الضغط',
  'busy',
  'overloaded',
  'rate limit',
  'الحد اليومي',
];

function containsAny(haystack: string, needles: string[]): boolean {
  const lower = haystack.toLocaleLowerCase();
  return needles.some((needle) => lower.includes(needle.toLocaleLowerCase()));
}

/**
 * The error a file run may show, in the words of the door that was chosen.
 * A raw failure from deeper in the pipeline sometimes describes extraction
 * even when the member asked for generation (and the other way round);
 * that sentence is replaced, never relayed. Neutral failures (sign-in,
 * network, busy engine, daily cap) pass through unchanged.
 */
export function fileProcessErrorMessage(
  mode: FileProcessMode | null,
  raw: string | null | undefined,
  isAr: boolean,
): string {
  const message = String(raw || '').trim();
  if (message && containsAny(message, NEUTRAL_COPY)) return message;

  if (mode === 'generate') {
    if (!message || containsAny(message, EXTRACTION_COPY)) {
      return isAr
        ? 'مفيش أسئلة جديدة اتولّدت من شرح الملف ده. ما اتعملش استخراج بدل التوليد؛ جرّب ملفًا أوضح، أو قلّل عدد الأسئلة وحاول تاني.'
        : 'No new questions were generated from this file. Nothing was extracted instead; try a clearer file, or ask for fewer questions and retry.';
    }
    return message;
  }

  if (mode === 'literal') {
    if (!message || containsAny(message, GENERATION_COPY)) {
      return isAr
        ? 'مفيش أسئلة موجودة اتقرأت من الملف ده بوضع الاستخراج. ما اتولّدش أسئلة بدلها؛ اختر «توليد أسئلة جديدة» بنفسك لو عايز أسئلة من شرح الملف.'
        : 'No existing questions could be read from this file in extraction mode. Nothing was generated instead; choose Generate yourself if you want new questions from the material.';
    }
    return message;
  }

  return message || (isAr
    ? 'تعذر إكمال معالجة الملف. حاول مرة أخرى.'
    : 'Could not finish processing the file. Please try again.');
}
