import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

// The suspension check asks the database who this account is, and it used to do it from a bare
// interval that never stopped: a tab left in the background kept asking all night. It moved to the
// visibility-aware poll, and now to the shared session heartbeat, which stops while the tab is
// hidden, fires immediately when it comes back, runs at 30 s while the person is interacting and
// slows to 2 then 5 minutes once the tab is quiet. Slowing it is safe because the database refuses a
// suspended account's writes; this check only decides how soon the message appears. This is a source
// contract because mounting AuthProvider in a unit test would mean faking a live Supabase session,
// and a fake session would not tell us anything about what the real boot does.
const source = readFileSync(new URL('./AuthContext.tsx', import.meta.url), 'utf8');

describe('the suspension check polling', () => {
  it('does not run on a bare interval that ignores visibility', () => {
    expect(source).not.toMatch(/setInterval\([^)]*runSuspensionCheck/);
    expect(source).not.toMatch(/const suspensionCheck = window\.setInterval/);
  });

  it('runs on the shared session heartbeat, not on its own timer', () => {
    expect(source).toContain("import { useSessionPulse } from '../hooks/useSessionPulse';");
    expect(source).toContain('useSessionPulse(runSuspensionCheck)');
    expect(source).not.toContain('useVisibilityPolling(runSuspensionCheck');
  });

  it('keeps a focus check for the case where no visibility change fires', () => {
    expect(source).toMatch(/window\.addEventListener\('focus', onFocus\)/);
    expect(source).toMatch(/document\.visibilityState === 'visible'/);
  });
});
