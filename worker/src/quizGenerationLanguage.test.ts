import { describe, expect, it } from 'vitest';
import { quizPrompt, validateGeneratedQuizLanguage } from './routes/aiRoutes';

const english = JSON.stringify({ title: 'Digestive', description: 'Cattle digestion', questions: [{ text: 'What does the rumen do?', type: 'mcq', options: ['Fermentation', 'Absorption'], correctAnswer: 'Fermentation' }] });
const arabic = JSON.stringify({ title: 'الجهاز الهضمي', description: 'أسئلة عن هضم الأبقار', questions: [{ text: 'ما وظيفة الكرش؟', type: 'mcq', options: ['التخمير', 'الامتصاص'], correctAnswer: 'التخمير' }] });

describe('Arabic generation language gate', () => {
  it('rejects an English reply to an Arabic topic so the chain moves to the next provider', () => {
    expect(() => validateGeneratedQuizLanguage('الجهاز الهضمي في الأبقار', english)).toThrow(/not in Arabic/);
  });
  it('accepts an Arabic reply and any reply to an English topic', () => {
    expect(() => validateGeneratedQuizLanguage('الجهاز الهضمي في الأبقار', arabic)).not.toThrow();
    expect(() => validateGeneratedQuizLanguage('Cattle digestion', english)).not.toThrow();
  });
  it('prompt for an Arabic topic demands Arabic and shows Arabic examples', () => {
    const prompt = quizPrompt('الجهاز الهضمي في الأبقار', 5, []);
    expect(prompt).toContain('بالعربية الفصحى فقط');
    expect(prompt).toContain('نص السؤال بالعربية');
    expect(prompt).not.toContain('Option A');
  });
});
