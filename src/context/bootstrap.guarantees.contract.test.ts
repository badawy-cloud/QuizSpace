import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const authContextSource = readFileSync(new URL('./AuthContext.tsx', import.meta.url), 'utf8');
const bootstrapSource = readFileSync(new URL('../hooks/useAuthBootstrap.ts', import.meta.url), 'utf8');
const appSource = readFileSync(new URL('../App.tsx', import.meta.url), 'utf8');

// The outage this guards against was not a failed request. It was a failed request that looked
// exactly like a slow one, forever: nothing to see, nothing to press, no way out.
describe('the account bootstrap can always end', () => {
  it('gives the session check a deadline, a catch and a finally that releases the app', () => {
    expect(authContextSource).toContain('withBootstrapTimeout(supabase.auth.getSession()');
    expect(authContextSource).toContain('withBootstrapTimeout(syncSession(');
    expect(authContextSource).toContain('setBootstrapError(');
    expect(authContextSource).toMatch(/finally \{\s*setLoading\(false\);\s*\}/);
  });

  it('recovers the tab by dropping the cached build, not by repeating the same wait', () => {
    // A tab whose service worker still serves the stale shell fails the same way twice.
    expect(appSource).toContain('const retryBootstrap = () => { void hardReload(); };');
    expect(appSource).toContain('import { hardReload } from "./lib/chunkReload";');
  });

  it('gives the deadline room for the slowest healthy boot', () => {
    // Healthy cold boots measure 10-20 s, with one automated read past 30 s.
    expect(bootstrapSource).toContain('const STATS_BOOTSTRAP_DEADLINE_MS = 60_000;');
    const timeoutSource = readFileSync(new URL('../lib/bootstrapTimeout.ts', import.meta.url), 'utf8');
    expect(timeoutSource).toContain('export const BOOTSTRAP_TIMEOUT_MS = 60_000;');
  });

  it('never lets the account read end without settling, and reports when it does not', () => {
    expect(bootstrapSource).toContain('const settleStats = () => {');
    expect(bootstrapSource).toContain('setStatsBootstrapError(\'stats\');');
    expect(bootstrapSource).toContain('}, STATS_BOOTSTRAP_DEADLINE_MS);');
    expect(bootstrapSource).toMatch(/finally \{\s*settleStats\(\);\s*\}/);
    // Every path that used to set the flag directly now goes through the one that always runs.
    expect(bootstrapSource).not.toContain('setIsStatsLoaded(true);\n          if (!onboarded)');
  });

  it('shows that screen instead of the skeleton when the bootstrap reports a failure', () => {
    expect(appSource).toContain('const bootstrapError = authContext.bootstrapError || statsBootstrapError;');
    expect(appSource).toContain('<BootstrapErrorScreen lang={lang} failures={bootstrapFailures} onRetry={retryBootstrap} />');
    expect(appSource).toContain('{bootstrapError ? (');
  });
});
