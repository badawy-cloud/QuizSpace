/**
 * One page per creation source («من ملف و من نص و من كذا كل واحد ليه صفحه
 * لواحدها»). The chooser lives at /create and only lists the methods; every
 * method below is its own route/page with no mode switch inside it:
 *
 *   /create/extract-file    literal extraction from a document
 *   /create/generate-file   new questions generated from a document's شرح
 *   /create/extract-image   literal extraction from an image/scan
 *   /create/generate-image  new questions generated from an image's content
 *   /create/text            generation from pasted text
 *   /create/topic           generation from a typed topic/prompt
 *   /create/manual          write the questions by hand
 *   /create/import          bring ready questions back in (hard-to-read file)
 *
 * Google Drive is not a separate method: it is only a way to attach the file
 * on the two file pages, so it stays inside those pages.
 */

export type CreateMethodSlug =
  | 'extract-file'
  | 'generate-file'
  | 'extract-image'
  | 'generate-image'
  | 'text'
  | 'topic'
  | 'manual'
  | 'import';

export type CreateActiveMode = 'manual' | 'ocr' | 'ai' | 'paste';

export interface CreateMethod {
  slug: CreateMethodSlug;
  titleAr: string;
  titleEn: string;
  hintAr: string;
  hintEn: string;
  /** The QuizCreator panel this page drives. */
  activeMode: CreateActiveMode;
  /** File/image pages only: the one door this page runs, never switchable. */
  extractionMode?: 'literal' | 'generate';
  sourceKind: 'file' | 'image' | 'manual' | null;
  /** File/image pages render the dedicated file-process page head. */
  isFilePage: boolean;
}

export const CREATE_METHODS: CreateMethod[] = [
  {
    slug: 'extract-file',
    titleAr: 'استخراج من ملف',
    titleEn: 'Extract from a file',
    hintAr: 'PDF أو Word فيه الأسئلة والإجابات — بنستخرجها زي ما هي',
    hintEn: 'A PDF or Word file with questions and answers, extracted as they are',
    activeMode: 'ocr',
    extractionMode: 'literal',
    sourceKind: 'file',
    isFilePage: true,
  },
  {
    slug: 'generate-file',
    titleAr: 'توليد من ملف',
    titleEn: 'Generate from a file',
    hintAr: 'ملف شرح PDF أو Word — بنكتب أسئلة جديدة من محتواه',
    hintEn: 'An explanation PDF or Word file — new questions written from it',
    activeMode: 'ocr',
    extractionMode: 'generate',
    sourceKind: 'file',
    isFilePage: true,
  },
  {
    slug: 'extract-image',
    titleAr: 'استخراج من صورة',
    titleEn: 'Extract from an image',
    hintAr: 'صورة أو سكان لورقة عليها أسئلة — بنستخرجها زي ما هي',
    hintEn: 'A photo or scan of a paper with questions, extracted as they are',
    activeMode: 'ocr',
    extractionMode: 'literal',
    sourceKind: 'image',
    isFilePage: true,
  },
  {
    slug: 'generate-image',
    titleAr: 'توليد من صورة',
    titleEn: 'Generate from an image',
    hintAr: 'صورة شرح أو مخطط — بنكتب أسئلة جديدة من محتواها',
    hintEn: 'An explanation image or diagram — new questions written from it',
    activeMode: 'ocr',
    extractionMode: 'generate',
    sourceKind: 'image',
    isFilePage: true,
  },
  {
    slug: 'text',
    titleAr: 'من نص',
    titleEn: 'From text',
    hintAr: 'الصق نصًا دراسيًا وهنولّد أسئلة منه',
    hintEn: 'Paste study text and questions are generated from it',
    activeMode: 'paste',
    sourceKind: null,
    isFilePage: false,
  },
  {
    slug: 'topic',
    titleAr: 'من موضوع',
    titleEn: 'From a topic',
    hintAr: 'اكتب موضوعًا وهنولّد اختبارًا حوله',
    hintEn: 'Type a topic and a quiz is generated around it',
    activeMode: 'ai',
    sourceKind: null,
    isFilePage: false,
  },
  {
    slug: 'manual',
    titleAr: 'يدوي',
    titleEn: 'Manual',
    hintAr: 'اكتب الأسئلة بنفسك من غير ملف',
    hintEn: 'Write the questions yourself, no file needed',
    activeMode: 'manual',
    sourceKind: 'manual',
    isFilePage: false,
  },
  {
    slug: 'import',
    titleAr: 'استيراد أسئلة جاهزة',
    titleEn: 'Import ready questions',
    hintAr: 'الملف صعب القراءة؟ هات الأسئلة من مساعد خارجي والصقها هنا',
    hintEn: 'Hard-to-read file? Bring the questions from an outside assistant',
    activeMode: 'manual',
    sourceKind: null,
    isFilePage: false,
  },
];

const BY_SLUG = new Map(CREATE_METHODS.map((method) => [method.slug, method]));

export function isCreateMethodSlug(value: string | null | undefined): value is CreateMethodSlug {
  return Boolean(value) && BY_SLUG.has(value as CreateMethodSlug);
}

export function createMethodBySlug(slug: string | null | undefined): CreateMethod | null {
  return slug ? BY_SLUG.get(slug as CreateMethodSlug) ?? null : null;
}

/** Canonical clean path for a method, relative to the app base. */
export function canonicalPathForCreateMethod(slug: CreateMethodSlug | null): string {
  return slug ? `create/${slug}` : 'create';
}

function pathParts(value: string): string[] {
  return value.replace(/^#?\/?/, '').split('?')[0].split('/').filter(Boolean);
}

/**
 * The method a location names, or null for the chooser (/create itself and
 * every non-create address). Accepts the clean path, the legacy
 * /dashboard/create/<slug>, the hash forms, and ?method=<slug> on /create.
 * An unknown sub-route under /create is reported by
 * hasUnknownCreateSubRoute so the router can show not-found honestly instead
 * of silently opening the chooser.
 */
export function resolveCreateMethod(
  searchParams: { get(name: string): string | null },
  loc: { pathname: string; hash: string },
): CreateMethod | null {
  const fromQuery = searchParams.get('method');
  if (isCreateMethodSlug(fromQuery)) return BY_SLUG.get(fromQuery) ?? null;

  for (const parts of [pathParts(loc.pathname), pathParts(loc.hash)]) {
    const trimmed = parts[0] === 'quiz-space' ? parts.slice(1) : parts;
    const createAt = trimmed[0] === 'dashboard' && trimmed[1] === 'create'
      ? 1
      : trimmed[0] === 'create'
        ? 0
        : -1;
    if (createAt >= 0 && isCreateMethodSlug(trimmed[createAt + 1])) {
      return BY_SLUG.get(trimmed[createAt + 1] as CreateMethodSlug) ?? null;
    }
  }
  return null;
}

export function hasUnknownCreateSubRoute(loc: { pathname: string; hash: string }): boolean {
  for (const parts of [pathParts(loc.pathname), pathParts(loc.hash)]) {
    const trimmed = parts[0] === 'quiz-space' ? parts.slice(1) : parts;
    const createAt = trimmed[0] === 'dashboard' && trimmed[1] === 'create'
      ? 1
      : trimmed[0] === 'create'
        ? 0
        : -1;
    if (createAt >= 0 && trimmed[createAt + 1] && !isCreateMethodSlug(trimmed[createAt + 1])) {
      return true;
    }
  }
  return false;
}

/**
 * Legacy one-shot hints (home-page cards used to ask for a panel by name).
 * 'ocr' was the combined file page; its card said generation, so it lands on
 * the generate-from-file page. The hint is still read once by QuizCreator.
 */
export function createMethodForLegacyMode(mode: string | null | undefined): CreateMethodSlug | null {
  switch (mode) {
    case 'ocr': return 'generate-file';
    case 'paste': return 'text';
    case 'ai': return 'topic';
    case 'manual': return 'manual';
    default: return null;
  }
}
