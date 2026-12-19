import { readFileSync } from 'node:fs';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { requestGoogleIdToken, sha256Hex } from './googleIdentity';

const html = readFileSync(new URL('../../index.html', import.meta.url), 'utf8');
const auth = readFileSync(new URL('../context/AuthContext.tsx', import.meta.url), 'utf8');
const GSI_URL = 'https://accounts.google.com/gsi/client';

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function fakeBrowser() {
  const script: { src?: string; async?: boolean; onerror?: () => void } = {};
  const win = { crypto: globalThis.crypto, setTimeout, clearTimeout, setInterval, clearInterval, google: undefined as unknown };
  const appendChild = vi.fn();
  vi.stubGlobal('window', win);
  vi.stubGlobal('document', { querySelector: () => null, createElement: () => script, head: { appendChild } });
  return { win, appendChild, script };
}

describe('on-demand Google sign-in', () => {
  it('keeps Google sign-in out of initial HTML and keeps the existing OAuth redirect fallback', () => {
    expect(html).not.toContain(GSI_URL);
    const web = auth.split('// Web: Google Identity Services first')[1];
    expect(web).toContain('const gsi = await requestGoogleIdToken()');
    expect(web).toContain("signInWithIdToken({ provider: 'google', token: gsi.idToken, nonce: gsi.nonce })");
    expect(web).toContain('if (!error && data.session) return true');
    expect(web).toContain('supabase.auth.signInWithOAuth');
    expect(web).toContain("prompt: 'select_account'");
  });

  it('loads GSI only when requested and passes the unchanged token and nonce to the caller', async () => {
    vi.useFakeTimers();
    const { win, appendChild, script } = fakeBrowser();
    expect(appendChild).not.toHaveBeenCalled();
    const result = requestGoogleIdToken('qa-client');
    expect(appendChild).toHaveBeenCalledExactlyOnceWith(script);
    expect(script).toMatchObject({ src: GSI_URL, async: true });
    let config: { client_id?: string; nonce?: string; callback?: (credential: { credential: string }) => void } = {};
    const initialize = vi.fn((c: typeof config) => { config = c; });
    win.google = { accounts: { id: { initialize, prompt: () => config.callback?.({ credential: 'synthetic-id-token' }) } } };
    await vi.advanceTimersByTimeAsync(100);
    const gsi = await result;
    expect(gsi?.idToken).toBe('synthetic-id-token');
    expect(config.client_id).toBe('qa-client');
    expect(config.nonce).toBe(await sha256Hex(gsi!.nonce));
  });

  it('hands a blocked script back to the existing redirect path', async () => {
    vi.useFakeTimers();
    const { script } = fakeBrowser();
    const result = requestGoogleIdToken();
    script.onerror?.();
    await expect(result).resolves.toBeNull();
  });

  it('reuses a previously loaded library and reports dismissal without an ID token', async () => {
    const { win, appendChild } = fakeBrowser();
    win.google = { accounts: { id: {
      initialize: vi.fn(),
      prompt: (handler: (moment: unknown) => void) => handler({ isDismissedMoment: () => true, getDismissedReason: () => 'cancel_called' }),
    } } };
    await expect(requestGoogleIdToken()).resolves.toBeNull();
    expect(appendChild).not.toHaveBeenCalled();
  });
});
