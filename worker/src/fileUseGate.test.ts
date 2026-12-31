import { afterEach, describe, expect, it, vi } from 'vitest';
import { resetPlanCacheForTests } from './aiDailyCaps';
import { FILE_USE_LIMITS, fileUseLimitMessage, refundFileUse, reserveFileUse, validFileUseKey } from './fileUseGate';

const env = {
  SUPABASE_URL: 'https://project.supabase.co',
  SUPABASE_ANON_KEY: 'anon-key',
  SUPABASE_SERVICE_ROLE_KEY: 'service-role-key-for-tests',
} as never;

const future = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString();
const PLAN_ROWS: Record<string, Record<string, unknown>> = {
  free: { is_premium: false, is_lifetime: false, is_founder: false, renewal_date: null, plan_id: 'free', plan_name: 'Free' },
  silver: { is_premium: true, is_lifetime: false, is_founder: false, renewal_date: future, plan_id: 'silver', plan_name: 'Silver' },
  gold: { is_premium: true, is_lifetime: false, is_founder: false, renewal_date: future, plan_id: 'gold', plan_name: 'Gold' },
  diamond: { is_premium: true, is_lifetime: false, is_founder: false, renewal_date: future, plan_id: 'diamond', plan_name: 'Diamond' },
};

/** Stubs the plan read and the ledger RPC; records the limit the worker asked for. */
function stubLedger(plan: string, rpc: { status: number; body: unknown }) {
  const asked: Array<Record<string, unknown>> = [];
  vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
    if (url.includes('/rest/v1/users?')) {
      return new Response(JSON.stringify([PLAN_ROWS[plan]]), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (url.includes('/rest/v1/rpc/')) {
      asked.push(JSON.parse(String(init?.body || '{}')) as Record<string, unknown>);
      return new Response(JSON.stringify(rpc.body), { status: rpc.status, headers: { 'Content-Type': 'application/json' } });
    }
    return new Response('{}', { status: 200 });
  });
  return asked;
}

afterEach(() => {
  resetPlanCacheForTests();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('reserveFileUse', () => {
  it('asks the ledger for the Free promise: 3 file uses a day', async () => {
    const asked = stubLedger('free', { status: 200, body: { ok: true, code: 'reserved', used: 1, limit: 3 } });
    const verdict = await reserveFileUse(env, 'user-free', 'run-key-00000001', 'extraction_job');
    expect(verdict).toMatchObject({ ok: true, used: 1, limit: 3, plan: 'free' });
    expect(asked[0]).toMatchObject({ p_user_id: 'user-free', p_use_key: 'run-key-00000001', p_limit: 3, p_max_substeps: null });
  });

  it('keeps paid plans at their existing ceilings', async () => {
    for (const plan of ['silver', 'gold', 'diamond'] as const) {
      const asked = stubLedger(plan, { status: 200, body: { ok: true, code: 'reserved', used: 1, limit: FILE_USE_LIMITS[plan] } });
      const verdict = await reserveFileUse(env, `user-${plan}`, 'run-key-00000002', 'generate_file');
      expect(verdict.ok, plan).toBe(true);
      expect(asked[0]?.p_limit, plan).toBe(FILE_USE_LIMITS[plan]);
      resetPlanCacheForTests();
      vi.unstubAllGlobals();
    }
    expect(FILE_USE_LIMITS).toEqual({ free: 3, silver: 50, gold: 600, diamond: 1200 });
  });

  it('refuses over the limit with the honest Arabic sentence and a 429', async () => {
    stubLedger('free', { status: 200, body: { ok: false, code: 'file_use_daily_limit', used: 3, limit: 3 } });
    const verdict = await reserveFileUse(env, 'user-free', 'run-key-00000003', 'generate_file');
    expect(verdict.ok).toBe(false);
    expect(verdict.status).toBe(429);
    expect(verdict.code).toBe('file_use_daily_limit');
    expect(verdict.message).toBe(fileUseLimitMessage('free', 3));
    expect(verdict.message).toContain('3 مرات في اليوم');
    expect(verdict.message).toContain('استخراج أو توليد');
  });

  it('fails closed with a retryable 503 when the ledger cannot be read', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    stubLedger('free', { status: 500, body: { message: 'boom' } });
    const verdict = await reserveFileUse(env, 'user-free', 'run-key-00000004', 'extraction_job');
    expect(verdict).toMatchObject({ ok: false, status: 503, code: 'file_use_unavailable' });
  });

  it('fails open only while the ledger function itself is not deployed yet', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    stubLedger('gold', { status: 404, body: { code: 'PGRST202' } });
    const verdict = await reserveFileUse(env, 'user-gold', 'run-key-00000005', 'generate_file');
    expect(verdict.ok).toBe(true);
  });

  it('claims sub-steps on the same reservation when asked', async () => {
    const asked = stubLedger('free', { status: 200, body: { ok: true, code: 'already_reserved', used: 1, limit: 3, already: true } });
    const verdict = await reserveFileUse(env, 'user-free', 'run-key-00000006', 'cosmo_ocr', { maxSubsteps: 80 });
    expect(verdict).toMatchObject({ ok: true, already: true, used: 1 });
    expect(asked[0]?.p_max_substeps).toBe(80);
  });
});

describe('refundFileUse and key shape', () => {
  it('refunds through the ledger RPC', async () => {
    const asked = stubLedger('free', { status: 200, body: true });
    await refundFileUse(env, 'user-free', 'run-key-00000007');
    expect(asked[0]).toEqual({ p_user_id: 'user-free', p_use_key: 'run-key-00000007' });
  });

  it('accepts only bounded printable run keys', () => {
    expect(validFileUseKey('123e4567-e89b-12d3-a456-426614174000')).toBe('123e4567-e89b-12d3-a456-426614174000');
    expect(validFileUseKey('short')).toBeNull();
    expect(validFileUseKey('has spaces in it........')).toBeNull();
    expect(validFileUseKey(null)).toBeNull();
    expect(validFileUseKey('x'.repeat(200))).toBeNull();
  });
});
