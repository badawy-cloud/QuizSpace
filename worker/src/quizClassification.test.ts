import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  GENERAL_CATEGORY,
  QUIZ_CATEGORIES,
  isRealCategory,
  normalizeCategory,
  sanitizeTags,
} from './quizTaxonomy';
import { classificationMessages, parseClassification } from './quizClassification';

describe('quiz taxonomy', () => {
  it('accepts every category in the list exactly as written', () => {
    for (const category of QUIZ_CATEGORIES) expect(normalizeCategory(category)).toBe(category);
  });

  it('survives diacritics, alef forms, ta marbuta and stray spacing', () => {
    expect(normalizeCategory('  الرياضيات ')).toBe('الرياضيات');
    expect(normalizeCategory('الفيزياء والفلك')).toBe('الفيزياء والفلك');
    expect(normalizeCategory('الحاسوب والبرمجه')).toBe('الحاسوب والبرمجة');
    expect(normalizeCategory('اللغة العربية والادب')).toBe('اللغة العربية والأدب');
  });

  it('understands the English name of a subject', () => {
    expect(normalizeCategory('Veterinary Medicine')).toBe('الطب والصحة');
    expect(normalizeCategory('Endocrinology')).toBe('الطب والصحة');
    expect(normalizeCategory('Computer Science')).toBe('الحاسوب والبرمجة');
  });

  it('files a nearby answer under the subject it names, but never files "عام"', () => {
    expect(normalizeCategory('علم الأحياء الدقيقة')).toBe('الأحياء');
    expect(normalizeCategory('الطب البيطري')).toBe('الطب والصحة');
    expect(normalizeCategory('التربية الرياضية')).toBeNull();
    expect(normalizeCategory('عام')).toBeNull();
    expect(normalizeCategory('General')).toBeNull();
  });

  it('maps the categories that were stored before the taxonomy existed', () => {
    expect(normalizeCategory('برمجة وتقنية')).toBe('الحاسوب والبرمجة');
    expect(normalizeCategory('ذكاء اصطناعي')).toBe('الذكاء الاصطناعي والبيانات');
    expect(normalizeCategory('Meat Control')).toBe('الطب والصحة');
  });

  it('never invents a category', () => {
    expect(normalizeCategory('Cosmo AI')).toBeNull();
    expect(normalizeCategory('شيء جديد تماماً')).toBeNull();
    expect(normalizeCategory('')).toBeNull();
    expect(normalizeCategory(null)).toBeNull();
    expect(normalizeCategory(GENERAL_CATEGORY)).toBeNull();
    expect(isRealCategory(GENERAL_CATEGORY)).toBe(false);
  });
});

describe('quiz tags', () => {
  it('keeps short readable tags, drops the category itself and dedupes', () => {
    expect(sanitizeTags(['القلب', 'الكربوهيدرات', 'القلب', 'الرياضيات'], 'الرياضيات'))
      .toEqual(['القلب', 'الكربوهيدرات']);
  });

  it('caps the list and rejects paragraph-sized tags', () => {
    const tags = sanitizeTags(['أ', 'فسيولوجيا القلب والأوعية الدموية', 'واحد', 'اثنان', 'ثلاثة', 'أربعة', 'خمسة']);
    expect(tags).toEqual(['واحد', 'اثنان', 'ثلاثة', 'أربعة']);
  });

  it('accepts a comma separated string from a chatty model', () => {
    expect(sanitizeTags('البلاغة، النحو')).toEqual(['البلاغة', 'النحو']);
  });
});

describe('classification parsing', () => {
  it('reads JSON wrapped in prose and fences', () => {
    const parsed = parseClassification('إليك النتيجة:\n```json\n{"category":"الكيمياء","tags":["الكربوهيدرات"]}\n```');
    expect(parsed.category).toBe('الكيمياء');
    expect(parsed.tags).toEqual(['الكربوهيدرات']);
  });

  it('treats an unknown category as "could not tell"', () => {
    expect(parseClassification('{"category":"Cosmo AI","tags":["x"]}').category).toBeNull();
  });

  it('returns nothing for text that is not JSON', () => {
    expect(parseClassification('لا أستطيع التحديد')).toEqual({ category: null, tags: [], raw: '' });
  });

  it('asks for a closed list and the quiz content', () => {
    const messages = classificationMessages({ id: 'q1', title: 'اختبار القلب', description: 'تشريح', questions: [{ text: 'ما هو الشريان الأورطي؟' }] });
    const system = String(messages[0].content);
    const user = String(messages[1].content);
    for (const category of QUIZ_CATEGORIES) expect(system).toContain(category);
    expect(system).toContain('أعد JSON فقط');
    expect(user).toContain('اختبار القلب');
    expect(user).toContain('ما هو الشريان الأورطي؟');
  });
});

describe('the classification sweep', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('writes the category back and counts what it did', async () => {
    const patches: Array<{ url: string; body: any }> = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init?: RequestInit) => {
      const body = init?.body ? JSON.parse(String(init.body)) : null;
      if (url.includes('/rest/v1/quizzes?') && (!init?.method || init.method === 'GET')) {
        if (url.includes('select=id&')) return new Response(JSON.stringify([]), { status: 200 });
        return new Response(JSON.stringify([
          { id: 'q1', title: 'Endocrine Hormones Quiz', description: 'hormones', questions: [{ text: 'Which hormone lowers blood glucose?' }], classification_attempts: 0 },
        ]), { status: 200 });
      }
      if (url.includes('/rest/v1/quizzes?id=eq.')) {
        patches.push({ url, body });
        return new Response(null, { status: 204 });
      }
      if (url.includes('api.z.ai')) {
        return new Response(JSON.stringify({
          choices: [{ message: { content: '{"category":"الطب والصحة","tags":["الغدد الصماء","الهرمونات"]}' } }],
        }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    }));

    const { classifyPendingQuizzes } = await import('./quizClassification');
    const env: any = {
      SUPABASE_URL: 'https://x.supabase.co',
      SUPABASE_SERVICE_ROLE_KEY: 'k',
      ZAI_API_KEY: 'z',
    };
    const result = await classifyPendingQuizzes(env);
    expect(result.classified).toBe(1);
    expect(result.general).toBe(0);
    expect(patches[0].body).toMatchObject({
      category: 'الطب والصحة',
      tags: ['الغدد الصماء', 'الهرمونات'],
      category_source: 'ai',
      classification_attempts: 1,
    });
    expect(patches[0].body.classified_at).toBeTruthy();
  });

  it('leaves the quiz unclassified when the model cannot name a subject', async () => {
    const patches: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init?: RequestInit) => {
      const body = init?.body ? JSON.parse(String(init.body)) : null;
      if (url.includes('/rest/v1/quizzes?') && (!init?.method || init.method === 'GET')) {
        if (url.includes('select=id&')) return new Response(JSON.stringify([]), { status: 200 });
        return new Response(JSON.stringify([
          { id: 'q2', title: 'Extracted Quiz', description: '', questions: [], classification_attempts: 1 },
        ]), { status: 200 });
      }
      if (url.includes('/rest/v1/quizzes?id=eq.')) { patches.push(body); return new Response(null, { status: 204 }); }
      if (url.includes('api.z.ai')) {
        return new Response(JSON.stringify({ choices: [{ message: { content: '{"category":"عام","tags":[]}' } }] }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    }));

    const { classifyPendingQuizzes } = await import('./quizClassification');
    const result = await classifyPendingQuizzes({ SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k', ZAI_API_KEY: 'z' } as any);
    expect(result.general).toBe(1);
    expect(result.classified).toBe(0);
    // The row keeps عام: the attempt is recorded, the category is not touched.
    expect(patches[0]).toMatchObject({ classification_attempts: 2 });
    expect(String(patches[0].classification_error)).toContain('no_confident_category');
    expect(patches[0].category).toBeUndefined();
  });
});
