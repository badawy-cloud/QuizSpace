import { describe, expect, it } from 'vitest';
import { contentTypeForKey, DEFERRED_FILE_LIFETIME_MS, deferredFilePath, newDeferredFileKey, signFileToken, storeDeferredFile, sweepDeferredFiles, verifyFileToken } from './deferredFile';
import type { Env } from './platform';

const env = { SUPABASE_URL: 'https://project.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'service-key' } as unknown as Env;

describe('the file door', () => {
  it('accepts the link it made, with time left on it', async () => {
    const key = newDeferredFileKey('user-1');
    const expires = Date.now() + 60_000;
    const signature = await signFileToken(env, key, expires);
    expect(await verifyFileToken(env, key, expires, signature)).toBe(true);
    expect(deferredFilePath(env, key, expires, signature)).toContain('/api/ai/file/deferred/user-1/');
  });

  it('refuses a link that names another file or lives longer', async () => {
    const key = newDeferredFileKey('user-1');
    const expires = Date.now() + 60_000;
    const signature = await signFileToken(env, key, expires);
    expect(await verifyFileToken(env, `${key}-other`, expires, signature)).toBe(false);
    expect(await verifyFileToken(env, key, expires + 3_600_000, signature)).toBe(false);
  });

  it('keeps a Cosmo chat file at most three days', () => {
    expect(DEFERRED_FILE_LIFETIME_MS).toBe(3 * 24 * 60 * 60 * 1000);
  });

  it('refuses a link whose three days are up', async () => {
    const key = newDeferredFileKey('user-1');
    const expires = Date.now() - 1;
    const signature = await signFileToken(env, key, expires);
    expect(await verifyFileToken(env, key, expires, signature)).toBe(false);
  });

  it('refuses an empty or unsigned request', async () => {
    expect(await verifyFileToken(env, '', Date.now() + 1000, 'abc')).toBe(false);
    expect(await verifyFileToken(env, 'deferred/user-1/x', Date.now() + 1000, '')).toBe(false);
  });

  it('keeps the audio marker readable so a recording is served as audio, not base64 text', () => {
    const key = newDeferredFileKey('assistant', 'b64.mpeg');
    expect(key).toMatch(/\.b64\.mpeg$/);
    expect(contentTypeForKey(key.replace('.b64.', '.'), 'text/plain')).toBe('audio/mpeg');
  });

  it('names files under the deferred prefix so the sweep can find them', () => {
    const key = newDeferredFileKey('user-42');
    expect(key.startsWith('deferred/user-42/')).toBe(true);
    expect(key.length).toBeGreaterThan('deferred/user-42/'.length + 20);
  });
});

describe('Cosmo chat file retention sweep', () => {
  it('deletes an expired Cosmo file completely and keeps a fresh one', async () => {
    const now = Date.now();
    const expired = new Date(now - 3 * 24 * 3600_000 - 60_000).toISOString();
    const fresh = new Date(now - 2 * 24 * 3600_000).toISOString();
    const deleted: string[][] = [];
    const fetchFn = (async (url: string, init?: RequestInit) => {
      if (init?.method === 'DELETE') {
        deleted.push(JSON.parse(String(init.body)).prefixes);
        return new Response('[]', { status: 200 });
      }
      const { prefix } = JSON.parse(String(init?.body || '{}'));
      const entries = prefix === 'deferred/'
        ? [{ name: 'user-1', id: null }, { name: 'assistant', id: null }]
        : prefix === 'deferred/user-1'
          ? [
              { name: 'old.b64.mp3', id: '1', created_at: expired },
              { name: 'fresh.pdf', id: '2', created_at: fresh },
            ]
          : [{ name: 'reply.pdf', id: '3', created_at: expired }];
      return new Response(JSON.stringify(entries), { status: 200 });
    }) as unknown as typeof fetch;
    const result = await sweepDeferredFiles(env, now, { fetchFn });
    expect(result).toEqual({ deleted: 2, failed: 0 });
    expect(deleted.flat().sort()).toEqual([
      'deferred/assistant/reply.pdf',
      'deferred/user-1/old.b64.mp3',
    ]);
    expect(deleted.flat()).not.toContain('deferred/user-1/fresh.pdf');
  });

  it('stores an mp3 reply under an .mp3 name so the chat shows a player, not a bare link', async () => {
    const originalFetch = globalThis.fetch;
    let uploadedUrl = '';
    globalThis.fetch = (async (url: string) => {
      uploadedUrl = String(url);
      return new Response('{}', { status: 200 });
    }) as unknown as typeof fetch;
    try {
      const key = await storeDeferredFile(env, 'user-1', new ArrayBuffer(4), 'audio/mpeg');
      expect(key).toMatch(/\.b64\.mp3$/);
      expect(uploadedUrl).toContain('.b64.mp3');
    } finally {
      globalThis.fetch = originalFetch;
    }
  });
});
