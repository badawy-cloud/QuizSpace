import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { COSMO_DAILY_FILES, COSMO_DAILY_PREVIEWS, COSMO_DAILY_REQUESTS, COSMO_MAX_UPLOAD_B64, checkCosmoQuota, uploadTooLarge } from './cosmoQuota';

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k', SUPABASE_ANON_KEY: 'a' } as any;
const counts = (requests: number, files: number, ocr = 0, deferred = 0, previews = 0) => {
  vi.stubGlobal('fetch', vi.fn(async (url: string) => {
    const u = String(url);
    const n = u.includes('operation=eq.cosmo_preview') ? previews
      : u.includes('operation=eq.cosmo_file') ? files
      : u.includes('operation=eq.cosmo_ocr') ? ocr
      : u.includes('operation=eq.cosmo_deferred') ? deferred
      : requests;
    return new Response('[]', { status: 200, headers: { 'content-range': `0-0/${n}` } });
  }));
};

afterEach(() => vi.unstubAllGlobals());

describe('cosmo daily caps', () => {
  it('allows a request under the cap and refuses the one that reaches it', async () => {
    counts(COSMO_DAILY_REQUESTS - 1, 0);
    expect((await checkCosmoQuota(env, 'u1', 'request')).ok).toBe(true);
    counts(COSMO_DAILY_REQUESTS, 0);
    const verdict = await checkCosmoQuota(env, 'u1', 'request');
    expect(verdict.ok).toBe(false);
    if (!verdict.ok) {
      expect(verdict.status).toBe(429);
      expect(verdict.code).toBe('cosmo_daily_requests');
      expect(verdict.message).toContain('طلبات كوزمو');
      expect(verdict.message).toContain(String(COSMO_DAILY_REQUESTS));
    }
  });
  it('refuses a file once the daily file cap is reached, and says so in Arabic', async () => {
    counts(3, COSMO_DAILY_FILES);
    const verdict = await checkCosmoQuota(env, 'u1', 'file');
    expect(verdict.ok).toBe(false);
    if (!verdict.ok) {
      expect(verdict.code).toBe('cosmo_daily_files');
      expect(verdict.message).toContain('الملفات');
    }
  });
  it('counts cosmo_ocr against the same request cap as a chat request', async () => {
    counts(0, 0, COSMO_DAILY_REQUESTS);
    const verdict = await checkCosmoQuota(env, 'u1', 'request');
    expect(verdict.ok).toBe(false);
    if (!verdict.ok) expect(verdict.code).toBe('cosmo_daily_requests');
  });
  it('counts deferred file turns against the request cap, once', async () => {
    counts(0, 0, 0, COSMO_DAILY_REQUESTS);
    const verdict = await checkCosmoQuota(env, 'u1', 'request');
    expect(verdict.ok).toBe(false);
    if (!verdict.ok) expect(verdict.code).toBe('cosmo_daily_requests');
    counts(COSMO_DAILY_REQUESTS - 1, 0, 0, 0);
    expect((await checkCosmoQuota(env, 'u1', 'request')).ok).toBe(true);
  });
  it('does not count failed turns against the cap', async () => {
    const seen: string[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string) => {
      seen.push(String(url));
      return new Response('[]', { status: 200, headers: { 'content-range': '0-0/0' } });
    }));
    await checkCosmoQuota(env, 'u1', 'request');
    expect(seen.length).toBeGreaterThan(0);
    const countsSeen = seen.filter(url => url.includes('ai_performance_logs'));
    expect(countsSeen.length).toBe(5);
    for (const url of countsSeen) expect(url).toContain('or=(status.is.null,status.neq.error)');
  });
  it('counts the two operations separately', async () => {
    counts(119, 0);
    expect((await checkCosmoQuota(env, 'u1', 'file')).ok).toBe(true);
  });
  it('refuses with an honest Arabic 503 when the counter itself is unavailable, and logs it', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response('nope', { status: 500 })));
    const spy = vi.spyOn(console, 'error').mockImplementation(() => {});
    const verdict = await checkCosmoQuota(env, 'u1', 'request');
    expect(verdict.ok).toBe(false);
    if (!verdict.ok) {
      expect(verdict.status).toBe(503);
      expect(verdict.code).toBe('cosmo_quota_unavailable');
      expect(verdict.message).toContain('مفيش حاجة اتخصمت');
    }
    expect(spy).toHaveBeenCalled();
    expect(JSON.stringify(spy.mock.calls)).toContain('u1');
    spy.mockRestore();
  });
  it('leaves a named test address unmetered on chat, the way the OCR path already was', async () => {
    counts(COSMO_DAILY_REQUESTS + 40, COSMO_DAILY_FILES);
    const listed = { ...env, COSMO_UNMETERED_EMAILS: 'qa@example.com, Owner@Example.com' } as any;
    // Chat is the counter that was missing the address: the OCR and file doors passed it, this one did not.
    expect((await checkCosmoQuota(listed, 'u1', 'request', 'qa@example.com')).ok).toBe(true);
    expect((await checkCosmoQuota(listed, 'u1', 'request', 'owner@example.com')).ok).toBe(true);
    expect((await checkCosmoQuota(listed, 'u1', 'file', 'qa@example.com')).ok).toBe(true);
    // Anyone not named keeps the cap exactly as it was.
    expect((await checkCosmoQuota(listed, 'u1', 'request', 'member@example.com')).ok).toBe(false);
    expect((await checkCosmoQuota(listed, 'u1', 'request', '')).ok).toBe(false);
  });

  it('counts previews against their own ceiling, not the file cap', async () => {
    counts(0, COSMO_DAILY_FILES, 0, 0, COSMO_DAILY_PREVIEWS - 1);
    expect((await checkCosmoQuota(env, 'u1', 'preview')).ok).toBe(true);
    counts(0, 0, 0, 0, COSMO_DAILY_PREVIEWS);
    const verdict = await checkCosmoQuota(env, 'u1', 'preview');
    expect(verdict.ok).toBe(false);
    if (!verdict.ok) expect(verdict.code).toBe('cosmo_daily_previews');
  });
  it('caps uploads at the byte limit', () => {
    expect(uploadTooLarge(1000)).toBe(false);
    expect(uploadTooLarge(COSMO_MAX_UPLOAD_B64)).toBe(false);
    expect(uploadTooLarge(COSMO_MAX_UPLOAD_B64 + 1)).toBe(true);
  });
});

describe('every Cosmo door passes the caller\'s address to the cap', () => {
  it('the chat routes and the file tools read the email from the token', () => {
    const routes = readFileSync(resolve(process.cwd(), 'worker/src/routes/aiRoutes.ts'), 'utf8');
    const tools = readFileSync(resolve(process.cwd(), 'worker/src/cosmoTools.ts'), 'utf8');
    // Chat (three call sites) and the two file-tool doors. The OCR and file routes already did this; the chat
    // counter did not, which is why a named test address was still refused on chat.
    const chatSites = routes.split("checkCosmoQuota(env, userId, 'request', emailFromAuthHeader(authHeader))").length - 1;
    expect(chatSites).toBe(3);
    expect(routes).not.toMatch(/checkCosmoQuota\(env, userId, 'request'\)/);
    expect(tools).toContain("checkCosmoQuota(ctx.env, ctx.userId, 'file', emailFromAuthHeader(ctx.request.headers.get('Authorization')))");
    expect(tools).not.toMatch(/checkCosmoQuota\(ctx\.env, ctx\.userId, 'file'\)/);
  });
});
