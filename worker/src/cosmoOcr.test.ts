import { describe, expect, it, afterEach, vi } from 'vitest';
import { cleanOcrText, COSMO_OCR_DOCUMENT_MAX_PAGES, COSMO_OCR_MAX_PAGES, ocrPages, validateOcrRequest } from './cosmoOcr';
import { SUBQ_VISION_MODEL } from './providerChain';
import type { Env } from './platform';

const env = { XKIRO_API_KEY: 'test-key', SUPABASE_URL: 'https://x.supabase.co', SUPABASE_ANON_KEY: 'anon', ALLOWED_ORIGIN: '*' } as unknown as Env;
const page = (data = 'aGVsbG8=', pageNumber = 1) => ({ page: pageNumber, data, mimeType: 'image/jpeg' });

function reply(text: string) {
  return { ok: true, json: async () => ({ choices: [{ message: { content: text } }] }) } as unknown as Response;
}

afterEach(() => { vi.unstubAllGlobals(); });

describe('cleanOcrText', () => {
  it('keeps the page itself', () => {
    expect(cleanOcrText('  الخلية هي وحدة بناء الكائن الحي  ')).toBe('الخلية هي وحدة بناء الكائن الحي');
  });

  it('drops a fence and a label the model wrapped the page in', () => {
    expect(cleanOcrText('```\nالنص: الخلية\n```')).toBe('الخلية');
    expect(cleanOcrText('Transcript: Mitochondria\nProduce ATP')).toBe('Mitochondria\nProduce ATP');
  });

  it('treats the empty markers as an empty page, not as text', () => {
    expect(cleanOcrText('EMPTY')).toBe('');
    expect(cleanOcrText('[EMPTY]')).toBe('');
    expect(cleanOcrText('لا يوجد نص')).toBe('');
  });
});

describe('validateOcrRequest', () => {
  it('refuses a request with no pages', () => {
    expect(validateOcrRequest({ pages: [] }).ok).toBe(false);
    expect(validateOcrRequest(null).ok).toBe(false);
  });

  it('refuses more pages than the cap, naming the cap', () => {
    const result = validateOcrRequest({ pages: Array.from({ length: COSMO_OCR_MAX_PAGES + 1 }, () => page()) });
    expect(result.ok).toBe(false);
    expect(result.error).toContain(String(COSMO_OCR_MAX_PAGES));
  });

  it('refuses a type it cannot read and an oversized page', () => {
    const bad = validateOcrRequest({ pages: [{ data: 'aGk=', mimeType: 'application/pdf' }] });
    expect(bad.ok).toBe(false);
    expect(bad.status).toBe(415);
    const huge = validateOcrRequest({ pages: [{ data: 'a'.repeat(6_000_000), mimeType: 'image/png' }] });
    expect(huge.ok).toBe(false);
    expect(huge.status).toBe(413);
  });

  it('accepts later document page numbers within the document cap', () => {
    const ok = validateOcrRequest({ pages: [{ page: 48, data: 'aGVsbG8=', mimeType: 'image/jpeg' }] });
    expect(ok.ok).toBe(true);
    expect(COSMO_OCR_DOCUMENT_MAX_PAGES).toBe(50);
  });

  it('accepts text-only pages and mixed pages in page order', () => {
    const ok = validateOcrRequest({ pages: [{ page: 2, data: 'aGVsbG8=', mimeType: 'image/jpeg' }, { page: 1, text: 'نص الصفحة الأولى' }] });
    expect(ok.ok).toBe(true);
    expect(ok.pages?.map(p => p.page)).toEqual([1, 2]);
    expect(ok.pages?.[0].text).toBe('نص الصفحة الأولى');
  });
});

describe('ocrPages', () => {
  it('keeps text-layer pages free and sends only image pages to providers', async () => {
    let calls = 0;
    vi.stubGlobal('fetch', vi.fn(async () => { calls += 1; return reply('نص من الصورة'); }));
    const result = await ocrPages(env, [
      { page: 1, text: 'النص الأصلي من الصفحة الأولى' },
      { page: 2, data: 'aGVsbG8=', mimeType: 'image/jpeg' },
      { page: 3, text: 'النص الأصلي من الصفحة الثالثة' },
    ]);
    expect(calls).toBe(1);
    expect(result.pages.map(p => p.page)).toEqual([1, 2, 3]);
    expect(result.pages.map(p => p.text)).toEqual(['النص الأصلي من الصفحة الأولى', 'نص من الصورة', 'النص الأصلي من الصفحة الثالثة']);
  });

  it('transcribes every page in order and reports the character count', async () => {
    const texts = ['الصفحة الأولى', 'Page two', 'الثالثة'];
    let call = 0;
    vi.stubGlobal('fetch', vi.fn(async () => reply(texts[call++])));
    const result = await ocrPages(env, [page('aGVsbG8=', 1), page('aGVsbG8=', 2), page('aGVsbG8=', 3)]);
    expect(result.pages.map((p) => p.text)).toEqual(texts);
    expect(result.failed).toEqual([]);
    expect(result.chars).toBe(texts.join('\n\n').length);
  });

  it('names the model that read the pages instead of a bare "ocr"', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => reply('نص الصفحة')));
    const result = await ocrPages(env, [page()]);
    expect(result.provider).toBe('xkiro');
    expect(result.model).toBe(SUBQ_VISION_MODEL);
    expect(result.failures).toEqual([]);
  });

  it('keeps the reason a page could not be read', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => ({ ok: false, status: 500, text: async () => 'boom', json: async () => ({}) }) as unknown as Response));
    const result = await ocrPages(env, [page()]);
    expect(result.failed).toEqual([1]);
    expect(result.failures[0].provider).toBe('xkiro');
    // Both xKiro models were asked; the failure names the model that was tried last and the reason.
    expect(result.failures[0].message).toContain('500');
  });

  it('names the page that failed instead of dropping it silently', async () => {
    // One page whose read fails on every model it is sent to, between two pages that read fine.
    const failing = 'cGFnZS0y';
    vi.stubGlobal('fetch', vi.fn(async (_input: RequestInfo | URL, init: RequestInit = {}) => {
      const body = String(init.body || '');
      if (body.includes(failing)) return { ok: false, status: 500, json: async () => ({}) } as unknown as Response;
      return reply(body.includes('cGFnZS0x') ? 'صفحة 1' : 'صفحة 3');
    }));
    const result = await ocrPages(env, [page('cGFnZS0x', 1), page(failing, 2), page('cGFnZS0z', 3)]);
    expect(result.failed).toEqual([2]);
    expect(result.pages[0].text).toBe('صفحة 1');
    expect(result.pages[1].text).toBe('');
    expect(result.pages[2].text).toBe('صفحة 3');
  });

  it('never asks for more than the page cap, even when the client sends more', async () => {
    const fetchMock = vi.fn(async () => reply('نص'));
    vi.stubGlobal('fetch', fetchMock);
    const result = await ocrPages(env, Array.from({ length: COSMO_OCR_MAX_PAGES + 3 }, (_, i) => page('aGVsbG8=', i + 1)));
    expect(fetchMock).toHaveBeenCalledTimes(COSMO_OCR_MAX_PAGES);
    expect(result.pages).toHaveLength(COSMO_OCR_MAX_PAGES);
  });

  it('marks an empty page as empty rather than inventing text for it', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => reply('EMPTY')));
    const result = await ocrPages(env, [page()]);
    expect(result.pages[0].text).toBe('');
    expect(result.failed).toEqual([]);
  });
});

describe('buildCosmoUserContent with OCR text', () => {
  it('uses the transcription instead of reading the pages a second time', async () => {
    const { buildCosmoUserContent } = await import('./routes/aiRoutes');
    const body = {
      prompt: 'لخصلي الصفحة',
      attachment: { data: 'aGVsbG8=', mimeType: 'image/jpeg', name: 'scan.jpg', kind: 'image' },
      ocrText: 'الخلية هي وحدة بناء الكائن الحي',
    };
    const content = String(await buildCosmoUserContent(body, env));
    expect(content).toContain('الخلية هي وحدة بناء الكائن الحي');
    expect(content).toContain('Extraction method: ocr');
    expect(content).not.toContain('تحليل بصري');
  });

  it('falls back to the normal attachment path when there is no transcription', async () => {
    const { buildCosmoUserContent } = await import('./routes/aiRoutes');
    vi.stubGlobal('fetch', vi.fn(async () => reply('تحليل بصري للمرفق')));
    const content = String(await buildCosmoUserContent({
      prompt: 'شوف الصورة',
      attachment: { data: 'aGVsbG8=', mimeType: 'image/jpeg', name: 'scan.jpg', kind: 'image' },
    }, env));
    expect(content).toContain('شوف الصورة');
  });
});
