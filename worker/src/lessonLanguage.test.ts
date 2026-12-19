import { describe, expect, it } from 'vitest';
import { buildLessonPrompt } from './whiteboardLesson';

const englishSource = 'Water moves through the atmosphere in a cycle. Evaporation lifts it, condensation forms clouds, and precipitation returns it to the ground.';
const arabicSource = 'تنتقل المياه في الغلاف الجوي في دورة. يرفعها التبخر، ويكوّن التكاثف السحب، ويعيدها الهطول إلى الأرض.';

describe('buildLessonPrompt language rule', () => {
  it('writes an English file in English even when the interface is Arabic', () => {
    const prompt = buildLessonPrompt({ topic: '', lang: 'ar', steps: 5, sourceText: englishSource } as any);
    expect(prompt).toContain('clear simple English');
    expect(prompt).toContain('"lang":"en"');
  });

  it('writes an Arabic file in Arabic even when the interface is English', () => {
    const prompt = buildLessonPrompt({ topic: '', lang: 'en', steps: 5, sourceText: arabicSource } as any);
    expect(prompt).toContain('العربية الفصحى المبسطة');
    expect(prompt).toContain('"lang":"ar"');
  });

  it('falls back to the interface language when the source cannot say', () => {
    const prompt = buildLessonPrompt({ topic: '', lang: 'en', steps: 5, sourceText: '12 34 56 78 90 11 22 33 44 55 66 77 88 99 00 12 34 56 78 90' } as any);
    expect(prompt).toContain('"lang":"en"');
  });
});
