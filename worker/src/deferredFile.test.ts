import { describe, expect, it } from 'vitest';
import { contentTypeForKey, deferredFilePath, newDeferredFileKey, signFileToken, verifyFileToken } from './deferredFile';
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

  it('refuses a link whose hour is up', async () => {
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
