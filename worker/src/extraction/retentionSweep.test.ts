import { afterEach, describe, expect, it, vi } from 'vitest';
import { deleteStaleExtractionUploads, EXTRACTION_UPLOAD_RETENTION_HOURS } from './storage';

/**
 * Owner's order (2026-12-28): an uploaded file stays at most 3 hours, then it is deleted
 * completely. This proves the sweep really deletes: a file older than the window is sent to
 * storage DELETE, a fresh file inside the window is kept so extraction keeps working.
 */
describe('extraction upload retention sweep', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('deletes uploads older than 3 hours and keeps fresh ones', async () => {
    expect(EXTRACTION_UPLOAD_RETENTION_HOURS).toBe(3);
    const now = Date.now();
    const old = new Date(now - 3 * 60 * 60 * 1000 - 60_000).toISOString();
    const fresh = new Date(now - 60_000).toISOString();
    const deleted: string[][] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init?: RequestInit) => {
      if (init?.method === 'DELETE') {
        deleted.push(JSON.parse(String(init.body)).prefixes);
        return new Response('[]', { status: 200 });
      }
      const { prefix } = JSON.parse(String(init?.body || '{}'));
      const entries = prefix === ''
        ? [{ name: 'user-1', id: null }, { name: 'deferred', id: null }]
        : prefix === 'user-1'
          ? [{ name: 'job-old', id: null }, { name: 'job-fresh', id: null }]
          : prefix === 'user-1/job-old'
            ? [{ name: 'old.pdf', id: '1', created_at: old }]
            : [{ name: 'fresh.pdf', id: '2', created_at: fresh }];
      return new Response(JSON.stringify(entries), { status: 200 });
    }));

    const count = await deleteStaleExtractionUploads({
      SUPABASE_URL: 'https://example.supabase.co',
      SUPABASE_SERVICE_ROLE_KEY: 'test-key',
    } as never);

    expect(count).toBe(1);
    expect(deleted).toEqual([['user-1/job-old/old.pdf']]);
    // The Cosmo deferred/ prefix (three-day retention) is never listed or
    // deleted by the three-hour create-flow sweep.
    expect(JSON.stringify(deleted)).not.toContain('deferred');
  });
});
