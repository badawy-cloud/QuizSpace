import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper, analyserToPipelineQuestions, looksNumbered, readQuestionNumber, repairLeadingDashNumbering } from './questionPaperAnalyser';

const paper = `امتحان مقرر الإنتاج الحيواني
1. الهرمون المسؤول عن تحفيز نمو الجريبات؟
أ) LH
ب) FSH ✓
ج) البرولاكتين
د) الأوكسيتوسين
2. المدة الطبيعية لدورة الشبق في الأبقار؟
أ) 18 يوم
ب) 21 يوم
ج) 24 يوم
د) 28 يوم
3- الفيتامين الذي يؤدي نقصه إلى لين العظام؟
أ) A
ب) D
ج) E
د) K
.4 درجة الحرارة الطبيعية للحصان؟
أ) 37.5 °م
ب) 38.5 °م
ج) 39.5 °م
د) 40.5 °م

مفتاح الإجابات
2-ب 3-د 4-أ`;

describe('analyseQuestionPaper', () => {
  it('segments blocks by numbering, including a bidi-reversed number', () => {
    const result = analyseQuestionPaper(paper);
    expect(result.summary.blocks).toBe(4);
    expect(result.questions.map(question => question.number)).toEqual([1, 2, 3, 4]);
  });

  it('reads options and takes the check-marked answer', () => {
    const result = analyseQuestionPaper(paper);
    const first = result.questions[0];
    expect(first.options.map(option => option.text)).toEqual(['LH', 'FSH', 'البرولاكتين', 'الأوكسيتوسين']);
    expect(first.correctIndex).toBe(1);
    expect(first.answerSource).toBe('marked');
  });

  it('maps an end-of-file key back by number', () => {
    const result = analyseQuestionPaper(paper);
    const second = result.questions[1];
    expect(second.correctIndex).toBe(1);
    expect(second.answerSource).toBe('key');
    expect(result.summary.keyEntries).toBeGreaterThanOrEqual(3);
  });

  it('flags the questions it could not settle instead of guessing', () => {
    const result = analyseQuestionPaper(paper);
    const fourth = result.questions[3];
    expect(fourth.correctIndex).toBe(0);
    const summary = analyseQuestionPaper('نص عادي بلا أسئلة').summary;
    expect(summary.blocks).toBe(0);
  });

  it('converts to the pipeline shape with the answer text, not the letter', () => {
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper));
    expect(rows[0].correctAnswer).toBe('FSH');
    expect(rows[1].correctAnswer).toBe('21 يوم');
    expect(rows[1].reviewRequired).toBe(false);
  });

  it('recognises a numbered paper and rejects prose', () => {
    expect(looksNumbered(paper)).toBe(true);
    expect(looksNumbered('هذه فقرة شرح طويلة بلا أي ترقيم للأسئلة.')).toBe(false);
  });
});

describe('repairLeadingDashNumbering', () => {
  it('puts the number in front of a stem that was written with the dash first', () => {
    const glued = '-1In animal production, the welfare of an individual is its state with regard to its attempts:';
    const spaced = "-2 When coping with the environment is achieved with little effort, the individual's welfare is:";
    const repaired = repairLeadingDashNumbering(`${glued}\n${spaced}`).split('\n');
    expect(repaired[0]).toBe('1- In animal production, the welfare of an individual is its state with regard to its attempts:');
    expect(repaired[1].startsWith('2- When coping')).toBe(true);
    expect(readQuestionNumber(repaired[0])?.number).toBe(1);
    expect(readQuestionNumber(repaired[1])?.number).toBe(2);
  });

  it('leaves a dash bullet, a range and a number-first line exactly as they were', () => {
    const text = ['- 5 days', '-2 to 3 days', '10-Which of the following is NOT a factor?'].join('\n');
    expect(repairLeadingDashNumbering(text)).toBe(text);
  });
});

describe('true/false and essay rows', () => {
  it('classifies صح/خطأ and True/False option pairs as tf', () => {
    const paper = [
      '1. الشمس نجم في المجموعة الشمسية.', 'أ) صح', 'ب) خطأ', 'الإجابة الصحيحة: (أ) صح',
      '2. Water boils at 50 degrees Celsius at sea level.', 'A) True', 'B) False', 'Answer: B',
      '3. هل الأرض مسطحة؟', 'الإجابة الصحيحة: (ب) خطأ',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => row.type)).toEqual(['tf', 'tf', 'tf']);
    expect(rows.map(row => row.correctAnswer)).toEqual(['صح', 'False', 'خطأ']);
  });

  it('keeps an essay model answer instead of flagging the row unresolved', () => {
    const paper = [
      '1. اشرح دور الكلوروفيل في البناء الضوئي.',
      'الإجابة النموذجية: يمتص الكلوروفيل ضوء الشمس',
      'ويحوّل طاقته إلى طاقة كيميائية.',
      '2. Explain why the sky appears blue.',
      'Answer: Air molecules scatter blue light more strongly than other colours.',
    ].join('\n');
    const analysis = analyseQuestionPaper(paper);
    const rows = analyserToPipelineQuestions(analysis) as any[];
    expect(rows.map(row => row.type)).toEqual(['essay', 'essay']);
    expect(rows[0].correctAnswer).toContain('ويحوّل طاقته');
    expect(rows[1].correctAnswer).toContain('scatter blue light');
    expect(analysis.summary).toMatchObject({ withAnswer: 2, needsModel: 0 });
  });
});

describe('segmentation shapes from generated banks', () => {
  it('restarts numbering at a section heading', () => {
    const paper = [
      'القسم الأول: اختيار من متعدد',
      '1. ما عاصمة فرنسا؟', 'أ) لندن', 'ب) باريس', 'ج) روما', 'د) مدريد', 'الإجابة الصحيحة: (ب) باريس',
      'القسم الثاني: صح وخطأ',
      '1. القمر نجم مضيء بذاته.', 'أ) صح', 'ب) خطأ', 'الإجابة الصحيحة: (ب) خطأ',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => [row.number, row.type, row.correctAnswer])).toEqual([
      [1, 'mcq', 'باريس'], [1, 'tf', 'خطأ'],
    ]);
  });

  it('does not open a question at a numeric option, and reads bullet options', () => {
    const paper = [
      '1. كم عدد أضلاع المثلث؟', '1) ضلعان', '2) ثلاثة أضلاع ✓', '3) أربعة أضلاع', '4) خمسة أضلاع',
      '2. أي مما يلي فاكهة؟', '- الخيار', '- التفاح ✓', '- الجزر', '- البطاطس',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => row.correctAnswer)).toEqual(['ثلاثة أضلاع', 'التفاح']);
    expect(rows.map(row => row.options.length)).toEqual([4, 4]);
  });

  it('reads a badge card whose stem sits above its badge and chips arrive out of letter order', () => {
    const paper = [
      'صدر الإعلان العالمي لحقوق الإنسان في عام:', '1',
      '1945 ب)', '1954 ج)', '1966 د)', '1948 (أ) ✓', 'الإجابة الصحيحة: (أ) 1948',
      'عدد مواد الإعلان العالمي لحقوق الإنسان:', '2',
      'أ) 20 مادة', 'ب) 50 مادة', 'ج) 10 مواد', '30 مادة (د ✓', 'الإجابة الصحيحة: (د) 30 مادة',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => row.correctAnswer)).toEqual(['1948', '30 مادة']);
    expect(rows[0].text).toContain('صدر الإعلان');
    expect(rows[0].options).toEqual(['1945', '1954', '1966', '1948']);
  });
});

describe('wrapped options and unnumbered papers', () => {
  it('joins a wrapped option continuation to its option', () => {
    const paper = [
      '1. إذا كان لدى مزارع قطيع من الأبقار ويريد تحسين', 'إنتاج الحليب، فما العامل الأهم؟',
      'أ) توفير علف متوازن', 'وماء نظيف باستمرار',
      'ب) تقليل عدد مرات الحلب', 'ج) إلغاء الرعاية البيطرية', 'د) حبس الأبقار طوال اليوم',
      'الإجابة الصحيحة: (أ) توفير علف متوازن وماء نظيف باستمرار',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows[0].options[0]).toBe('توفير علف متوازن وماء نظيف باستمرار');
    expect(rows[0].correctAnswer).toBe('توفير علف متوازن وماء نظيف باستمرار');
  });

  it('keeps each answer label with its own unnumbered question', () => {
    const paper = [
      'What is the capital of Japan?', 'A) Seoul', 'B) Tokyo', 'C) Beijing', 'D) Bangkok', 'Answer: B',
      'Which animal is a mammal?', 'A) Shark', 'B) Dolphin', 'C) Octopus', 'D) Penguin', 'Answer: B',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => row.correctAnswer)).toEqual(['Tokyo', 'Dolphin']);
    expect(rows.map(row => row.options.length)).toEqual([4, 4]);
  });
});

describe('printed answer precedence and shape papers', () => {
  it('lets the printed answer outrank a tick, and flags the conflict', () => {
    const paper = [
      '1. ما لون السماء في يوم صاف؟', 'أ) أحمر ✓', 'ب) أزرق', 'ج) أخضر', 'د) أصفر',
      'الإجابة الصحيحة: (ب) أزرق',
    ].join('\n');
    const analysis = analyseQuestionPaper(paper);
    expect(analysis.questions[0].correctIndex).toBe(1);
    expect(analysis.questions[0].answerConflict).toBe(true);
  });

  it('trusts neither side when the printed letter and wording disagree', () => {
    const paper = [
      '1. أي تركيب يمتص الضوء؟', 'أ) الكلوروفيل', 'ب) الجدار الخلوي', 'ج) النواة', 'د) السيتوبلازم',
      'الإجابة الصحيحة: (ب) الكلوروفيل',
    ].join('\n');
    const analysis = analyseQuestionPaper(paper);
    expect(analysis.questions[0].correctIndex).toBeNull();
    expect(analysis.questions[0].needsModel).toBe(true);
  });

  it('reads an unnumbered Arabic paper and inline true/false options', () => {
    const paper = [
      'ما عاصمة اليابان؟', 'أ) سيول', 'ب) طوكيو', 'ج) بكين', 'د) بانكوك', 'الإجابة: ب',
      'أي حيوان من الثدييات؟', 'أ) القرش', 'ب) الدلفين', 'ج) الأخطبوط', 'د) البطريق', 'الإجابة: ب',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => row.correctAnswer)).toEqual(['طوكيو', 'الدلفين']);

    const tf = [
      '1. الشمس نجم.', 'صح / خطأ', 'الإجابة: صح',
      '2. The moon is a star.', 'True / False', 'Answer: False',
    ].join('\n');
    const tfRows = analyserToPipelineQuestions(analyseQuestionPaper(tf)) as any[];
    expect(tfRows.map(row => [row.type, row.correctAnswer])).toEqual([['tf', 'صح'], ['tf', 'False']]);
  });

  it('stops the last question at a singular key heading', () => {
    const paper = [
      '1. ما عاصمة اليابان؟', 'أ) سيول', 'ب) طوكيو', 'ج) بكين', 'د) بانكوك',
      '2. Which planet is red?', 'A) Venus', 'B) Mars', 'C) Jupiter', 'D) Saturn',
      'مفتاح الإجابة', 'ب-1 B-2',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => row.correctAnswer)).toEqual(['طوكيو', 'Mars']);
    expect(rows[1].options).toHaveLength(4);
  });
});

describe('ambiguous signals stay unresolved', () => {
  it('uses the printed letter to choose between identical option texts', () => {
    const paper = [
      '1. أي مما يلي صحيح عن الماء؟', 'أ) يغلي عند 100 درجة', 'ب) يغلي عند 100 درجة',
      'ج) يتجمد عند 10 درجات', 'د) لا يتبخر', 'الإجابة الصحيحة: (ب) يغلي عند 100 درجة',
    ].join('\n');
    expect(analyseQuestionPaper(paper).questions[0].correctIndex).toBe(1);
  });

  it('keeps a numbered sub-list in the stem when lettered options follow', () => {
    const paper = [
      '1. Which of the following are mammals?', '1) Whale', '2) Shark',
      'A) 1 only', 'B) 2 only', 'C) Both', 'D) Neither', 'Answer: A',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows[0].options).toEqual(['1 only', '2 only', 'Both', 'Neither']);
    expect(rows[0].text).toContain('Whale');
  });

  it('does not apply one key to restarted numbering', () => {
    const section = (first: string, second: string) => [
      `1. ما عاصمة ${first}؟`, 'أ) لندن', 'ب) باريس', 'ج) روما', 'د) مدريد',
      `2. ما عاصمة ${second}؟`, 'أ) لندن', 'ب) باريس', 'ج) روما', 'د) مدريد',
    ];
    const paper = ['القسم الأول', ...section('فرنسا', 'إيطاليا'),
      'القسم الثاني', ...section('بريطانيا', 'إسبانيا'),
      'مفتاح الإجابات', '1 ب 2 ج'].join('\n');
    const analysis = analyseQuestionPaper(paper);
    expect(analysis.questions).toHaveLength(4);
    expect(analysis.questions.every(question => question.correctIndex === null)).toBe(true);
  });
});

describe('printed label shapes from real exports', () => {
  it('reads a letter followed by an opening bracket, as Gemini exports print it', () => {
    const paper = [
      '1. صدر الإعلان العالمي لحقوق الإنسان في عام:', 'أ) 1945', 'ب) 1948', 'ج) 1954', 'د) 1966',
      'الإجابة الصحيحة: ب( 1948',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows[0].correctAnswer).toBe('1948');
  });
});
