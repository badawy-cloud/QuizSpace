import { describe, expect, it } from 'vitest';
import { parseTextProtocolQuestions } from './transcriptionTextProtocol';

describe('parseTextProtocolQuestions', () => {
  it("parses the owner's own example", () => {
    const result = parseTextProtocolQuestions('*ما عاصمة آلسعوديه ؟\n+الدمام\n+الطايف\n+الرياض=\n+تبوك');
    expect(result.questions).toHaveLength(1);
    const [question] = result.questions;
    expect(question.text).toBe('ما عاصمة آلسعوديه ؟');
    expect(question.options).toEqual(['الدمام', 'الطايف', 'الرياض', 'تبوك']);
    expect(question.correctIndex).toBe(2);
    expect(question.correctAnswer).toBe('الرياض');
    expect(result.withoutMarkedAnswer).toBe(0);
  });

  it('tolerates a space before the marker and spaces around the equals sign', () => {
    const result = parseTextProtocolQuestions('  * سؤال أول\n  + خيار أ\n  + خيار ب =\n');
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctIndex).toBe(1);
    expect(result.questions[0].options).toEqual(['خيار أ', 'خيار ب']);
  });

  it('keeps a question that arrived with no marked answer and counts it', () => {
    const result = parseTextProtocolQuestions('*سؤال بلا إجابة\n+أ\n+ب\n\n*سؤال ثان\n+ج\n+د=');
    expect(result.questions).toHaveLength(2);
    expect(result.questions[0].correctIndex).toBe(-1);
    expect(result.questions[0].correctAnswer).toBe('');
    expect(result.questions[1].correctIndex).toBe(1);
    expect(result.withoutMarkedAnswer).toBe(1);
  });

  it('treats an equals sign inside the option text as text, not as the mark', () => {
    const result = parseTextProtocolQuestions('*ما ناتج 2+2؟\n+2\n+4= لأن 2+2=4\n+5');
    // Only a trailing `=` marks an answer, so this question arrives unmarked and is counted.
    expect(result.questions[0].correctIndex).toBe(-1);
    expect(result.questions[0].options[1]).toBe('4= لأن 2+2=4');
    expect(result.withoutMarkedAnswer).toBe(1);
  });

  it('marks the option when the equals sign is the last thing on the line', () => {
    const result = parseTextProtocolQuestions('*ما ناتج 2+2؟\n+3\n+4 =\n+5');
    expect(result.questions[0].correctIndex).toBe(1);
    expect(result.questions[0].correctAnswer).toBe('4');
  });

  it('ignores a stray line before any question and counts it', () => {
    const result = parseTextProtocolQuestions('مقدمة عن الدرس\n*سؤال\n+أ\n+ب=');
    expect(result.questions).toHaveLength(1);
    expect(result.ignoredLines).toBe(1);
  });

  it('drops a block with fewer than two options but keeps the rest', () => {
    const result = parseTextProtocolQuestions('*ناقص\n+وحيد\n\n*كامل\n+أ\n+ب=');
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].text).toBe('كامل');
  });

  it('reads a whole solved sheet in one pass', () => {
    const lines: string[] = [];
    for (let i = 1; i <= 80; i += 1) {
      lines.push(`*سؤال رقم ${i} عن السد العالي؟`, '+الخيار الأول', '+الخيار الثاني', '+الخيار الثالث=', '+الخيار الرابع', '');
    }
    const result = parseTextProtocolQuestions(lines.join('\n'));
    expect(result.questions).toHaveLength(80);
    expect(result.questions.filter(question => question.correctIndex === 2)).toHaveLength(80);
    expect(result.withoutMarkedAnswer).toBe(0);
  });
});

describe('parseTextProtocolQuestions with the type markers', () => {
  const reply = [
    '*[mcq] ما عاصمة السعودية؟',
    '+الدمام',
    '+الرياض=',
    '',
    '*[tf] يقع السد العالي جنوب مدينة أسوان.',
    '+صح=',
    '+خطأ',
    '',
    '*[essay] اشرح وظيفتي السد العالي إلى جانب تنظيم المياه.',
    '=تمر المياه عبر الأنفاق إلى التوربينات فتتحول طاقة حركة الماء إلى طاقة كهربائية،',
    'ويتيح التخزين إدارة المياه بين المواسم وتقليل أثر الفيضانات.',
    '',
  ].join('\n');

  it('reads the three types from the tag', () => {
    const result = parseTextProtocolQuestions(reply);
    expect(result.questions.map(question => question.type)).toEqual(['mcq', 'tf', 'essay']);
    expect(result.byType).toEqual({ mcq: 1, tf: 1, essay: 1 });
    expect(result.problems).toEqual([]);
  });

  it('keeps the essay model answer across wrapped lines and leaves it ungraded', () => {
    const essay = parseTextProtocolQuestions(reply).questions[2];
    expect(essay.options).toEqual([]);
    expect(essay.correctIndex).toBe(-1);
    expect(essay.correctAnswer).toContain('تمر المياه عبر الأنفاق إلى التوربينات');
    expect(essay.correctAnswer).toContain('تقليل أثر الفيضانات');
  });

  it('counts an essay that arrived with no model answer', () => {
    const result = parseTextProtocolQuestions('*[essay] اشرح أهمية التخزين.');
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctAnswer).toBe('');
    expect(result.essaysWithoutModelAnswer).toBe(1);
  });

  it('still reads an untagged reply, inferring true/false from the option pair', () => {
    const result = parseTextProtocolQuestions('*السد العالي يقع جنوب أسوان.\n+صح=\n+خطأ');
    expect(result.questions[0].type).toBe('tf');
    expect(result.questions[0].correctIndex).toBe(0);
  });

  it('still reads an untagged essay from a model answer line', () => {
    const result = parseTextProtocolQuestions('*اشرح وظائف السد.\n=تنظيم المياه وتوليد الكهرباء.');
    expect(result.questions[0].type).toBe('essay');
    expect(result.questions[0].correctAnswer).toBe('تنظيم المياه وتوليد الكهرباء.');
  });

  it('rejects a block that contradicts its own tag instead of guessing', () => {
    const four = parseTextProtocolQuestions('*[tf] عبارة\n+أ\n+ب=\n+ج\n+د');
    expect(four.questions).toEqual([]);
    expect(four.problems[0]).toContain('true/false question arrived with 4 options');
    const essayWithOptions = parseTextProtocolQuestions('*[essay] اشرح.\n+خيار\n+خيار آخر');
    expect(essayWithOptions.questions).toEqual([]);
    expect(essayWithOptions.problems[0]).toContain('essay arrived with options');
  });

  it('accepts the tag with loose spacing and either case', () => {
    const result = parseTextProtocolQuestions('*  [ TF ]  عبارة\n+صح=\n+خطأ');
    expect(result.questions[0].type).toBe('tf');
  });
});

describe('reading the mark the sheet printed', () => {
  it('takes a tick copied into the option as the mark and keeps it out of the option text', () => {
    const result = parseTextProtocolQuestions('*ما عاصمة السعودية؟\n+الدمام\n+الرياض ✓\n+تبوك');
    expect(result.questions[0].options).toEqual(['الدمام', 'الرياض', 'تبوك']);
    expect(result.questions[0].correctIndex).toBe(1);
    expect(result.questions[0].answerSource).toBe('marked');
    expect(result.withoutMarkedAnswer).toBe(0);
  });

  it('reports where the key came from and flags a row that has none', () => {
    const result = parseTextProtocolQuestions('*سؤال بلا إجابة\n+أ\n+ب\n\n*سؤال ثان\n+ج\n+د=');
    expect(result.questions[0].answerSource).toBe('none');
    expect(result.questions[0].reviewRequired).toBe(true);
    expect(result.questions[1].answerSource).toBe('marked');
    expect(result.questions[1].reviewRequired).toBe(false);
  });

  it('does not guess when two options carry a glyph', () => {
    const result = parseTextProtocolQuestions('*سؤال\n+أ ✓\n+ب ✓\n+ج');
    expect(result.questions[0].correctIndex).toBe(-1);
    expect(result.questions[0].options).toEqual(['أ', 'ب', 'ج']);
  });
});
