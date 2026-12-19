/**
 * The one list of quiz categories.
 *
 * A quiz carries exactly one category, and it has to be a subject a student
 * would actually look for - not a channel ("Cosmo AI"), a provider, or a
 * lecturer's file name. The classifier may only answer with a value from this
 * list; anything else is treated as "could not tell" and the quiz stays عام.
 *
 * Labels are Arabic because the site is Arabic-first and the same string is
 * the stored value, the explore chip, and the mock-exam subject. The English
 * side is display-only, in src/lib/quizCategories.ts.
 */
export const GENERAL_CATEGORY = 'عام';

export const QUIZ_CATEGORIES = [
  'الرياضيات',
  'الفيزياء والفلك',
  'الكيمياء',
  'الأحياء',
  'الطب والصحة',
  'الزراعة والبيئة',
  'الهندسة',
  'الحاسوب والبرمجة',
  'الذكاء الاصطناعي والبيانات',
  'اللغة العربية والأدب',
  'اللغات الأجنبية',
  'التاريخ والجغرافيا',
  'العلوم الاجتماعية والفلسفة',
  'القانون وحقوق الإنسان',
  'الاقتصاد وإدارة الأعمال',
  'العلوم الشرعية والقيم',
  'الفنون والتصميم',
] as const;

export type QuizCategory = (typeof QUIZ_CATEGORIES)[number];

/**
 * English names for the same subjects. The site is Arabic-first but plenty of
 * quizzes are written in English, and a model reading one of those often answers
 * in English; refusing "Veterinary Medicine" because it is not Arabic would leave
 * a correctly-understood quiz unfiled.
 */
const ENGLISH_ALIASES: Record<string, QuizCategory> = {
  mathematics: 'الرياضيات',
  math: 'الرياضيات',
  maths: 'الرياضيات',
  physics: 'الفيزياء والفلك',
  astronomy: 'الفيزياء والفلك',
  chemistry: 'الكيمياء',
  biochemistry: 'الكيمياء',
  biology: 'الأحياء',
  medicine: 'الطب والصحة',
  'medical sciences': 'الطب والصحة',
  health: 'الطب والصحة',
  nursing: 'الطب والصحة',
  veterinary: 'الطب والصحة',
  'veterinary medicine': 'الطب والصحة',
  pharmacy: 'الطب والصحة',
  agriculture: 'الزراعة والبيئة',
  'agricultural sciences': 'الزراعة والبيئة',
  irrigation: 'الزراعة والبيئة',
  environment: 'الزراعة والبيئة',
  'environmental science': 'الزراعة والبيئة',
  engineering: 'الهندسة',
  'computer science': 'الحاسوب والبرمجة',
  computing: 'الحاسوب والبرمجة',
  programming: 'الحاسوب والبرمجة',
  'web development': 'الحاسوب والبرمجة',
  'artificial intelligence': 'الذكاء الاصطناعي والبيانات',
  'data science': 'الذكاء الاصطناعي والبيانات',
  'machine learning': 'الذكاء الاصطناعي والبيانات',
  'arabic language': 'اللغة العربية والأدب',
  'arabic literature': 'اللغة العربية والأدب',
  languages: 'اللغات الأجنبية',
  english: 'اللغات الأجنبية',
  'foreign languages': 'اللغات الأجنبية',
  history: 'التاريخ والجغرافيا',
  geography: 'التاريخ والجغرافيا',
  'social sciences': 'العلوم الاجتماعية والفلسفة',
  psychology: 'العلوم الاجتماعية والفلسفة',
  sociology: 'العلوم الاجتماعية والفلسفة',
  philosophy: 'العلوم الاجتماعية والفلسفة',
  law: 'القانون وحقوق الإنسان',
  'human rights': 'القانون وحقوق الإنسان',
  economics: 'الاقتصاد وإدارة الأعمال',
  business: 'الاقتصاد وإدارة الأعمال',
  management: 'الاقتصاد وإدارة الأعمال',
  accounting: 'الاقتصاد وإدارة الأعمال',
  'religious studies': 'العلوم الشرعية والقيم',
  islamic: 'العلوم الشرعية والقيم',
  arts: 'الفنون والتصميم',
  design: 'الفنون والتصميم',
};

/**
 * Keyword rules, applied only to the model's own answer when it is not an exact
 * label - never to the quiz text. A model that understood "Veterinary Medicine"
 * and said so gets filed under medicine instead of being discarded.
 */
const KEYWORD_RULES: Array<{ match: string[]; category: QuizCategory }> = [
  { match: ['ذكاء اصطناعي', 'تعلم الالي', 'بيانات', 'artificial intelligence', 'machine learning', 'data science'], category: 'الذكاء الاصطناعي والبيانات' },
  { match: ['برمج', 'حاسوب', 'حاسب الي', 'computer', 'programming', 'software', 'web'], category: 'الحاسوب والبرمجة' },
  { match: ['اقتصاد', 'محاسب', 'اداره اعمال', 'business', 'economic', 'accounting', 'management'], category: 'الاقتصاد وإدارة الأعمال' },
  { match: ['بيطري', 'طب', 'تمريض', 'صيدل', 'صحه', 'تشريح', 'فسيولوج', 'medic', 'veterinar', 'nurs', 'pharmac', 'health', 'anatom', 'physiolog', 'endocrin', 'hormon', 'patholog', 'dental', 'surg', 'pediatr', 'biostat'], category: 'الطب والصحة' },
  { match: ['زراع', 'محاصيل', 'تربه', 'بيئه', 'agricultur', 'irrigat', 'environ'], category: 'الزراعة والبيئة' },
  { match: ['كيمياء', 'chem'], category: 'الكيمياء' },
  { match: ['فيزياء', 'فلك', 'physic', 'astronom'], category: 'الفيزياء والفلك' },
  { match: ['احياء', 'biolog'], category: 'الأحياء' },
  { match: ['رياضيات', 'تفاضل', 'جبر', 'math'], category: 'الرياضيات' },
  { match: ['هندسه', 'engineer'], category: 'الهندسة' },
  { match: ['قانون', 'حقوق', 'law', 'legal'], category: 'القانون وحقوق الإنسان' },
  { match: ['تاريخ', 'جغرافيا', 'history', 'geograph'], category: 'التاريخ والجغرافيا' },
  { match: ['فلسفه', 'علم نفس', 'اجتماع', 'philosoph', 'psycholog', 'sociolog'], category: 'العلوم الاجتماعية والفلسفة' },
  { match: ['شريعه', 'فقه', 'دين', 'اسلام', 'religio'], category: 'العلوم الشرعية والقيم' },
  { match: ['عربي', 'ادب', 'بلاغ', 'نحو', 'arabic'], category: 'اللغة العربية والأدب' },
  { match: ['انجليزي', 'لغه', 'لغات', 'english', 'language'], category: 'اللغات الأجنبية' },
  { match: ['فن', 'تصميم', 'art', 'design'], category: 'الفنون والتصميم' },
];

const GENERAL_SKELETONS = new Set(['عام', 'عامه', 'general', 'other', 'none', 'unknown', 'غير محدد']);

/** Values that were stored before the taxonomy existed, mapped to where they belong. */
const LEGACY_CATEGORY_ALIASES: Record<string, QuizCategory> = {
  'برمجة وتقنية': 'الحاسوب والبرمجة',
  'برمجة': 'الحاسوب والبرمجة',
  'ذكاء اصطناعي': 'الذكاء الاصطناعي والبيانات',
  'Meat Control': 'الطب والصحة',
  'veterinary': 'الطب والصحة',
};

/** Arabic text arrives with and without diacritics and with stray spacing; compare on the skeleton. */
function skeleton(value: string): string {
  return value
    .normalize('NFKC')
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[إأآا]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/[^\p{L}\p{N} ]/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .toLocaleLowerCase();
}

const CATEGORY_BY_SKELETON = new Map<string, QuizCategory>(
  QUIZ_CATEGORIES.map(category => [skeleton(category), category]),
);

const ALIAS_BY_SKELETON = new Map<string, QuizCategory>(
  Object.entries(LEGACY_CATEGORY_ALIASES).map(([from, to]) => [skeleton(from), to]),
);

/**
 * The category the classifier meant, or null when it is not one we can file.
 * Null is the honest answer for "عام" too: the caller decides what to store,
 * so a quiz the model could not place is never recorded as if it had been.
 */
export function normalizeCategory(raw: unknown): QuizCategory | null {
  if (typeof raw !== 'string') return null;
  const key = skeleton(raw);
  if (!key) return null;
  const direct = CATEGORY_BY_SKELETON.get(key);
  if (direct) return direct;
  const alias = ALIAS_BY_SKELETON.get(key) || ALIAS_BY_SKELETON.get(key.replace(/^the /, ''));
  if (alias) return alias;
  const english = ENGLISH_ALIASES[key] || ENGLISH_ALIASES[key.replace(/^the /, '')];
  if (english) return english;
  // "عام" is the model saying it could not tell; it must never be keyword-matched into a subject.
  if (GENERAL_SKELETONS.has(key)) return null;
  for (const rule of KEYWORD_RULES) {
    if (rule.match.some(word => key.includes(skeleton(word)))) return rule.category;
  }
  // "التصنيف: الرياضيات" and similar wrappers from a chatty model.
  for (const [candidate, category] of CATEGORY_BY_SKELETON) {
    if (key === candidate || key.endsWith(` ${candidate}`) || key.startsWith(`${candidate} `)) return category;
  }
  return null;
}

/** True when a stored category is a real subject (not the unclassified placeholder). */
export function isRealCategory(raw: unknown): boolean {
  return normalizeCategory(raw) !== null;
}

/**
 * Tags are for finding, so they must stay short, stable and readable. A tag
 * equal to the category adds nothing, and an essay of a tag is a paragraph in
 * a chip, so both are dropped rather than trimmed into nonsense.
 */
export function sanitizeTags(raw: unknown, category: string | null = null, max = 4): string[] {
  const list = Array.isArray(raw) ? raw : typeof raw === 'string' ? raw.split(/[,،\n]/) : [];
  const categoryKey = category ? skeleton(category) : '';
  const out: string[] = [];
  const seen = new Set<string>();
  for (const item of list) {
    if (typeof item !== 'string') continue;
    const tag = item.replace(/^#+/, '').replace(/\s+/g, ' ').trim().slice(0, 30);
    if (tag.length < 2) continue;
    if (tag.split(' ').length > 3) continue;
    const key = skeleton(tag);
    if (!key || seen.has(key) || key === categoryKey) continue;
    seen.add(key);
    out.push(tag);
    if (out.length >= max) break;
  }
  return out;
}

/** The instruction block every classification prompt shares, so the list has one home. */
export function taxonomyInstruction(): string {
  return [
    'التصنيفات المتاحة (اختر واحداً فقط، بنفس النص حرفياً):',
    ...QUIZ_CATEGORIES.map(category => `- ${category}`),
    `- ${GENERAL_CATEGORY} (فقط عندما لا يكفي العنوان والوصف والأسئلة لتحديد مجال دراسي واحد)`,
  ].join('\n');
}
