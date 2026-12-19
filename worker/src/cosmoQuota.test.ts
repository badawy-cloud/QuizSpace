import { afterEach, describe, expect, it, vi } from 'vitest';
import { COSMO_DAILY_FILES, COSMO_DAILY_REQUESTS, COSMO_MAX_UPLOAD_B64, checkCosmoQuota, uploadTooLarge } from './cosmoQuota';

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k', SUPABASE_ANON_KEY: 'a' } as any;
const counts = (requests: number, files: number, ocr = 0) => {
  vi.stubGlobal('fetch', vi.fn(async (url: string) => {
    const u = String(url);
    const n = u.includes('operation=eq.cosmo_file') ? files : u.includes('operation=eq.cosmo_ocr') ? ocr : requests;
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
  it('counts the two operations separately', async () => {
    counts(119, 0);
    expect((await checkCosmoQuota(env, 'u1', 'file')).ok).toBe(true);
  });
  it('lets the request through when the counter itself is unavailable, and logs it as an error', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response('nope', { status: 500 })));
    const spy = vi.spyOn(console, 'error').mockImplementation(() => {});
    const verdict = await checkCosmoQuota(env, 'u1', 'request');
    expect(verdict.ok).toBe(true);
    if (verdict.ok) expect(verdict.usage).toBeNull();
    expect(spy).toHaveBeenCalled();
    expect(JSON.stringify(spy.mock.calls)).toContain('u1');
    spy.mockRestore();
  });
  it('caps uploads at the byte limit', () => {
    expect(uploadTooLarge(1000)).toBe(false);
    expect(uploadTooLarge(COSMO_MAX_UPLOAD_B64)).toBe(false);
    expect(uploadTooLarge(COSMO_MAX_UPLOAD_B64 + 1)).toBe(true);
  });
});
