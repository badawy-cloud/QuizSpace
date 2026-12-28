import { beforeEach, describe, expect, it, vi } from 'vitest';

const generate = vi.hoisted(() => vi.fn());

vi.mock('./providerChain', () => ({ generateWithProviderChain: generate }));

import { extractQuestionsFromText, parseLiteralQuestions } from './documentExtraction';

describe('literal document question extraction', () => {
  it('parses dash and bullet options instead of silently turning them into essay text', () => {
    const questions = parseLiteralQuestions([
      '1. ما ناتج جمع ٢ و٣؟',
      '- ٤',
      '- ٥',
      '- ٦',
      'Answer: B',
      'سؤال ٢: ما لون السماء؟',
      'أ) أزرق',
      'ب) أخضر',
      'ج) أحمر',
      'د) أصفر',
      'Answer: أ',
    ].join('\n'));

    expect(questions).toHaveLength(2);
    expect(questions[0].type).toBe('mcq');
    expect(questions[0].options).toEqual(['٤', '٥', '٦']);
    expect(questions[0].correctIndex).toBe(1);
    expect(questions[1].type).toBe('mcq');
    expect(questions[1].options).toEqual(['أزرق', 'أخضر', 'أحمر', 'أصفر']);
    expect(questions[1].correctIndex).toBe(0);
  });

  it('preserves wrapped option text and every question occurrence, including identical questions', async () => {
    const repeated = [
      '1. Which value is correct?',
      'A. The first option continues',
      'on the next line',
      'B. The second option',
      '2. Which value is correct?',
      'A. The first option continues',
      'on the next line',
      'B. The second option',
    ].join('\n');

    const parsed = parseLiteralQuestions(repeated);
    expect(parsed[0].options[0]).toBe('The first option continues on the next line');

    const result = await extractQuestionsFromText(repeated, {} as any);
    expect(result.questions).toHaveLength(2);
    expect(result.questions[0].text).toBe(result.questions[1].text);
  });

  it('skips numbered MCQ section headings and resolves answer keys with dash labels', async () => {
    const source = [
      '1. GENERAL MANAGEMENT (MCQ)',
      '1- What is the red planet?',
      'a- Earth',
      'b- Mars',
      'c- Venus',
      'd- Jupiter',
      'Answer: b- Mars',
      'الشرح: نص توضيحي لا ينتمي إلى الاختيار الأخير.',
      '2. HORSE MANAGEMENT (MCQ)',
      '1- Which animal is a foal?',
      'a- Young horse',
      'b- Adult cow',
      'Answer: a- Young horse',
    ].join('\n');

    const questions = parseLiteralQuestions(source);
    expect(questions).toHaveLength(2);
    expect(questions.map(question => question.text)).toEqual(['What is the red planet?', 'Which animal is a foal?']);
    expect(questions.map(question => question.correctIndex)).toEqual([1, 0]);
    expect(questions[0].options).toEqual(['Earth', 'Mars', 'Venus', 'Jupiter']);

    const result = await extractQuestionsFromText(source, {} as any);
    expect(result.questions).toHaveLength(2);
    expect(result.provider).toBe('local-format-parser');
    expect(result.questions.every(question => question.correctIndex >= 0)).toBe(true);
  });

  it('parses Arabic browser-PDF labels written as س .١. and keeps essay answers', () => {
    const questions = parseLiteralQuestions([
      'بنك أسئلة حقوق الإنسان',
      'أولًا: أسئلة الاختيار من متعدد',
      'س .١. تهدف حقوق الإنسان أساسًا إلى حماية:',
      'أ) فئة معينة من المجتمع',
      'ب) كرامة الإنسان وحرياته',
      'ج) أصحاب المناصب فقط',
      'د) المؤسسات الاقتصادية فقط',
      'الإجابة الصحيحة: (ب) كرامة الإنسان وحرياته.',
      'ثانيًا: الأسئلة المقالية (الكتابية)',
      'س .١. ما المقصود بحقوق الإنسان؟',
      'الإجابة النموذجية: هي الحقوق والحريات الملازمة لكل إنسان.',
    ].join('\n'));

    expect(questions).toHaveLength(2);
    expect(questions[0]).toMatchObject({ type: 'mcq', number: 1, correctIndex: 1 });
    expect(questions[1]).toMatchObject({
      type: 'essay',
      number: 1,
      correctAnswer: 'هي الحقوق والحريات الملازمة لكل إنسان.',
    });
  });

  it('repairs Arabic presentation-form lines emitted by unpdf before parsing', () => {
    const questions = parseLiteralQuestions([
      ':ﺔﯾﺎﻣﺣ ﻰﻟإ ً ﺎﺳﺎﺳن أﺎﺳﻧﻹوق اﻘﺣ دفﮭﺗ .١ س',
      'ﻊﻣﺗﺟﻣﻟن اﻣ ﺔﻧﯾﻌﻣ ﺔﺋﻓ (أ',
      'ﮫﺗﺎﯾرﺣن وﺎﺳﻧﻹا ﺔﻣراﻛ (ب',
      'طﻘﻓ بﺻﺎﻧﻣﻟب اﺎﺣﺻأ (ج',
      'طﻘﻓ ﺔﯾدﺎﺻﺗﻗﻻت اﺎﺳﺳؤﻣﻟا (د',
      '.ﮫﺗﺎﯾرﺣن وﺎﺳﻧﻹا ﺔﻣراﻛ (ب) :ﺔﺣﯾﺣﺻﻟا ﺔﺑﺎﺟﻹا',
    ].join('\n'));

    expect(questions).toHaveLength(1);
    expect(questions[0]).toMatchObject({ type: 'mcq', number: 1, correctIndex: 1 });
    expect(questions[0].options).toHaveLength(4);
  });

  it('reads a short visually reversed Arabic presentation-form phrase in question text', () => {
    const questions = parseLiteralQuestions('1. ﺎﺴﻧﻹ ﻮﻘﺣ');

    expect(questions).toHaveLength(1);
    expect(questions[0].text).toBe('حقوق الإنسان');
  });

  it('repairs Arabic glyph-run corruption in a question and its choices', () => {
    const questions = parseLiteralQuestions([
      '1. ترتبط حقولإنسان بمب:أد',
      'A.التمييز بيا نلأفدار',
      'B.المسااو ةاولكارمة الإنسانية',
      'C.إلغاا ءلحريات',
      'D.تفضيل فئة علي أخير',
    ].join('\n'));

    expect(questions[0]).toMatchObject({
      text: 'ترتبط حقوق الإنسان بمبادئ',
      options: ['التمييز بين الأفراد', 'المساواة والكرامة الإنسانية', 'إلغاء الحريات', 'تفضيل فئة على أخرى'],
    });
  });

  it('repairs the extended Arabic human-rights sample shown in the quiz', () => {
    const questions = parseLiteralQuestions([
      '1. تھفد حقا قولإنساأ نساسا ً إلي حماية:',
      'A.فئة معينة ما نلمجتمع',
      'B.كارمة الإنساو نحرياتھ',
      'C.أصحاا بلمناصب فقط',
      'D.المؤسساا تلاقتصادية فقط',
    ].join('\n'));

    expect(questions[0]).toMatchObject({
      text: 'تهدف حقوق الإنسان أساسًا إلى حماية:',
      options: ['فئة معينة من المجتمع', 'كرامة الإنسان وحرياته', 'أصحاب المناصب فقط', 'المؤسسات الاقتصادية فقط'],
    });
  });

  it('repairs the additional Arabic glyph runs shown in the editor', () => {
    const questions = parseLiteralQuestions([
      '1. ا .حتمار حقا قولإنسان يساعد علي تحقي:ق',
      'A.الاستقاو رارلسلام',
      'B.زياا ةدلنازعات',
      'C.انتشاا رلتمييز',
      'D.تقييد جميع الحريات',
    ].join('\n'));
    expect(questions[0]).toMatchObject({
      text: 'احترام حقوق الإنسان يساعد على تحقيق',
      options: ['الاستقرار والسلام', 'زيادة النزاعات', 'انتشار التمييز', 'تقييد جميع الحريات'],
    });
  });

  it('keeps Arabic PDF markers on the deterministic path instead of generating a short fallback batch', async () => {
    const result = await extractQuestionsFromText([
      '\u202bس \u202a.١\u202c تهدف حقوق الإنسان أساسًا إلى حماية:\u202c',
      'أ) فئة معينة من المجتمع',
      'ب) كرامة الإنسان وحرياته',
      'ج) أصحاب المناصب فقط',
      'د) المؤسسات الاقتصادية فقط',
      'الإجابة الصحيحة: (ب) كرامة الإنسان وحرياته.',
      '\u202bس \u202a.٢\u202c ما المقصود بحقوق الإنسان؟\u202c',
      'الإجابة النموذجية: هي الحقوق والحريات الملازمة لكل إنسان.',
    ].join('\n'), {} as any);

    expect(result.provider).toBe('local-format-parser');
    expect(result.questions).toHaveLength(2);
    expect(result.questions[0]).toMatchObject({ type: 'mcq', number: 1, correctIndex: 1 });
    expect(result.questions[1]).toMatchObject({ type: 'essay', number: 2 });
  });
});

describe('solved-sheet option labels', () => {
  it('reads a bare letter and a space as an option label and takes the tick as the key', () => {
    const source = [
      '1 In animal production, the welfare of an individual is its state with regard to its',
      'attempts to:',
      'a Compete with other animals',
      'b Increase its body weight',
      'c Cope with its environment                                    ✓',
      'd Reproduce more offspring',
    ].join('\n');
    const questions = parseLiteralQuestions(source);
    const mcq = questions.filter(question => question.type === 'mcq');
    expect(mcq).toHaveLength(1);
    expect(mcq[0].options).toEqual([
      'Compete with other animals',
      'Increase its body weight',
      'Cope with its environment',
      'Reproduce more offspring',
    ]);
    expect(mcq[0].correctIndex).toBe(2);
    expect(mcq[0].options.join(' ')).not.toContain('✓');
  });

  it('does not turn prose that starts with A into a new option', () => {
    const source = [
      '1 Which statement is true?',
      'a A study of welfare covers coping',
      'b A second choice',
    ].join('\n');
    const questions = parseLiteralQuestions(source);
    const mcq = questions.filter(question => question.type === 'mcq');
    expect(mcq).toHaveLength(1);
    expect(mcq[0].options).toEqual(['A study of welfare covers coping', 'A second choice']);
  });
});

describe('model chunk marker counting', () => {
  // 3 real questions, each with options numbered 1-4: the raw marker
  // pattern matches all 15 numbered lines, inflating the expectation.
  // MCQ-only forces the model path (the local parsers see essay lines).
  const source = [1, 2, 3].flatMap(question => [
    `${question}. Real question number ${question} about topic ${question}?`,
    '1. First numbered option',
    '2. Second numbered option',
    '3. Third numbered option',
    '4. Fourth numbered option',
  ]).join('\n');
  const mcqOnly = '[QUESTION_TYPES_ALLOWED: mcq]';
  const modelQuestion = (number: number) => ({
    number,
    text: `Real question number ${number} about topic ${number}?`,
    type: 'mcq',
    options: ['First numbered option', 'Second numbered option', 'Third numbered option', 'Fourth numbered option'],
    correctIndex: 0,
    correctAnswer: 'First numbered option',
    explanation: '',
  });
  const modelReply = (questions: unknown[]) => ({ text: JSON.stringify(questions), provider: 'mock', model: 'mock-model' });

  beforeEach(() => {
    generate.mockReset();
    vi.spyOn(console, 'error').mockImplementation(() => undefined);
  });

  it('does not throw Expected at least when numbered options inflate markers and the model returns some questions', async () => {
    generate.mockResolvedValue(modelReply([modelQuestion(1), modelQuestion(2)]));

    const result = await extractQuestionsFromText(source, { EXTRACTION_NORMALIZE: '0' } as any, mcqOnly);

    expect(generate).toHaveBeenCalledTimes(1);
    expect(result.questions).toHaveLength(2);
    expect(result.provider).toContain('mock/mock-model');
  });

  it('fills the answer text when the model answers with the index alone', async () => {
    // Inception answered the text-file probe with correctIndex and no correctAnswer text, and every
    // stored row carried correctIndex 1 with correctAnswer "". The record must be complete without
    // anything downstream deriving it.
    const indexOnly = modelQuestion(1);
    delete (indexOnly as any).correctAnswer;
    generate.mockResolvedValue(modelReply([indexOnly]));

    const result = await extractQuestionsFromText(source, { EXTRACTION_NORMALIZE: '0' } as any, mcqOnly);

    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctIndex).toBe(0);
    expect(result.questions[0].correctAnswer).toBe('First numbered option');
  });

  it('treats an index past the last option as no key and flags the row for review', async () => {
    const outOfRange = { ...modelQuestion(1), correctIndex: 9, correctAnswer: '' };
    generate.mockResolvedValue(modelReply([outOfRange]));

    const result = await extractQuestionsFromText(source, { EXTRACTION_NORMALIZE: '0' } as any, mcqOnly);

    expect(result.questions[0].correctIndex).toBe(-1);
    expect(result.questions[0].correctAnswer).toBe('');
    expect(result.questions[0].reviewRequired).toBe(true);
  });

  it('retries the chunk halves when the model returns zero questions', async () => {
    generate
      .mockResolvedValueOnce(modelReply([]))
      .mockResolvedValueOnce(modelReply([modelQuestion(1)]))
      .mockResolvedValueOnce(modelReply([modelQuestion(3)]));

    const result = await extractQuestionsFromText(source, { EXTRACTION_NORMALIZE: '0' } as any, mcqOnly);

    expect(generate).toHaveBeenCalledTimes(3);
    expect(result.questions.map(question => question.text)).toEqual([
      'Real question number 1 about topic 1?',
      'Real question number 3 about topic 3?',
    ]);
  });
});

describe('AI normalization before deterministic extraction', () => {
  // Options printed side by side with the answer only in a key table the
  // direct parsers read poorly: rows come back without answers, so the gate
  // sends the file to be reformatted first, then extracted deterministically.
  const messy = [
    '1. What is an adult female rabbit called? a- Boiler b- Doe c- Kindle d- Queen',
    '2. Which animal is a ruminant? a- Horse b- Cow c- Dog d- Cat',
    '3. What does a doe eat mainly? a- Meat b- Grass c- Fish d- Insects',
    '4. How many legs does a rabbit have? a- Two b- Four c- Six d- Eight',
    '5. Where does a rabbit live? a- Burrow b- Nest c- Den d- Web',
    '6. What is a baby rabbit called? a- Pup b- Kit c- Cub d- Calf',
    'Solutions >> Q1: Doe | Q2: Cow | Q3: Grass | Q4: Four | Q5: Burrow | Q6: Kit',
  ].join('\n');
  const canonical = [
    'PART 1: MULTIPLE CHOICE QUESTIONS (MCQ)',
    '1. What is an adult female rabbit called?', 'a) Boiler', 'b) Doe', 'c) Kindle', 'd) Queen', 'Answer: b) Doe',
    '2. Which animal is a ruminant?', 'a) Horse', 'b) Cow', 'c) Dog', 'd) Cat', 'Answer: b) Cow',
    '3. What does a doe eat mainly?', 'a) Meat', 'b) Grass', 'c) Fish', 'd) Insects', 'Answer: b) Grass',
    '4. How many legs does a rabbit have?', 'a) Two', 'b) Four', 'c) Six', 'd) Eight', 'Answer: b) Four',
    '5. Where does a rabbit live?', 'a) Burrow', 'b) Nest', 'c) Den', 'd) Web', 'Answer: a) Burrow',
    '6. What is a baby rabbit called?', 'a) Pup', 'b) Kit', 'c) Cub', 'd) Calf', 'Answer: b) Kit',
  ].join('\n');

  const gatewayEnv = { COSMO_CLIENT_TOKEN: 'client', COSMO_ASSISTANT_TOKEN: 'assistant' } as any;
  beforeEach(() => {
    generate.mockReset();
    const store = new Map<string, any>();
    vi.stubGlobal('fetch', vi.fn(async (url: string, init: any = {}) => {
      const path = new URL(url).pathname;
      const body = init.body ? JSON.parse(init.body) : {};
      const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
      if (path === '/v1/messages' && init.method === 'POST') {
        const id = '22222222-2222-4222-8222-222222222222';
        store.set(id, { ...body, status: 'pending', reply: null });
        return json({ id, gateway_id: id, request_id: body.request_id, uid: body.user_ref, read_token: 'r', status: 'pending' }, 201);
      }
      if (path === '/v1/assistant/claim') return json({ id: body.id, status: 'claimed', claim_token: 'c' });
      if (path === '/v1/assistant/reply') { const m = store.get(body.id); m.status = 'done'; m.reply = body.reply; return json({ id: body.id, status: 'done' }); }
      const m = store.get(path.split('/').pop() ?? '');
      return json({ request_id: m.request_id, uid: m.user_ref, status: m.status, reply: m.reply });
    }));
  });

  it('reformats first, then extracts deterministically with verified answers', async () => {
    generate.mockResolvedValue({ text: canonical, provider: 'mock', model: 'formatter' });
    const result = await extractQuestionsFromText(messy, gatewayEnv);
    expect(generate).toHaveBeenCalledTimes(1);
    expect(String(generate.mock.calls[0][1][0].content)).toContain('You are a formatter');
    expect(result.provider).toContain('ai-normalized');
    expect(result.questions).toHaveLength(6);
    expect(result.questions.map(q => q.correctAnswer)).toEqual(['Doe', 'Cow', 'Grass', 'Four', 'Burrow', 'Kit']);
  });

  it('falls back to the direct parse with an honest warning when normalization fails', async () => {
    generate.mockRejectedValue(new Error('provider down'));
    const result = await extractQuestionsFromText(messy, gatewayEnv);
    expect(result.provider).not.toContain('ai-normalized');
    expect(result.warnings?.join(' ')).toContain('القراءة المباشرة');
  });
});
