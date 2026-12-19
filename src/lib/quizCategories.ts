/**
 * Display side of the quiz taxonomy.
 *
 * The stored value is the Arabic category itself (see worker/src/quizTaxonomy.ts,
 * which the classifier is held to). This file only decides how a category looks:
 * its English label, its icon key and its gradient. Anything the classifier has
 * not produced yet falls back to a neutral look instead of disappearing.
 */
export const GENERAL_CATEGORY = 'عام';

export interface QuizCategoryLook {
  en: string;
  iconName: string;
  color: string;
}

/** Icon keys that ThreeDIcon actually resolves; unknown keys render an empty box. */
const ICONS = ['support', 'explore', 'fire', 'leaderboard', 'info'] as const;

const GRADIENTS = [
  'from-[#007472] to-[#2AC3BB]',
  'from-[#0f766e] to-[#5eead4]',
  'from-[#EE8361] to-[#F3B79B]',
  'from-amber-500 to-orange-600',
  'from-teal-500 to-emerald-600',
] as const;

const LABELS: Array<{ ar: string; en: string }> = [
  { ar: 'الرياضيات', en: 'Mathematics' },
  { ar: 'الفيزياء والفلك', en: 'Physics & Astronomy' },
  { ar: 'الكيمياء', en: 'Chemistry' },
  { ar: 'الأحياء', en: 'Biology' },
  { ar: 'الطب والصحة', en: 'Medicine & Health' },
  { ar: 'الزراعة والبيئة', en: 'Agriculture & Environment' },
  { ar: 'الهندسة', en: 'Engineering' },
  { ar: 'الحاسوب والبرمجة', en: 'Computing & Programming' },
  { ar: 'الذكاء الاصطناعي والبيانات', en: 'AI & Data' },
  { ar: 'اللغة العربية والأدب', en: 'Arabic Language & Literature' },
  { ar: 'اللغات الأجنبية', en: 'Foreign Languages' },
  { ar: 'التاريخ والجغرافيا', en: 'History & Geography' },
  { ar: 'العلوم الاجتماعية والفلسفة', en: 'Social Sciences & Philosophy' },
  { ar: 'القانون وحقوق الإنسان', en: 'Law & Human Rights' },
  { ar: 'الاقتصاد وإدارة الأعمال', en: 'Economics & Business' },
  { ar: 'العلوم الشرعية والقيم', en: 'Religious Studies & Values' },
  { ar: 'الفنون والتصميم', en: 'Arts & Design' },
];

export const QUIZ_CATEGORY_LOOK: Record<string, QuizCategoryLook> = Object.fromEntries(
  LABELS.map((entry, index) => [entry.ar, {
    en: entry.en,
    iconName: ICONS[index % ICONS.length],
    color: GRADIENTS[index % GRADIENTS.length],
  }]),
);

const FALLBACK_LOOK: QuizCategoryLook = {
  en: '',
  iconName: 'explore',
  color: 'from-[#0f766e] to-[#5eead4]',
};

export function categoryLook(label: string): QuizCategoryLook {
  return QUIZ_CATEGORY_LOOK[label] || FALLBACK_LOOK;
}

/** The label to print: the English name when one exists, otherwise whatever is stored. */
export function categoryLabel(label: string, lang: 'ar' | 'en'): string {
  if (lang === 'ar') return label === GENERAL_CATEGORY ? 'مجلد عام' : label;
  const look = QUIZ_CATEGORY_LOOK[label];
  return look?.en || (label === GENERAL_CATEGORY ? 'General' : label);
}

/** Categories in taxonomy order first, then anything unexpected the data still holds. */
export function orderCategories(labels: string[]): string[] {
  const known = LABELS.map(entry => entry.ar);
  return [...labels].sort((left, right) => {
    const leftIndex = known.indexOf(left);
    const rightIndex = known.indexOf(right);
    if (leftIndex < 0 && rightIndex < 0) return left.localeCompare(right, 'ar');
    if (leftIndex < 0) return 1;
    if (rightIndex < 0) return -1;
    return leftIndex - rightIndex;
  });
}
