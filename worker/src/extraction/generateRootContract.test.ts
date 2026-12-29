import { describe, expect, it } from 'vitest';
import { buildGenerationPrompt, distributeQuota, typeQuota, validateGeneratedRows } from './gatewayGenerate';
import { parseAllowedQuestionTypes } from './prompts';

// Root-cause contract (2026-12-29): prompt quota == validation quota ==
// member's selected types, for every chunk shape the matrix produces.
describe('generate-file root contract', () => {
  it('prompt asks the exact chunk quota, not a rebalanced one', () => {
    const prompt = buildGenerationPrompt({
      material: 'x'.repeat(500), count: 5, allowedTypes: ['tf', 'essay'],
      exactQuota: { mcq: 0, tf: 2, essay: 3 },
    });
    expect(prompt).toContain('tf=2, essay=3');
    expect(prompt).not.toContain('tf=3, essay=2');
  });

  it('alternating chunk quotas sum to the full exact quota', () => {
    const parts = distributeQuota(typeQuota(20, ['tf', 'essay']), [5, 5, 5, 5]);
    expect(parts).toEqual([
      { mcq: 0, tf: 2, essay: 3 }, { mcq: 0, tf: 3, essay: 2 },
      { mcq: 0, tf: 2, essay: 3 }, { mcq: 0, tf: 3, essay: 2 },
    ]);
    const auto = distributeQuota(typeQuota(30, ['mcq', 'tf', 'essay']), [5, 5, 5, 5, 5, 5]);
    expect(auto.reduce((a, q) => ({ mcq: a.mcq + q.mcq, tf: a.tf + q.tf, essay: a.essay + q.essay }), { mcq: 0, tf: 0, essay: 0 }))
      .toEqual({ mcq: 10, tf: 10, essay: 10 });
  });

  it('no type marker means all three types, never mcq-only', () => {
    expect(parseAllowedQuestionTypes('')).toEqual(['mcq', 'tf', 'essay']);
    expect(parseAllowedQuestionTypes(undefined)).toEqual(['mcq', 'tf', 'essay']);
    expect(parseAllowedQuestionTypes('[QUESTION_TYPES_ALLOWED:tf,essay]')).toEqual(['tf', 'essay']);
  });

  it('correction validation keeps exactly the needed quota', () => {
    const rows = { questions: [
      { text: 'الماء يغلي عند مئة درجة مئوية عند مستوى سطح البحر.', type: 'tf', options: ['True', 'False'], correctIndex: 0, correctAnswer: 'True', explanation: 'درجة غليان الماء عند مستوى سطح البحر هي مئة درجة مئوية.' },
      { text: 'اشرح دورة الماء في الطبيعة بالتفصيل؟', type: 'essay', options: [], correctIndex: -1, correctAnswer: 'تبخر ثم تكاثف ثم هطول ثم تجمع.', explanation: 'دورة الماء تشمل التبخر والتكاثف والهطول والتجمع.' },
      { text: 'اشرح أهمية الماء للنبات؟', type: 'essay', options: [], correctIndex: -1, correctAnswer: 'الماء أساسي للبناء الضوئي ونقل الغذاء.', explanation: 'يحتاج النبات الماء للبناء الضوئي ونقل الأملاح.' },
    ] };
    const v = validateGeneratedRows(rows, { count: 2, allowedTypes: ['tf', 'essay'], exactQuota: { mcq: 0, tf: 1, essay: 1 } });
    expect(v.questions).toHaveLength(2);
    expect(v.questions.map(q => q.type)).toEqual(['tf', 'essay']);
  });
});
