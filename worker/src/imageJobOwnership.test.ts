import { describe, expect, it } from 'vitest';
import { ownedImageJobKeyIndex, recordImageJob } from './imageJobOwnership';

const env = {
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'service-key-not-real',
} as any;

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
}

describe('image job ownership', () => {
  it('records owner, job and key index with the 3-day expiry', async () => {
    const calls: Array<{ url: string; init?: RequestInit }> = [];
    const fetchFn = (async (url: string, init?: RequestInit) => {
      calls.push({ url: String(url), init });
      return jsonResponse(null, init?.method === 'DELETE' ? 204 : 201);
    }) as typeof fetch;
    await recordImageJob(env, { userId: 'u1', jobId: 'job-1', keyIndex: 2 }, fetchFn, () => 0);
    const insert = calls.find(call => call.init?.method === 'POST');
    expect(insert?.url).toContain('/rest/v1/cosmo_image_jobs');
    const body = JSON.parse(String(insert?.init?.body));
    expect(body).toMatchObject({ job_id: 'job-1', user_id: 'u1', key_index: 2 });
    expect(body.expires_at).toBe(new Date(3 * 24 * 60 * 60 * 1000).toISOString());
    expect(body).not.toHaveProperty('prompt');
  });

  it('incognito jobs expire within the hour', async () => {
    let inserted: any = null;
    const fetchFn = (async (_url: string, init?: RequestInit) => {
      if (init?.method === 'POST') inserted = JSON.parse(String(init.body));
      return jsonResponse(null, 201);
    }) as typeof fetch;
    await recordImageJob(env, { userId: 'u1', jobId: 'job-2', keyIndex: 1, noStore: true }, fetchFn, () => 0);
    expect(inserted.expires_at).toBe(new Date(60 * 60 * 1000).toISOString());
  });

  it('fails closed when the record cannot be written', async () => {
    const fetchFn = (async (_url: string, init?: RequestInit) =>
      jsonResponse({ message: 'nope' }, init?.method === 'DELETE' ? 204 : 500)) as typeof fetch;
    await expect(recordImageJob(env, { userId: 'u1', jobId: 'job-3', keyIndex: 1 }, fetchFn))
      .rejects.toThrow(/ownership record failed/);
  });

  it('poll lookup is scoped to the owner and live rows only', async () => {
    let seenUrl = '';
    const fetchFn = (async (url: string) => {
      seenUrl = String(url);
      return jsonResponse([{ key_index: 3 }]);
    }) as typeof fetch;
    await expect(ownedImageJobKeyIndex(env, { userId: 'u1', jobId: 'job-1' }, fetchFn, () => 0)).resolves.toBe(3);
    expect(seenUrl).toContain('job_id=eq.job-1');
    expect(seenUrl).toContain('user_id=eq.u1');
    expect(seenUrl).toContain('expires_at=gt.');
  });

  it('foreign, unknown, or unreadable jobs all answer null', async () => {
    const empty = (async () => jsonResponse([])) as typeof fetch;
    await expect(ownedImageJobKeyIndex(env, { userId: 'other', jobId: 'job-1' }, empty)).resolves.toBeNull();
    const broken = (async () => jsonResponse({ message: 'down' }, 503)) as typeof fetch;
    await expect(ownedImageJobKeyIndex(env, { userId: 'u1', jobId: 'job-1' }, broken)).resolves.toBeNull();
    const unconfigured = { SUPABASE_URL: 'https://placeholder.supabase.co' } as any;
    await expect(ownedImageJobKeyIndex(unconfigured, { userId: 'u1', jobId: 'job-1' }, empty)).resolves.toBeNull();
  });
});
