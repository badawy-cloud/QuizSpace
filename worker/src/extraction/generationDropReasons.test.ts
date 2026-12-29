import { describe, expect, it } from 'vitest';
import { validateGeneratedRows } from './gatewayGenerate';

const material = 'Production economics livestock feed cost revenue profit '.repeat(1600); // ~84k chars (C docx size)

describe('TF+essay agent variants at real material sizes', () => {
  it('C20: true_false/صح-خطأ + open/modelAnswer rows all kept', () => {
    const questions = [
      ...Array.from({ length: 10 }, (_, i) => ({
        question: `Feed cost is a variable cost in livestock production system number ${i + 1}.`,
        type: 'true_false', options: ['صح', 'خطأ'], correctAnswer: 'صح',
        rationale: 'Feed is consumed per production cycle, so it varies with output level.',
      })),
      ...Array.from({ length: 10 }, (_, i) => ({
        text: `Explain how production cost affects profit in case ${i + 1}?`,
        type: 'open_ended', options: [], modelAnswer: 'Higher production cost reduces profit when revenue is unchanged because margin shrinks.',
      })),
    ];
    const v = validateGeneratedRows({ questions }, { count: 20, allowedTypes: ['tf', 'essay'], material });
    console.log('C20 raw->kept', v.rawCount, v.questions.length, v.dropReasons);
    expect(v.rawCount).toBe(20);
    expect(v.questions).toHaveLength(20);
    expect(v.questions.filter(q => q.type === 'tf')).toHaveLength(10);
    expect(v.questions.filter(q => q.type === 'essay')).toHaveLength(10);
  });

  it('B auto 30 mixed with alias types kept; drop reasons named', () => {
    const mk = (type: string, i: number) => type === 'mcq'
      ? { text: `Which factor affects production profit most directly ${i}?`, type: 'multiple_choice', choices: ['Feed cost', 'Colour', 'Name', 'Weather only'], correct_index: '0', answer: 'Feed cost', explanation: 'Feed cost directly changes production cost and profit margin.' }
      : type === 'tf'
        ? { text: `Revenue increases when output price rises in system ${i}.`, type: 'boolean', correctAnswer: true, explanation: 'Higher price with same quantity raises total revenue directly.' }
        : { text: `Discuss production systems and profit in topic ${i}?`, type: 'essay', answer: 'Production systems differ in cost structure, so profit depends on feed, labour and revenue.' };
    const questions = [...Array(10)].flatMap((_, i) => [mk('mcq', i), mk('tf', i), mk('essay', i)]);
    questions.unshift({ text: 'into outputs', type: 'essay', answer: 'x' } as any);
    const v = validateGeneratedRows({ questions }, { count: 30, allowedTypes: ['mcq', 'tf', 'essay'], material: material.slice(0, 33000) });
    console.log('Bauto raw->kept', v.rawCount, v.questions.length, v.dropReasons);
    expect(v.questions).toHaveLength(30);
    expect(Object.keys(v.dropReasons).length).toBeGreaterThan(0);
  });
});
