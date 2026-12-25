import { describe, expect, it } from 'vitest';
import { attachLabeledAnswers } from './modelAnswerLines';

describe('attachLabeledAnswers', () => {
  it('gives an essay its model answer from the labelled line', () => {
    const section = [
      'اشرح دور الكلوروفيل في البناء الضوئي.',
      'الإجابة النموذجية: يمتص الكلوروفيل ضوء الشمس ويحوله إلى طاقة كيميائية.',
    ].join('\n');
    const rows: any[] = [{ text: 'اشرح دور الكلوروفيل في البناء الضوئي.', type: 'essay', options: [], correctIndex: 0 }];
    const { rows: out, report } = attachLabeledAnswers(rows, section);
    expect(out).toHaveLength(1);
    expect(out[0].correctAnswer).toContain('يمتص الكلوروفيل');
    expect(out[0].answerSource).toBe('marked');
    expect(report.attached).toBe(1);
  });

  it('marks the option a labelled answer points at instead of adding it as a new option', () => {
    const section = [
      'أي تركيب يمتص الضوء في الورقة؟',
      'أ) الكلوروفيل',
      'ب) الجدار الخلوي',
      'الإجابة النموذجية: الكلوروفيل',
    ].join('\n');
    const rows: any[] = [{ text: 'أي تركيب يمتص الضوء في الورقة؟', type: 'mcq', options: ['الكلوروفيل', 'الجدار الخلوي'], correctIndex: -1 }];
    const { rows: out } = attachLabeledAnswers(rows, section);
    expect(out[0].correctIndex).toBe(0);
    expect(out[0].answerSource).toBe('marked');
    expect(out[0].options).toHaveLength(2);
  });

  it('reads a true/false key label', () => {
    const section = ['الشمس كوكب في المجموعة الشمسية.', 'الإجابة: خطأ'].join('\n');
    const rows: any[] = [{ text: 'الشمس كوكب في المجموعة الشمسية.', type: 'tf', options: ['صح', 'خطأ'], correctIndex: -1 }];
    const { rows: out } = attachLabeledAnswers(rows, section);
    expect(out[0].correctIndex).toBe(1);
    expect(out[0].answerSource).toBe('marked');
  });

  it('removes a label that arrived as a question and names it', () => {
    const section = ['الإجابة النموذجية: يمتد الكولوروفيل حول ضوء الشمس.', 'ما هي وظيفة الجذور؟'].join('\n');
    const rows: any[] = [
      { text: 'الإجابة النموذجية: يمتد الكولوروفيل حول ضوء الشمس.', type: 'essay', options: [], correctIndex: 0 },
      { text: 'ما هي وظيفة الجذور؟', type: 'essay', options: [], correctIndex: 0 },
    ];
    const { rows: out, report } = attachLabeledAnswers(rows, section);
    expect(out).toHaveLength(1);
    expect(out[0].text).toContain('وظيفة الجذور');
    expect(report.dropped).toBe(1);
    expect(report.droppedSamples[0]).toContain('الإجابة النموذجية');
  });

  it('lets the printed line override a mark when its letter and its wording agree', () => {
    const section = ['أي تركيب يمتص الضوء؟', 'الإجابة النموذجية: الكلوروفيل'].join('\n');
    const rows: any[] = [{ text: 'أي تركيب يمتص الضوء؟', type: 'mcq', options: ['الكلوروفيل', 'الجدار'], correctIndex: 1 }];
    const { rows: out, report } = attachLabeledAnswers(rows, section);
    expect(out[0].correctIndex).toBe(0);
    expect(out[0].answerSource).toBe('label');
    expect(report.overrode).toBe(1);
  });

  it('lets the words win when the letter points elsewhere and the words are one option exactly', () => {
    // The row lists the options in a different order from the sheet, so the letter (ب) and the words
    // name different rows. The band prints the option's own text, so the words are the file's reading
    // and the letter is the half that depends on the transcription's order.
    const section = ['أي تركيب يمتص الضوء؟', 'الإجابة الصحيحة: (ب) الكلوروفيل'].join('\n');
    const rows: any[] = [{ text: 'أي تركيب يمتص الضوء؟', type: 'mcq', options: ['الكلوروفيل', 'الجدار'], correctIndex: 1 }];
    const { rows: out, report } = attachLabeledAnswers(rows, section);
    expect(out[0].correctIndex).toBe(0);
    expect(report.wordingWon).toBe(1);
    expect(report.disagreed).toBe(0);
  });

  it('decides nothing when the words are a near match or a tie', () => {
    const near = ['أي تركيب يمتص الضوء؟', 'الإجابة الصحيحة: (ب) الكلوروفيل الأخضر'].join('\n');
    const nearRows: any[] = [{ text: 'أي تركيب يمتص الضوء؟', type: 'mcq', options: ['الكلوروفيل', 'الجدار'], correctIndex: 1 }];
    expect(attachLabeledAnswers(nearRows, near).rows[0].correctIndex).toBe(1);

    const tie = ['أي تركيب يمتص الضوء؟', 'الإجابة الصحيحة: (ب) الجدار'].join('\n');
    const tieRows: any[] = [{ text: 'أي تركيب يمتص الضوء؟', type: 'mcq', options: ['الجدار', 'الجدار'], correctIndex: 0 }];
    const tieResult = attachLabeledAnswers(tieRows, tie);
    expect(tieResult.report.wordingWon).toBe(0);
    expect(tieResult.report.disagreed).toBe(1);
  });

  it('says nothing about a section with no label', () => {
    const section = 'ما هي وظيفة الجذور؟\nتمتص الماء والأملاح من التربة.';
    const rows: any[] = [{ text: 'ما هي وظيفة الجذور؟', type: 'essay', options: [], correctIndex: 0 }];
    const { rows: out, report } = attachLabeledAnswers(rows, section);
    expect(out).toHaveLength(1);
    expect(report).toEqual({ attached: 0, labels: 0, usable: 0, overrode: 0, disagreed: 0, wordingWon: 0, dropped: 0, droppedSamples: [] });
  });
});

describe('a printed letter in capitals', () => {
  // The booklet export prints its band as «الإجابة الصحيحة: (A) 1948» and its option chips as capitals.
  // The letter table holds lower case only, so a capital A resolved to nothing and the whole key was
  // dropped: on a live 50-question export all 50 printed keys went missing that way.
  it('reads A through D as the same vocabulary as أ through د', () => {
    const section = ['صدر الإعلان في عام:', '1948 A 1945 B', 'الإجابة الصحيحة: (A) 1948'].join('\n');
    const rows: any[] = [{ text: 'صدر الإعلان في عام:', type: 'mcq', options: ['1948 A', '1945 B'], correctIndex: 1 }];
    const { rows: out, report } = attachLabeledAnswers(rows, section);
    expect(out[0].correctIndex).toBe(0);
    expect(report.overrode).toBe(1);
  });
});

describe('a row whose stem opens with words the file never printed', () => {
  it('still finds its place in the text, so the printed key can attach', () => {
    const section = [
      'صدر الإعلان العالمي لحقوق الإنسان في عام:',
      '1948 A 1945 B',
      'الإجابة الصحيحة: (B) 1945',
    ].join('\n');
    const rows: any[] = [{ text: 'حسب النص، صدر الإعلان العالمي لحقوق الإنسان في عام:', type: 'mcq', options: ['1948 A', '1945 B'], correctIndex: 0 }];
    const { rows: out } = attachLabeledAnswers(rows, section);
    expect(out[0].correctIndex).toBe(1);
  });
});
