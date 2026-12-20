const ARABIC_MARKS = /[\u064B-\u065F\u0670\u0640]/gu;
const ARABIC_ALEF = /[أإآٱ]/gu;
const ARABIC_YA = /[ىئ]/gu;
const DIGIT_MAP: Record<string, string> = {
  '٠': '0', '١': '1', '٢': '2', '٣': '3', '٤': '4', '٥': '5', '٦': '6', '٧': '7', '٨': '8', '٩': '9',
  '۰': '0', '۱': '1', '۲': '2', '۳': '3', '۴': '4', '۵': '5', '۶': '6', '۷': '7', '۸': '8', '۹': '9',
};

// Arabic script has no capitalization. These common proper names and geographic labels are checked
// as whole normalized phrases; Latin names are found from internal capitals below.
const ARABIC_ENTITY_TERMS = [
  'أسوان', 'النيل', 'نهر النيل', 'بحيرة ناصر', 'ناصر', 'بحيرة النوبة', 'النوبة', 'السودان', 'مصر',
  'الخليج العربي', 'الخليج الفارسي', 'الخليج', 'خليج', 'البحر الأحمر', 'البحر المتوسط', 'البحر الميت',
  'بحر قزوين', 'نهر الفرات', 'نهر دجلة', 'نهر الكونغو', 'نهر الأمازون', 'النيل الأزرق', 'النيل الأبيض',
  'القاهرة', 'الإسكندرية', 'الخرطوم', 'أفريقيا', 'آسيا', 'أوروبا', 'أمريكا', 'أستراليا', 'الشرق الأوسط',
  'شمال أفريقيا', 'جنوب أفريقيا', 'شرق أفريقيا', 'غرب أفريقيا', 'شرق آسيا', 'جنوب آسيا', 'وسط آسيا',
  'القرن الأفريقي', 'البحر العربي', 'المحيط الأطلسي', 'المحيط الهادئ', 'المحيط الهندي',
  'المحيط المتجمد الشمالي', 'المحيط المتجمد الجنوبي', 'قناة السويس', 'سيناء', 'الصحراء الكبرى',
  'جبال الألب', 'جبال الهيمالايا', 'الهيمالايا', 'جبل إيفرست', 'إيفرست', 'البرازيل', 'الصين', 'الهند',
  'الولايات المتحدة', 'المملكة المتحدة', 'فرنسا', 'روسيا', 'اليابان', 'إندونيسيا', 'اليمن', 'إثيوبيا',
  'أوغندا', 'تنزانيا', 'جنوب السودان', 'إسرائيل', 'فلسطين', 'العراق', 'تركيا', 'ليبيا', 'تونس',
  'الجزائر', 'المغرب', 'موريتانيا', 'تشاد', 'السنغال', 'نيجيريا', 'غانا', 'كينيا', 'الصومال',
  'أرض الصومال', 'إريتريا', 'جوبا', 'بحيرة فيكتوريا', 'بحيرة تانا', 'سد النهضة', 'السد العالي',
  'سد أسوان', 'شبه الجزيرة العربية', 'شبه جزيرة سيناء', 'بحر الشمال', 'بحر البلطيق',
  'بحر الصين الجنوبي', 'بحر الصين الشرقي', 'بحر اليابان', 'خليج عدن', 'خليج عمان', 'خليج العقبة',
  'خليج السويس', 'خليج المكسيك', 'خليج البنغال', 'خليج غينيا', 'خليج كاليفورنيا', 'مدغشقر',
  'جرينلاند', 'أيسلندا', 'أيرلندا', 'بريطانيا', 'الأنديز', 'جبال روكي', 'جبال أطلس', 'جبال الأطلس',
  'الأطلس', 'نهر المسيسيبي', 'نهر الدانوب', 'نهر الغانج', 'نهر السند', 'بحيرة بايكال',
  'بحيرة سوبيريور', 'الأمم المتحدة', 'الاتحاد الأوروبي', 'منظمة الصحة العالمية', 'البنك الدولي',
  'اليونسكو', 'جامعة الدول العربية', 'منظمة التجارة العالمية',
];
const MONTHS = new Set([
  'january', 'february', 'march', 'april', 'may', 'june', 'july', 'august', 'september', 'october',
  'november', 'december', 'jan', 'feb', 'mar', 'apr', 'jun', 'jul', 'aug', 'sep', 'sept', 'oct', 'nov', 'dec',
  'يناير', 'فبراير', 'مارس', 'أبريل', 'ابريل', 'مايو', 'يونيو', 'يونيه', 'يوليو', 'يوليه', 'أغسطس',
  'اغسطس', 'سبتمبر', 'أكتوبر', 'اكتوبر', 'نوفمبر', 'ديسمبر',
]);
const COMMON_CAPITALIZED = new Set([
  'A', 'An', 'The', 'This', 'That', 'These', 'Those', 'What', 'Which', 'Who', 'When', 'Where', 'Why', 'How',
  'Is', 'Are', 'Was', 'Were', 'Do', 'Does', 'Did', 'In', 'On', 'At', 'By', 'For', 'From', 'To', 'Of', 'And',
  'Or', 'But', 'As', 'If', 'It', 'Its', 'He', 'She', 'They', 'We', 'I', 'True', 'False', 'Question', 'Answer',
  'Explanation', 'Option', 'None', 'All', 'Correct', 'Choose', 'Select', 'According', 'Based', 'Which',
  'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
  'November', 'December', 'Jan', 'Feb', 'Mar', 'Apr', 'Jun', 'Jul', 'Aug', 'Sep', 'Sept', 'Oct', 'Nov', 'Dec',
]);

/**
 * Unit spellings that name the same unit, so a question is not rejected because the model wrote
 * `كيلومتر` where the source wrote `كيلومترات`, or `كم` where it wrote `كيلومتر`. Every pattern runs
 * against one normalized word, and the canonical name is what gets compared.
 */
const UNIT_CANON: Array<[string, RegExp]> = [
  ['percent', /^(?:%|٪|percent(?:age)?|per\s*cent|بالمئه|في\s*المئه|المئه)$/u],
  ['km', /^(?:km|kilometers?|kilometres?|كيلومتر(?:ات|ا|ين)?|كم)$/u],
  ['m', /^(?:m|meters?|metres?|متر(?:ات|ا|ين)?|م)$/u],
  ['cubic', /^(?:cubic|km3|m3|مكعب(?:ه|ا)?)$/u],
  ['billion', /^(?:billion|billions|مليار(?:ات|ا)?)$/u],
  ['million', /^(?:million|millions|مليون(?:ات|ا)?)$/u],
  ['thousand', /^(?:thousand|thousands|الف|الاف)$/u],
  ['ton', /^(?:tons?|tonnes?|طن(?:ان|ا)?)$/u],
  ['kg', /^(?:kg|kgs|kilograms?|كيلوغرام(?:ات|ا)?|كجم)$/u],
  ['g', /^(?:g|grams?|غرام(?:ات|ا)?|جرام(?:ات)?)$/u],
  ['liter', /^(?:liters?|litres?|لتر(?:ات|ا)?)$/u],
  ['ft', /^(?:ft|feet|foot|قدم(?:ا)?)$/u],
  ['degree', /^(?:degrees?|°c|°f|درجه|درجات)$/u],
  ['year', /^(?:years?|سنه|سنوات)$/u],
  ['day', /^(?:days?|يوم|ايام)$/u],
];

/** The unit words the numeric scan will try to attach to a number. Kept explicit so a stray word is never read as a unit. */
const MEASURED_UNITS = String.raw`%|٪|percent(?:age)?|per\s+cent|kilometers?|kilometres?|km|meters?|metres?|m|billion|billions|million|millions|cubic|km3|m3|km²|m²|feet|foot|ft|degrees?|°c|°f|tons?|tonnes?|kg|g|liters?|litres?|كيلومتر(?:ات|ا|ًا)?|كم|متر(?:\s+مكعب(?:ا|ًا)?|ات|ا|ًا)?|مليارات?|ملايين?|مليار(?:ا|ًا)?|مليون(?:ا|ًا)?|طن(?:ان|ا|ًا)?|كيلوجرام(?:ات|ا)?|لتر(?:ات|ا)?|درجة|درجات|سنة|سنوات|يوم|أيام|بالمئة|في\s+المئة|المئة`;

export function normalizeGroundingText(value: unknown): string {
  return String(value ?? '')
    .normalize('NFKC')
    .replace(/[٠-٩۰-۹]/gu, digit => DIGIT_MAP[digit] || digit)
    .replace(ARABIC_MARKS, '')
    .replace(ARABIC_ALEF, 'ا')
    .replace(ARABIC_YA, 'ي')
    .replace(/[ؤ]/gu, 'و')
    .toLocaleLowerCase()
    .replace(/[٪]/gu, '%')
    .replace(/[‐‑‒–—]/gu, '-')
    .replace(/\s+/gu, ' ')
    .trim();
}

/**
 * `%` used to sit inside the token class, which made `25%` a single token and left the bare unit `%`
 * unfindable — so every question containing a percentage was rejected, on every document. Tokens are
 * letters and digits only; a percentage is a number plus the `percent` unit below.
 */
function tokens(value: string): string[] {
  return value.match(/[\p{L}\p{N}³²]+(?:[-'][\p{L}\p{N}]+)*/gu) || [];
}

/**
 * A number is visible even when Arabic text is glued to it: the source writes `و47.7 مليار`, and a
 * lookbehind that rejected any preceding letter made that number invisible to every later check.
 */
function numberTokens(value: string): string[] {
  return value.match(/(?<![\p{N}])\d+(?:[.,]\d+)*(?:\s*(?:%|٪))?(?![\p{N}])/gu) || [];
}

function numberCore(value: string): string {
  return value.replace(/\s*(?:%|٪)$/u, '').replace(/,/gu, '.');
}

function phraseInSource(sourceTokens: string[], phrase: string): boolean {
  const wanted = tokens(phrase);
  if (!wanted.length) return false;
  for (let i = 0; i <= sourceTokens.length - wanted.length; i += 1) {
    if (wanted.every((token, offset) => sourceTokens[i + offset] === token)) return true;
  }
  return false;
}

function canonicalUnit(word: string): string | null {
  const value = normalizeGroundingText(word).replace(/\s+/gu, ' ').trim();
  if (!value) return null;
  for (const [canon, pattern] of UNIT_CANON) if (pattern.test(value)) return canon;
  return null;
}

/** Every canonical unit the source can name, from the unit words themselves and from the numbers they follow. */
function sourceUnits(source: string): Set<string> {
  const found = new Set<string>();
  for (const token of tokens(source)) {
    const canon = canonicalUnit(token);
    if (canon) found.add(canon);
  }
  for (const unit of measuredUnits(source)) {
    for (const word of unit.split(/\s+/u)) {
      const canon = canonicalUnit(word);
      if (canon) found.add(canon);
    }
  }
  return found;
}

/** The unit word attached to each number in the text, e.g. `كيلومترات` in `7 كيلومترات`. */
function measuredUnits(value: string): string[] {
  const units: string[] = [];
  const pattern = new RegExp(String.raw`\d+(?:[.,]\d+)*\s*(?:${MEASURED_UNITS})`, 'gu');
  for (const match of value.match(pattern) || []) {
    const unit = match.replace(/^\d+(?:[.,]\d+)*/u, '').trim();
    if (unit) units.push(unit);
  }
  return units;
}

export interface NumberUnitPair {
  number: string;
  units: string[];
}

/**
 * Which unit each number carries, so `169 كيلومتر` cannot pass on a source that says
 * `169 مليار متر مكعب` just because the document mentions kilometres elsewhere.
 */
function numberUnitPairs(value: string): NumberUnitPair[] {
  const pattern = new RegExp(String.raw`(\d+(?:[.,]\d+)*)\s*((?:${MEASURED_UNITS}))`, 'gu');
  const pairs: NumberUnitPair[] = [];
  for (const match of value.matchAll(pattern)) {
    const units = match[2]
      .split(/\s+/u)
      .map(canonicalUnit)
      .filter((unit): unit is string => Boolean(unit));
    if (units.length) pairs.push({ number: numberCore(match[1]), units: [...new Set(units)] });
  }
  return pairs;
}

/** The units the source attaches to each of its numbers, keyed by the number itself. */
function sourceNumberUnits(source: string): Map<string, Set<string>> {
  const map = new Map<string, Set<string>>();
  for (const pair of numberUnitPairs(source)) {
    const existing = map.get(pair.number) || new Set<string>();
    for (const unit of pair.units) existing.add(unit);
    map.set(pair.number, existing);
  }
  return map;
}

function entitiesIn(value: string): string[] {
  const normalized = normalizeGroundingText(value);
  const entities: string[] = [];
  for (const candidate of ARABIC_ENTITY_TERMS) {
    const term = normalizeGroundingText(candidate);
    if (phraseInSource(tokens(normalized), term)) entities.push(term);
  }
  const valueTokens = tokens(normalized);
  const capitalized = value.match(/\b[A-Z][a-z]+(?:['’-][A-Z]?[a-z]+)*/gu) || [];
  for (const word of capitalized) {
    if (COMMON_CAPITALIZED.has(word)) continue;
    const position = value.indexOf(word);
    const before = value.slice(0, position).trimEnd();
    const entity = normalizeGroundingText(word);
    // Sentence- and option-initial title case is ambiguous; treat it as an entity only if it is in
    // the explicit place-name catalog or follows a named-entity cue. Internal capitalized words pass.
    const catalogued = ARABIC_ENTITY_TERMS.map(normalizeGroundingText).includes(entity);
    const afterCue = /(?:city|river|lake|sea|gulf|mountain|country|province|state|island|strait|canal|dam|mount|desert|ocean|bay|peninsula|capital|مدينة|نهر|بحيرة|بحر|خليج|جبل|دولة|بلد|محافظة|ولاية|جزيرة|مضيق|قناة|سد|صحراء|محيط|عاصمة)\s+$/iu.test(before);
    if ((!before || /[.!?؟;:\n]\s*$/u.test(before) || /(?:^|\s)[A-D][.)]\s*$/u.test(before)) && !catalogued && !afterCue) continue;
    if (MONTHS.has(entity)) {
      const monthAt = valueTokens.indexOf(entity);
      const precedingNumber = monthAt > 0 && /^\d+$/u.test(valueTokens[monthAt - 1]);
      const followingNumber = monthAt >= 0 && /^\d{4}$/u.test(valueTokens[monthAt + 1] || '');
      if (precedingNumber || followingNumber) continue;
    }
    entities.push(entity);
  }
  return [...new Set(entities)];
}

export interface FieldTerms {
  numbers: string[];
  pairs: NumberUnitPair[];
  units: string[];
  entities: string[];
}

/**
 * What a single field claims about the source: the numbers and dates it asserts, the units those
 * numbers carry, and the named entities it names.
 */
function termsInField(value: unknown): FieldTerms {
  const raw = String(value ?? '');
  const normalized = normalizeGroundingText(raw);
  const numbers = numberTokens(normalized).map(numberCore);
  const pairs = numberUnitPairs(normalized);
  // Unit words with no number attached ("بالمتر") are checked against the document's units alone.
  const units = measuredUnits(normalized)
    .flatMap(unit => unit.split(/\s+/u))
    .map(canonicalUnit)
    .filter((unit): unit is string => Boolean(unit));
  const entities = [...entitiesIn(raw)];
  for (const token of tokens(normalized)) if (MONTHS.has(token)) numbers.push(token);
  return {
    numbers: [...new Set(numbers.filter(Boolean))],
    pairs,
    units: [...new Set(units.filter(Boolean))],
    entities: [...new Set(entities.filter(Boolean))],
  };
}

export type GroundingDrop = { index: number; token: string; field?: 'stem' | 'answer' };

/**
 * Filter questions on exact source support for each number, unit and entity.
 *
 * Only what the question *asserts* is checked: the stem and the correct answer. A distractor is a
 * false option by definition, so requiring it to appear in the source rejected every faithful
 * question that carried a plausible wrong choice — which is most of them. Options and the model's
 * own explanation are not claims about the source and are not checked.
 */
export function filterGroundedQuestions<T extends Record<string, any>>(
  questions: T[],
  transcript: string,
): { questions: T[]; dropped: GroundingDrop[] } {
  const source = normalizeGroundingText(transcript);
  const sourceTokens = tokens(source);
  const sourceNumbers = new Set(numberTokens(source).map(numberCore));
  const sourceUnitSet = sourceUnits(source);
  const sourcePairs = sourceNumberUnits(source);
  const kept: T[] = [];
  const dropped: GroundingDrop[] = [];
  questions.forEach((question, index) => {
    const fields: Array<{ field: 'stem' | 'answer'; terms: FieldTerms }> = [
      { field: 'stem', terms: termsInField(question?.text) },
      { field: 'answer', terms: termsInField(question?.correctAnswer) },
    ];
    // An essay's model answer is prose the model wrote, not a quotation of one fact, so it is held
    // to its numbers and units but not to a named-entity catalog that cannot cover his subjects.
    if (String(question?.type ?? '') === 'essay') fields.pop();
    const unsupported: GroundingDrop[] = [];
    for (const { field, terms } of fields) {
      const bad = [
        ...terms.numbers.filter(number => /^\d/u.test(number) ? !sourceNumbers.has(number) : !phraseInSource(sourceTokens, number)),
        ...terms.pairs.flatMap(pair => {
          const sourceUnitsForNumber = sourcePairs.get(pair.number);
          // The source says what unit it meant for this number: hold the question to it. When the
          // source never attaches a unit to that number, accept any unit the document does use.
          if (sourceUnitsForNumber && sourceUnitsForNumber.size) {
            return pair.units.filter(unit => !sourceUnitsForNumber.has(unit));
          }
          return pair.units.filter(unit => !sourceUnitSet.has(unit));
        }),
        ...terms.units.filter(unit => !sourceUnitSet.has(unit)),
        ...terms.entities.filter(entity => !phraseInSource(sourceTokens, entity)),
      ];
      for (const token of [...new Set(bad)]) unsupported.push({ index: index + 1, token, field });
    }
    if (unsupported.length) dropped.push(...unsupported);
    else kept.push(question);
  });
  return { questions: kept, dropped };
}

export interface EmptyGenerationCoverage {
  sectionCount: number;
  sectionsProcessed: number;
  sectionsFailed: number;
  /** Parts the read went through that came back with no usable question of their own. */
  sectionsEmpty?: number;
  questionsProposed: number;
  droppedByReason: {
    tooFewOptions: number;
    unresolvableAnswerKey: number;
    unsupportedGrounding: number;
    duplicates: number;
  };
}

/**
 * The empty-generation 502 used to be one sentence with no numbers, so a reader could not tell
 * whether the model returned nothing, the grounding guard dropped everything, or every section
 * failed. This turns the pipeline's own counters into one plain Arabic sentence plus a machine
 * reason, so the next failure explains itself.
 */
export function describeEmptyGeneration(coverage: EmptyGenerationCoverage): { reason: string; sentence: string } {
  const { sectionCount, sectionsFailed, sectionsEmpty, questionsProposed, droppedByReason } = coverage;
  const parts = sectionCount === 1 ? 'جزء واحد' : `${sectionCount} أجزاء`;
  if (!sectionCount) {
    return {
      reason: 'no_sections',
      sentence: 'لم نجد في الملف أجزاء قابلة للتحليل، فلم تُرسل أي أسئلة إلى النموذج.',
    };
  }
  if (sectionsFailed === sectionCount) {
    return {
      reason: 'sections_failed',
      sentence: `قسّمنا الملف إلى ${parts} وحاولنا كل جزء مرتين، وفشل تحليل كل الأجزاء.`,
    };
  }
  if (!questionsProposed) {
    return {
      reason: 'model_returned_nothing',
      sentence: `قسّمنا الملف إلى ${parts} وطلبنا الأسئلة منها، فلم يُرجع النموذج أي سؤال.`,
    };
  }
  const reasons: string[] = [];
  if (droppedByReason.unsupportedGrounding) reasons.push(`${droppedByReason.unsupportedGrounding} لأن أرقامها أو أسماءها غير موجودة في نص الملف`);
  if (droppedByReason.unresolvableAnswerKey) reasons.push(`${droppedByReason.unresolvableAnswerKey} لأن مفتاح الإجابة لا يطابق أي خيار`);
  if (droppedByReason.tooFewOptions) reasons.push(`${droppedByReason.tooFewOptions} لأن خياراتها أقل من خيارين`);
  if (droppedByReason.duplicates) reasons.push(`${droppedByReason.duplicates} لأنها مكررة`);
  const failed = sectionsFailed ? ` وفشل تحليل ${sectionsFailed} من ${sectionCount}.` : '';
  const empty = sectionsEmpty ? ` ورجع ${sectionsEmpty} من ${sectionCount} بلا أي سؤال.` : '';
  const list = reasons.length ? `واستُبعدت كلها: ${reasons.join('، ')}.` : 'واستُبعدت كلها.';
  return {
    reason: sectionsFailed === sectionCount ? 'sections_failed' : 'all_dropped',
    sentence: `اقترح النموذج ${questionsProposed} سؤالًا من ${parts}، ${list}${failed}${empty}`,
  };
}
