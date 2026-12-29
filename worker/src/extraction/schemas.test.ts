import { describe, expect, it } from 'vitest';
import {
  applyRequestedQuestionCount,
  deriveQuizTitle,
  isGenericQuizTitle,
  normalizeAnswerText,
  normalizeQuestions,
  normalizeTrueFalseOptions,
  titleLooksLikeDocumentLine,
  finalizeQuizTitle,
  titleIsALineOfThePaper,
  questionFingerprint,
  repairGeneratedQuestions,
  repairGeneratedQuestionsDetailed,
  resolveCorrectIndex,
  sourceFileBaseName,
  validateGeneratedQuestions,
  validateStrictQuizPayload,
  isCompleteGeneratedStem,
} from './schemas';
import { extractBalancedJson, parseJson } from './aiPipeline';

describe('worker/src/extraction/schemas: Normalization & Parsing', () => {
  describe('extractBalancedJson & parseJson', () => {
    it('extracts balanced JSON objects and arrays from text', () => {
      const text = 'Some preamble {"key": "value", "list": [1, 2, {"nested": true}]} extra text';
      const extracted = extractBalancedJson(text, text.indexOf('{'));
      expect(extracted).toBe('{"key": "value", "list": [1, 2, {"nested": true}]}');
      expect(JSON.parse(extracted!)).toEqual({ key: 'value', list: [1, 2, { nested: true }] });
    });

    it('returns null on unclosed brackets or strings', () => {
      expect(extractBalancedJson('{"unclosed": [1, 2}', 0)).toBeNull();
      expect(extractBalancedJson('not json', 0)).toBeNull();
    });

    it('parses markdown fenced json blocks correctly', () => {
      const fenced = '```json\n{"questions": [{"text": "Q1"}]}\n```';
      expect(parseJson(fenced)).toEqual({ questions: [{ text: 'Q1' }] });
    });

    it('repairs trailing commas in JSON objects and arrays', () => {
      const trailingCommaJson = 'Leading note {"title": "Test", "questions": [{"number": 1,},],} trailing note';
      const parsed = parseJson(trailingCommaJson);
      expect(parsed.title).toBe('Test');
      expect(parsed.questions).toHaveLength(1);
    });

    it('throws when no valid JSON is found', () => {
      expect(() => parseJson('Just plain unstructured chat text')).toThrow('AI returned invalid JSON.');
    });
  });

  describe('normalizeAnswerText', () => {
    it('normalizes diacritics, punctuation, spacing, and casing', () => {
      expect(normalizeAnswerText('  سُؤَالٌ!  ')).toBe('سؤال');
      expect(normalizeAnswerText('Option (A): TRUE.')).toBe('option a true');
      expect(normalizeAnswerText('   Multiple   Spaces   ')).toBe('multiple spaces');
    });
  });

  describe('normalizeTrueFalseOptions', () => {
    it('harmonizes options to Latin True/False when question is Latin and options are Arabic', () => {
      expect(normalizeTrueFalseOptions('Is the earth round?', ['صح', 'خطأ'])).toEqual(['True', 'False']);
    });

    it('harmonizes options to Arabic صح/خطأ when question is Arabic and options are Latin', () => {
      expect(normalizeTrueFalseOptions('هل الأرض كروية؟', ['True', 'False'])).toEqual(['صح', 'خطأ']);
    });

    it('preserves matching language options', () => {
      expect(normalizeTrueFalseOptions('هل الأرض كروية؟', ['صح', 'خطأ'])).toEqual(['صح', 'خطأ']);
      expect(normalizeTrueFalseOptions('Is earth round?', ['True', 'False'])).toEqual(['True', 'False']);
    });
  });

  describe('resolveCorrectIndex', () => {
    const options = ['Paris', 'London', 'Berlin', 'Madrid'];

    it('uses valid numeric correctIndex if within bounds', () => {
      expect(resolveCorrectIndex({ correctIndex: 2 }, options, 'mcq')).toBe(2);
    });

    it('resolves correctIndex from correctAnswer text match', () => {
      expect(resolveCorrectIndex({ correctAnswer: 'London' }, options, 'mcq')).toBe(1);
      expect(resolveCorrectIndex({ correctAnswer: '  berlin. ' }, options, 'mcq')).toBe(2);
    });

    it('resolves True/False index from boolean words', () => {
      const tfOptions = ['True', 'False'];
      expect(resolveCorrectIndex({ correctAnswer: 'yes' }, tfOptions, 'tf')).toBe(0);
      expect(resolveCorrectIndex({ correctAnswer: 'صحيح' }, tfOptions, 'tf')).toBe(0);
      expect(resolveCorrectIndex({ correctAnswer: 'no' }, tfOptions, 'tf')).toBe(1);
      expect(resolveCorrectIndex({ correctAnswer: 'خطأ' }, tfOptions, 'tf')).toBe(1);
    });

    it('returns -1 when no index or matching answer is found', () => {
      expect(resolveCorrectIndex({ correctAnswer: 'Tokyo' }, options, 'mcq')).toBe(-1);
      expect(resolveCorrectIndex({}, options, 'mcq')).toBe(-1);
    });
  });

  describe('normalizeQuestions', () => {
    it('extracts questions from diverse container keys (questions, items, data, quiz.questions)', () => {
      const raw1 = { questions: [{ text: 'Q1', options: ['A', 'B'], correctIndex: 0 }] };
      const raw2 = { items: [{ prompt: 'Q2', choices: ['C', 'D'], correctIndex: 1 }] };
      const raw3 = { data: [{ questionText: 'Q3', type: 'essay' }] };
      const raw4 = { quiz: { questions: [{ question: 'Q4', kind: 'tf', options: ['True', 'False'], correctIndex: 0 }] } };

      expect(normalizeQuestions(raw1)).toHaveLength(1);
      expect(normalizeQuestions(raw2)).toHaveLength(1);
      expect(normalizeQuestions(raw3)).toHaveLength(1);
      expect(normalizeQuestions(raw4)).toHaveLength(1);
    });

    it('deduplicates identical question texts', () => {
      const duplicateList = [
        { text: 'What is biology?', options: ['A', 'B'], correctIndex: 0 },
        { text: '  What is biology?  ', options: ['A', 'B'], correctIndex: 0 },
      ];
      expect(normalizeQuestions(duplicateList)).toHaveLength(1);
    });

    it('filters questions by allowedTypes', () => {
      const mixed = [
        { text: 'Q1 MCQ', type: 'mcq', options: ['A', 'B'], correctIndex: 0 },
        { text: 'Q2 Essay', type: 'essay' },
        { text: 'Q3 TF', type: 'tf', options: ['True', 'False'], correctIndex: 0 },
      ];
      expect(normalizeQuestions(mixed, ['mcq'])).toHaveLength(1);
      expect(normalizeQuestions(mixed, ['essay'])).toHaveLength(1);
      expect(normalizeQuestions(mixed, ['mcq', 'tf'])).toHaveLength(2);
    });

    it('enforces empty options and -1 correctIndex on essay questions', () => {
      const essay = [{ text: 'Write an essay about AI', type: 'essay', options: ['A', 'B'], correctIndex: 0 }];
      const normalized = normalizeQuestions(essay);
      expect(normalized[0].options).toEqual([]);
      expect(normalized[0].correctIndex).toBe(-1);
    });
  });

  describe('validateStrictQuizPayload', () => {
    it('rejects a question missing the required type field', () => {
      const result = validateStrictQuizPayload({ questions: [{ number: 1, text: 'Q', options: ['A', 'B'], correctIndex: 0, correctAnswer: 'A', explanation: '' }] });
      expect(result.valid).toBe(false);
      expect(result.errors).toContain('question 1 missing type');
    });

    it('keeps structural validation strict while allowing answer-key repair to run per question', () => {
      const invalidKey = { number: 1, text: 'Q', type: 'mcq', options: ['A', 'B'], correctIndex: 8, correctAnswer: 'B', explanation: '' };
      expect(validateStrictQuizPayload({ questions: [invalidKey] }).valid).toBe(false);
      expect(validateStrictQuizPayload({ questions: [invalidKey] }, ['mcq'], { allowQuestionAnswerRepair: true }).valid).toBe(true);
    });

    it.each([
      ['out-of-range index', { correctIndex: 8, correctAnswer: 'B' }, 1, 'B'],
      ['non-integer index', { correctIndex: 0.5, correctAnswer: 'B' }, 1, 'B'],
      ['single option', { options: ['A'], correctIndex: 0, correctAnswer: 'A' }, null, null],
      ['answer mismatch', { correctIndex: 0, correctAnswer: 'B' }, 1, 'B'],
    ])('old strict behavior rejects %s; tolerant pass keeps the rest and repairs or drops only the bad item', (_label, overrides, expectedIndex, expectedAnswer) => {
      const base = { number: 1, text: 'bad', type: 'mcq', options: ['A', 'B'], correctIndex: 0, correctAnswer: 'A', explanation: '' };
      const malformed = { ...base, ...overrides, number: 1, text: `bad ${_label}` };
      const good = { ...base, number: 2, text: 'good', correctIndex: 1, correctAnswer: 'B' };
      expect(validateStrictQuizPayload({ questions: [malformed, good] }).valid).toBe(false);
      expect(validateStrictQuizPayload({ questions: [malformed, good] }, ['mcq'], { allowQuestionAnswerRepair: true }).valid).toBe(true);
      const questions = repairGeneratedQuestions(normalizeQuestions({ questions: [malformed, good] }, ['mcq']));
      expect(questions).toHaveLength(expectedIndex === null ? 1 : 2);
      if (expectedIndex !== null) expect(questions[0]).toMatchObject({ correctIndex: expectedIndex, correctAnswer: expectedAnswer });
      expect(questions.at(-1)?.text).toBe('good');
    });
  });

  describe('validateStrictQuizPayload: an essay row cannot sink a part', () => {
    const essayWithIndex = {
      questions: [
        { number: 22, text: 'Describe the estrous cycle in the mare.', type: 'essay', options: [], correctIndex: 0, correctAnswer: 'Spring transition, then...', explanation: '' },
      ],
    };

    it('accepts an essay whose correctIndex is not -1 when repair is on, and normalizes it', () => {
      const result = validateStrictQuizPayload(essayWithIndex, ['mcq', 'tf', 'essay'], { allowQuestionAnswerRepair: true });
      expect(result.valid).toBe(true);
      expect(result.errors).toEqual([]);
      const normalized = normalizeQuestions(essayWithIndex);
      expect(normalized[0]).toMatchObject({ type: 'essay', correctIndex: -1, options: [] });
    });

    it('accepts an essay that still carries an option list when repair is on', () => {
      const stale = { questions: [{ number: 3, text: 'Explain heat detection.', type: 'essay', options: ['A', 'B'], correctIndex: 1, correctAnswer: 'Standing reflex.', explanation: '' }] };
      const result = validateStrictQuizPayload(stale, ['mcq', 'tf', 'essay'], { allowQuestionAnswerRepair: true });
      expect(result.valid).toBe(true);
      expect(normalizeQuestions(stale)[0]).toMatchObject({ correctIndex: -1, options: [] });
    });

    it('keeps the strict contract when repair is off', () => {
      const result = validateStrictQuizPayload(essayWithIndex, ['mcq', 'tf', 'essay']);
      expect(result.valid).toBe(false);
      expect(result.errors.join(' ')).toContain('essay correctIndex must be -1');
    });
  });

  describe('validateGeneratedQuestions', () => {
    it('accepts valid MCQ and essay questions', () => {
      const valid = [
        { text: 'What is 2+2?', type: 'mcq', options: ['3', '4'], correctIndex: 1, correctAnswer: '4' },
        { text: 'Explain gravity', type: 'essay' },
      ];
      expect(validateGeneratedQuestions(valid)).toHaveLength(2);
    });

    it('rejects MCQ questions with mismatched correctAnswer and options[correctIndex]', () => {
      const invalid = [
        { text: 'What is 2+2?', type: 'mcq', options: ['3', '4'], correctIndex: 1, correctAnswer: '3' },
      ];
      expect(validateGeneratedQuestions(invalid)).toHaveLength(0);
    });

    it('rejects MCQ questions with fewer than 2 options or out-of-bounds correctIndex', () => {
      expect(validateGeneratedQuestions([{ text: 'Q', type: 'mcq', options: ['Only One'], correctIndex: 0, correctAnswer: 'Only One' }])).toHaveLength(0);
      expect(validateGeneratedQuestions([{ text: 'Q', type: 'mcq', options: ['A', 'B'], correctIndex: 5, correctAnswer: 'A' }])).toHaveLength(0);
      expect(validateGeneratedQuestions([{ text: 'Q', type: 'mcq', options: ['A', 'B'], correctIndex: -1, correctAnswer: 'A' }])).toHaveLength(0);
    });

    it('repairs an out-of-range key by matching the answer text and keeps other questions', () => {
      const result = repairGeneratedQuestions([
        { number: 1, text: 'bad index', type: 'mcq', options: ['wrong', 'right'], correctIndex: 9, correctAnswer: 'right' },
        { number: 2, text: 'good', type: 'mcq', options: ['x', 'y'], correctIndex: 1, correctAnswer: 'y' },
      ]);
      expect(result).toHaveLength(2);
      expect(result[0]).toMatchObject({ correctIndex: 1, correctAnswer: 'right' });
    });

    it('repairs a non-integer key by matching the answer text', () => {
      expect(repairGeneratedQuestions([{ text: 'Q', type: 'mcq', options: ['A', 'B'], correctIndex: 0.5, correctAnswer: 'B' }])[0]).toMatchObject({ correctIndex: 1, correctAnswer: 'B' });
    });

    it('drops only a question with one option and keeps valid neighbours', () => {
      const result = repairGeneratedQuestions([
        { text: 'one option', type: 'mcq', options: ['A'], correctIndex: 0, correctAnswer: 'A' },
        { text: 'kept', type: 'mcq', options: ['A', 'B'], correctIndex: 0, correctAnswer: 'A' },
      ]);
      expect(result.map(q => q.text)).toEqual(['kept']);
    });

    it('repairs a mismatched answer/index by resolving the answer text', () => {
      expect(repairGeneratedQuestions([{ text: 'Q', type: 'mcq', options: ['A', 'B'], correctIndex: 0, correctAnswer: 'B' }])[0]).toMatchObject({ correctIndex: 1, correctAnswer: 'B' });
    });

    it('repairs 1-based and string indexes when the answer text is absent', () => {
      expect(repairGeneratedQuestions([{ text: 'one-based', type: 'mcq', options: ['A', 'B'], correctIndex: 2, correctAnswer: '' }])[0]).toMatchObject({ correctIndex: 1, correctAnswer: 'B' });
      expect(repairGeneratedQuestions([{ text: 'string', type: 'mcq', options: ['A', 'B'], correctIndex: '1', correctAnswer: '' }])[0]).toMatchObject({ correctIndex: 1, correctAnswer: 'B' });
    });



    it('repairs index/answer disagreement by honoring a valid off-by-one answer letter over a wrong index', () => {
      const result = repairGeneratedQuestionsDetailed([
        { text: 'Arabic B', type: 'mcq', options: ['أول', 'ثان', 'ثالث', 'رابع'], correctIndex: 0, correctAnswer: 'ب' },
        { text: 'Latin D', type: 'mcq', options: ['A', 'B', 'C', 'D'], correctIndex: 1, correctAnswer: 'D' },
      ]);
      expect(result.questions.map(q => q.correctIndex)).toEqual([1, 3]);
      expect(result.repairedCount).toBe(2);
    });

    it('repairs Arabic and Latin option labels and spaced option text, reporting per-reason counts', () => {
      const result = repairGeneratedQuestionsDetailed([
        { text: 'Arabic letter', type: 'mcq', options: ['الأولى', 'الثانية', 'الثالثة', 'الرابعة'], correctIndex: -1, correctAnswer: 'ب' },
        { text: 'Latin letter', type: 'mcq', options: ['alpha', 'beta', 'gamma', 'delta'], correctIndex: -1, correctAnswer: ' C ' },
        { text: 'Whitespace', type: 'mcq', options: ['North   bank', 'South bank'], correctIndex: 0, correctAnswer: '  south   bank  ' },
        { text: 'True false Arabic', type: 'tf', options: ['صح', 'خطأ'], correctIndex: -1, correctAnswer: '  صَحّ  ' },
        { text: 'True false English', type: 'tf', options: ['True', 'False'], correctIndex: -1, correctAnswer: ' FALSE ' },
      ]);
      expect(result.questions.map(question => question.correctIndex)).toEqual([1, 2, 1, 0, 1]);
      expect(result.repairedCount).toBe(5);
      expect(result.droppedTooFewOptions).toBe(0);
      expect(result.droppedUnresolvableAnswerKey).toBe(0);
    });

    it('keeps a readable row whose key matches nothing, with its answer left open', () => {
      const both = repairGeneratedQuestions([
        { text: 'good', type: 'mcq', options: ['A', 'B'], correctIndex: 1, correctAnswer: 'B' },
        { text: 'bad', type: 'mcq', options: ['A', 'B'], correctIndex: 7, correctAnswer: 'unmatched' },
      ]);
      expect(both).toHaveLength(2);
      expect(both[1].correctIndex).toBeNull();
      expect(both[1].correctAnswer).toBe('');
      expect(both[1].reviewRequired).toBe(true);
      // A question deleted from his paper is worse than one he has to answer himself.
      expect(repairGeneratedQuestions([{ text: 'bad', type: 'mcq', options: ['A', 'B'], correctIndex: 7, correctAnswer: 'unmatched' }])).toHaveLength(1);
      // Only an unreadable row is dropped.
      expect(repairGeneratedQuestions([{ text: 'bad', type: 'mcq', options: ['A'], correctIndex: 0, correctAnswer: 'A' }])).toHaveLength(0);
    });
  });

  describe('questionFingerprint', () => {
    it('produces deterministic 8-hex-character hash based on question text and options', () => {
      const q1 = { text: 'What is photosynthesis?', options: ['Process in plants', 'Animal digestion'] };
      const q2 = { text: 'what is photosynthesis? ', options: ['process in plants', 'animal digestion'] };
      const fp1 = questionFingerprint(q1);
      const fp2 = questionFingerprint(q2);
      expect(fp1).toBe(fp2);
      expect(fp1).toMatch(/^[0-9a-f]{8}$/);
    });

    it('produces different hashes for different questions', () => {
      const fp1 = questionFingerprint({ text: 'Question 1', options: ['A', 'B'] });
      const fp2 = questionFingerprint({ text: 'Question 2', options: ['A', 'B'] });
      expect(fp1).not.toBe(fp2);
    });
  });

  describe('deriveQuizTitle & isGenericQuizTitle', () => {
    it('derives the title from a heading whose words the document goes on to use', () => {
      // A heading earns the title by being the document's subject, which is what recurring words
      // show; a line that appears once could be a fragment of the page.
      const text = '\nAdvanced Organic Chemistry\n\nAdvanced Organic Chemistry covers alkanes and alkenes.\n1. What is an alkane?\nA. A\nB. B';
      expect(deriveQuizTitle('lecture_notes.pdf', text)).toBe('Advanced Organic Chemistry');
    });

    it('falls back to a coverage title with no file name when no heading recurs', () => {
      const text = '1. What is 2+2?\nA. 3\nB. 4';
      expect(deriveQuizTitle('Medical_Genetics_Final_Exam.pdf', text)).toBe('اختبار من محتوى الملف');
    });

    it('identifies known generic titles', () => {
      expect(isGenericQuizTitle('Extracted Quiz')).toBe(true);
      expect(isGenericQuizTitle('اختبار مستخرج')).toBe(true);
      expect(isGenericQuizTitle('اختبار مستخرج من الملف')).toBe(true);
      expect(isGenericQuizTitle('')).toBe(true);
      expect(isGenericQuizTitle('Cell Biology Exam')).toBe(false);
    });

    it('cleans sourceFileBaseName correctly', () => {
      expect(sourceFileBaseName('uploads/biology-ch1.v2.docx')).toBe('biology ch1 v2');
      expect(sourceFileBaseName(null)).toBe('');
    });
  });

  describe('applyRequestedQuestionCount', () => {
    it('generation count is exact; extraction keeps every question', () => {
      const questions = [{ text: 'Q1' }, { text: 'Q2' }, { text: 'Q3' }];
      expect(applyRequestedQuestionCount(questions, 'literal', 1)).toHaveLength(3);
      expect(applyRequestedQuestionCount(questions, 'generate', 1)).toHaveLength(1);
      expect(applyRequestedQuestionCount(questions, 'generate', 5)).toHaveLength(3);
    });
  });
});

describe('solved-sheet answer keys', () => {
  // Shape taken from a real solved MCQ sheet: the correct option carries a tick in its text
  // layer, the header reads "✓ Shaded Option = Correct Answer".
  const solved = {
    number: 1,
    text: 'In animal production, the welfare of an individual is its state with regard to its attempts to:',
    type: 'mcq',
    options: ['Compete with other animals', 'Increase its body weight', 'Cope with its environment   ✓', 'Reproduce more offspring'],
    correctIndex: -1,
    correctAnswer: '',
    explanation: '',
  };

  it('uses the single marked option as the answer key and removes the tick from the text', () => {
    const result = repairGeneratedQuestionsDetailed([solved]);
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctIndex).toBe(2);
    expect(result.questions[0].correctAnswer).toBe('Cope with its environment');
    expect(result.questions[0].options.join(' ')).not.toContain('✓');
    expect(result.droppedUnresolvableAnswerKey).toBe(0);
  });

  it('does not guess when more than one option carries a marker, and keeps the row open', () => {
    const ambiguous = { ...solved, options: ['Compete ✓', 'Increase ✓', 'Cope', 'Reproduce'] };
    const result = repairGeneratedQuestionsDetailed([ambiguous]);
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctIndex).toBeNull();
    expect(result.questions[0].reviewRequired).toBe(true);
    expect(result.answerUnresolved).toBe(1);
  });

  it('accepts a missing explanation while answers are being repaired', () => {
    const payload = { questions: [{ number: 1, text: 'What is welfare?', type: 'mcq', options: ['A state', 'A weight'], correctIndex: 0, correctAnswer: 'A state' }] };
    expect(validateStrictQuizPayload(payload, ['mcq'], { allowQuestionAnswerRepair: true }).valid).toBe(true);
    expect(validateStrictQuizPayload(payload, ['mcq']).valid).toBe(false);
  });
});

describe('a row whose answer text the options do not contain', () => {
  it('keeps the row when its own index names a valid option', () => {
    // What a scan read looks like: the answer is an index plus a phrase, and the phrase is not
    // literally one of the options, so matching on text alone found nothing.
    const scanned = {
      number: 1,
      text: 'أهم إجراء وقائي ضد حمى الوادي المتصدع في القطعان؟',
      type: 'mcq',
      options: ['الهرمون الثالث', 'الهرمون الثاني', 'الهرمون الرابع', 'الهرمون الأول'],
      correctIndex: 2,
      correctAnswer: 'إجراء وقائي في القطعان',
    };
    const result = repairGeneratedQuestionsDetailed([scanned]);
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctIndex).toBe(2);
    expect(result.questions[0].correctAnswer).toBe('الهرمون الرابع');
    expect(result.droppedUnresolvableAnswerKey).toBe(0);
  });

  it('keeps a row with no usable index and no matching answer, without an answer', () => {
    const broken = {
      number: 1,
      text: 'سؤال',
      type: 'mcq',
      options: ['أ', 'ب', 'ج', 'د'],
      correctIndex: 9,
      correctAnswer: 'إجابة ليست بين الخيارات',
    };
    const result = repairGeneratedQuestionsDetailed([broken]);
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctIndex).toBeNull();
    expect(result.questions[0].reviewRequired).toBe(true);
    expect(result.answerUnresolved).toBe(1);
  });
});

describe('a derived title is not a line of the paper', () => {
  it('skips an option line that recurs in the document', () => {
    const text = [
      'Q12. The average gestation length in cattle is:',
      '(a) 183 days',
      '(b) 240 days',
      '(c) 283 days',
      '(d) 340 days',
      'Gestation length varies between breeds and is recorded in days.',
    ].join('\n');
    const title = deriveQuizTitle('p2_eng_Q_inline.docx', text);
    expect(title).not.toBe('(b) 240 days');
    expect(titleLooksLikeDocumentLine(title)).toBe(false);
  });
});

describe('one choke point decides the title', () => {
  it('rejects a document line from any path and falls back to something that names the quiz', () => {
    const text = 'Q12. The average gestation length in cattle is:\n(a) 183 days\n(b) 240 days\n(c) 283 days';
    // the model's answer, the client call, and the derived fallback all end here
    expect(finalizeQuizTitle('(b) 240 days', 'p2.docx', text)).not.toBe('(b) 240 days');
    expect(finalizeQuizTitle('240 days', 'p2.docx', text)).not.toBe('240 days');
    expect(titleLooksLikeDocumentLine(finalizeQuizTitle('(b) 240 days', 'p2.docx', text))).toBe(false);
  });

  it('keeps a real title that the source supports', () => {
    const text = 'Animal Physiology Midterm\nGestation length in cattle varies.\nAnimal Physiology covers gestation.';
    expect(finalizeQuizTitle('Animal Physiology Midterm', 'p2.docx', text)).toBe('Animal Physiology Midterm');
  });
});

describe('a title may not be one of the paper\u2019s own questions', () => {
  const paper = [
    'Q1. The corpus luteum secretes which hormone?',
    '(a) Estrogen',
    '(b) Progesterone',
    'Q3. Which hormone triggers ovulation in cattle?',
    '(a) FSH',
    '(b) LH',
    'Animal Physiology Midterm',
  ].join('\n');

  it('rejects a stem the paper asks, whatever label it carries', () => {
    expect(titleIsALineOfThePaper('Q3. Which hormone triggers ovulation in cattle?', paper)).toBe(true);
    expect(titleIsALineOfThePaper('Which hormone triggers ovulation in cattle?', paper)).toBe(true);
    expect(titleIsALineOfThePaper('(b) Progesterone', paper)).toBe(true);
    expect(finalizeQuizTitle('Q3. Which hormone triggers ovulation in cattle?', 'p2.docx', paper)).not.toBe('Q3. Which hormone triggers ovulation in cattle?');
    expect(titleLooksLikeDocumentLine(finalizeQuizTitle('Q3. Which hormone triggers ovulation in cattle?', 'p2.docx', paper))).toBe(false);
  });

  it('keeps a question a teacher would use as a title when the paper does not ask it', () => {
    const arabicPaper = ['س1. ما هي وحدة قياس القوة؟', 'أ) نيوتن', 'ب) جول', 'مراجعة الفيزياء للصف الثالث'].join('\n');
    // The line-of-the-paper rule leaves it alone. (Whether a title is supported by the source at all is
    // a separate rule and stays as it was; this test is only about the new one.)
    expect(titleIsALineOfThePaper('هل تعرف الفيزياء؟', arabicPaper)).toBe(false);
    expect(titleIsALineOfThePaper('ما هي وحدة قياس القوة؟', arabicPaper)).toBe(true);
  });

  it('keeps a heading that happens to be a line of the paper', () => {
    expect(titleIsALineOfThePaper('Animal Physiology Midterm', paper)).toBe(false);
  });
});

describe('a row answered with the index alone', () => {
  it('carries the option text and survives the strict validator', () => {
    const rows = normalizeQuestions([{
      text: 'Insulin is made by the:',
      type: 'mcq',
      options: ['Liver', 'Pancreas', 'Kidney', 'Spleen'],
      correctIndex: 1,
    }]);
    expect(rows[0].correctAnswer).toBe('Pancreas');
    // Before, the answer text was blank here and validateGeneratedQuestions dropped the question.
    expect(validateGeneratedQuestions(rows)).toHaveLength(1);
  });

  it('leaves a row with no usable index exactly as it arrived', () => {
    const rows = normalizeQuestions([{
      text: 'Name the organ that makes insulin.',
      type: 'essay',
    }]);
    expect(rows[0].correctIndex).toBe(-1);
    expect(rows[0].correctAnswer).toBe('');
  });
});

describe('Arabic essay stems (production essay=0, 2026-12-29)', () => {
  it('accepts Arabic imperative essay tasks without a question mark', () => {
    // \b never matches after an Arabic word in JS; these all returned false
    // and validation dropped every Arabic essay row as incomplete_stem.
    expect(isCompleteGeneratedStem('اشرح دور الكلى في تكوين البول بالتفصيل', 'essay')).toBe(true);
    expect(isCompleteGeneratedStem('ناقش تقسيمات السائل خارج الخلايا', 'essay')).toBe(true);
    expect(isCompleteGeneratedStem('قارن بين السائل داخل الخلايا وخارجها من حيث التركيب', 'essay')).toBe(true);
    expect(isCompleteGeneratedStem('اشرح دور الكلى في تكوين البول.', 'essay')).toBe(true);
    expect(isCompleteGeneratedStem('ما أهمية سوائل الجسم في التشخيص؟', 'essay')).toBe(true);
    expect(isCompleteGeneratedStem('1. اشرح آلية ترشيح البول في الكبيبة', 'essay')).toBe(true);
  });
  it('still rejects lecture fragments', () => {
    expect(isCompleteGeneratedStem('السائل داخل الخلايا يوجد داخل', 'essay')).toBe(false);
    expect(isCompleteGeneratedStem('into outputs', 'essay')).toBe(false);
  });
});
