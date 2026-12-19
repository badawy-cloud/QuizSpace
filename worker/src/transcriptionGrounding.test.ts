import { describe, expect, it } from 'vitest';
import { describeEmptyGeneration, filterGroundedQuestions, normalizeGroundingText } from './transcriptionGrounding';

const transcript = `--- صفحة 1 ---
يقع السد العالي جنوب مدينة أسوان على بعد نحو ٧ كيلومترات.
بدأ التنفيذ في 9 يناير 1960، وحُوّلت المياه في مايو 1964.
تبلغ سعة بحيرة ناصر 169 مليار متر مكعب عند منسوب 183 متراً.
جزء من بحيرة ناصر يمتد إلى السودان باسم بحيرة النوبة.
تبلغ حصة الفيضانات 47.7 مليار متر مكعب، والتخزين الميت نحو 31.6 مليار متر مكعب.
`;

function q(text: string, options: string[] = [], explanation = '') {
  return { text, options, correctAnswer: options[0] || '', explanation };
}

describe('filterGroundedQuestions', () => {
  it('normalizes Arabic digits and spelling marks before matching', () => {
    expect(normalizeGroundingText('أَسْوَان ٧ ۷')).toBe('اسوان 7 7');
    const result = filterGroundedQuestions([q('كم يبعد السد العالي عن أسوان؟', ['٧ كيلومترات'])], transcript);
    expect(result.questions).toHaveLength(1);
    expect(result.dropped).toEqual([]);
  });

  it('keeps paraphrased phrasing when its numbers, dates and named entities are source-grounded', () => {
    const result = filterGroundedQuestions([
      q('متى بدأ تنفيذ السد العالي؟', ['9 يناير 1960'], 'بدأ المشروع في 9 يناير 1960.'),
      q('إلى أي دولة يمتد الجزء الجنوبي من البحيرة؟', ['السودان'], 'يسمى الجزء الممتد بحيرة النوبة.'),
    ], transcript);
    expect(result.questions).toHaveLength(2);
    expect(result.dropped).toEqual([]);
  });

  it('drops unsupported numbers, dates and named entities in the stem and the correct answer', () => {
    const result = filterGroundedQuestions([
      q('ما مقدار السعة؟', ['89.7%'], 'تبلغ السعة 89.7%.'),
      q('متى بُني السد؟', ['15 يناير 1971']),
      q('ما أثر ارتفاع البحر؟', ['الخليج العربي'], 'يرتفع مستوى سطح البحر في الخليج العربي.'),
    ], transcript);
    expect(result.questions).toEqual([]);
    expect(result.dropped.map(row => row.token)).toEqual(expect.arrayContaining([
      '89.7', 'percent', '15', '1971', 'الخليج العربي',
    ]));
  });

  // A distractor is a false option by definition, so requiring it to appear in the source rejected
  // every faithful question that carried a plausible wrong choice. Only the stem and the correct
  // answer are claims about the source.
  it('does not require a distractor to appear in the source', () => {
    const result = filterGroundedQuestions([
      q('ما قيمة التخزين؟', ['169 مليار متر مكعب', '350 مليار متر مكعب']),
    ], transcript);
    expect(result.questions).toHaveLength(1);
    expect(result.dropped).toEqual([]);
  });

  it('keeps a percentage the source states and drops one it does not', () => {
    const source = 'يُخصم بدل النفوق بنسبة 2% من قيمة الحيوان، وبدل آخر بنسبة 25%.';
    const kept = filterGroundedQuestions([q('كم تبلغ نسبة بدل النفوق من قيمة الحيوان؟', ['2%'])], source);
    expect(kept.questions).toHaveLength(1);
    const dropped = filterGroundedQuestions([q('كم تبلغ نسبة بدل النفوق من قيمة الحيوان؟', ['5%'])], source);
    expect(dropped.questions).toEqual([]);
    expect(dropped.dropped.map(row => row.token)).toEqual(['5']);
  });

  it('compares units by meaning, not by spelling', () => {
    const result = filterGroundedQuestions([
      q('كم يبعد السد عن أسوان؟', ['7 كم']),
      q('عند أي منسوب تبلغ السعة القصوى؟', ['183 متر']),
    ], transcript);
    expect(result.questions).toHaveLength(2);
  });

  it('holds a number to the unit the source gave it', () => {
    const result = filterGroundedQuestions([q('كم تبلغ سعة البحيرة؟', ['169 كيلومتر مكعب'])], transcript);
    expect(result.questions).toEqual([]);
    expect(result.dropped.map(row => row.token)).toContain('km');
  });

  it('reads a number that Arabic text is glued to', () => {
    const source = 'وينقسم الحجم إلى 31.6 مليار متر مكعب للتخزين الميت، و47.7 مليارًا لاستقبال الفيضانات.';
    const result = filterGroundedQuestions([q('كم تبلغ حصة استقبال الفيضانات؟', ['47.7 مليار متر مكعب'])], source);
    expect(result.questions).toHaveLength(1);
  });

  it('preserves non-numeric generic distractors that do not introduce a checked entity', () => {
    const result = filterGroundedQuestions([
      q('في أي تاريخ بدأ التنفيذ؟', ['9 يناير 1960', 'في الصيف', 'بعد اكتمال التخطيط']),
    ], transcript);
    expect(result.questions).toHaveLength(1);
    expect(result.dropped).toEqual([]);
  });

  it('reports every offending token once per question and preserves original question indices', () => {
    const result = filterGroundedQuestions([
      q('ما قيمة 999 في باريس؟'),
      q('متى بدأ التنفيذ؟', ['9 يناير 1960']),
    ], transcript);
    expect(result.questions).toHaveLength(1);
    expect(result.dropped).toEqual([
      { index: 1, token: '999', field: 'stem' },
    ]);
  });
});

describe('describeEmptyGeneration', () => {
  const base = {
    sectionCount: 1,
    sectionsProcessed: 1,
    sectionsFailed: 0,
    questionsProposed: 80,
    droppedByReason: { tooFewOptions: 0, unresolvableAnswerKey: 0, unsupportedGrounding: 0, duplicates: 0 },
  };

  it('names the dominant drop reason with its count', () => {
    const result = describeEmptyGeneration({ ...base, droppedByReason: { ...base.droppedByReason, unresolvableAnswerKey: 80 } });
    expect(result.reason).toBe('all_dropped');
    expect(result.sentence).toContain('80');
    expect(result.sentence).toContain('مفتاح الإجابة');
  });

  it('says the model returned nothing when nothing was proposed', () => {
    const result = describeEmptyGeneration({ ...base, questionsProposed: 0 });
    expect(result.reason).toBe('model_returned_nothing');
    expect(result.sentence).toContain('لم يُرجع النموذج أي سؤال');
  });

  it('reports every failed section when none produced questions', () => {
    const result = describeEmptyGeneration({ ...base, sectionsProcessed: 0, sectionsFailed: 1, questionsProposed: 0 });
    expect(result.reason).toBe('sections_failed');
    expect(result.sentence).toContain('فشل تحليل كل الأجزاء');
  });

  it('does not blame the model for a section that threw', () => {
    const result = describeEmptyGeneration({ ...base, sectionsProcessed: 0, sectionsFailed: 1 });
    expect(result.reason).not.toBe('model_returned_nothing');
  });
});
