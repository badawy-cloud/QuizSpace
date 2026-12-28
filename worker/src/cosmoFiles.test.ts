import { afterEach, describe, expect, it, vi } from 'vitest';
import { COSMO_FILE_TTL_SECONDS, deleteExpiredCosmoFiles, storeCosmoFile } from './cosmoFiles';

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'svc' } as any;
afterEach(() => vi.restoreAllMocks());

describe('cosmo generated files', () => {
  it('uploads to the private bucket and returns a three-day signed link', async () => {
    const calls: Array<[string, any]> = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init: any) => {
      calls.push([url, init]);
      if (url.endsWith('/sign/cosmo-generated-files/' + calls[1]?.[0].split('/cosmo-generated-files/')[1])) return new Response(JSON.stringify({ signedURL: '/object/sign/cosmo-generated-files/p?token=t' }));
      return new Response('{}', { status: 200 });
    }));
    const out = await storeCosmoFile(env, 'u1', 'pdf', new ArrayBuffer(4));
    expect(out.url).toBe('https://x.supabase.co/storage/v1/object/sign/cosmo-generated-files/p?token=t');
    expect(out.path.startsWith('u1/')).toBe(true);
    expect(JSON.parse(calls[0][1].body).public).toBe(false);
    expect(COSMO_FILE_TTL_SECONDS).toBe(3 * 24 * 3600);
    expect(JSON.parse(calls[2][1].body).expiresIn).toBe(3 * 24 * 3600);
  });
  it('deletes only Cosmo chat files older than three days and keeps fresh ones', async () => {
    const old = new Date(Date.now() - 3 * 24 * 3600_000 - 60_000).toISOString();
    // Two days old is inside the agent window and must survive; so is an hour.
    const fresh = new Date(Date.now() - 2 * 24 * 3600_000).toISOString();
    const deleted: string[][] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init: any) => {
      if (init.method === 'DELETE') { deleted.push(JSON.parse(init.body).prefixes); return new Response('[]'); }
      const prefix = JSON.parse(init.body).prefix;
      if (prefix === '') return new Response(JSON.stringify([{ name: 'u1', id: null }]));
      return new Response(JSON.stringify([{ name: 'a.pdf', id: '1', created_at: old }, { name: 'b.pdf', id: '2', created_at: fresh }]));
    }));
    expect(await deleteExpiredCosmoFiles(env)).toBe(1);
    expect(deleted).toEqual([['u1/a.pdf']]);
  });
});
