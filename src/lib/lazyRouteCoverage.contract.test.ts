// Every lazy import in the app has to pass through the one loader that recovers a chunk that a
// deploy removed: lib/lazyChunk.ts for a component, app/RouteLoad.tsx for a route. A new screen that
// imports directly skips the reload, so the first deploy that lands under an open tab puts its page
// on the "this page could not be opened" card and leaves it there. This keeps that from being added
// back by a new route, which is the way it would come back: quietly, one screen at a time.

import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative, sep } from 'node:path';
import { describe, expect, it } from 'vitest';

const SRC = new URL('..', import.meta.url).pathname;

/** The two files allowed to create a React.lazy, because they are the recovery. */
const HELPERS = new Set(['lib/lazyChunk.ts', 'app/RouteLoad.tsx']);

function sourceFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((entry) => {
    const full = join(dir, entry);
    if (statSync(full).isDirectory()) return sourceFiles(full);
    if (!/\.(ts|tsx)$/.test(entry) || /\.test\.(ts|tsx)$/.test(entry)) return [];
    return [full];
  });
}

const count = (source: string, pattern: RegExp) => (source.match(pattern) || []).length;

describe('every lazy import goes through the recovery', () => {
  it('creates no React.lazy outside the two recovery helpers', () => {
    const offenders = sourceFiles(SRC)
      .filter((file) => !HELPERS.has(relative(SRC, file).split(sep).join('/')))
      .filter((file) => /React\.lazy\s*\(/.test(readFileSync(file, 'utf8')))
      .map((file) => relative(SRC, file).split(sep).join('/'));

    expect(offenders).toEqual([]);
  });

  it('routes every import in AppRoutes through lazyWithRetry', () => {
    const source = readFileSync(join(SRC, 'app', 'AppRoutes.tsx'), 'utf8');
    // One lazyWithRetry per dynamic import: a route that imports without it would be an extra
    // import( and no matching wrapper.
    expect(count(source, /\bimport\s*\(/g)).toBe(count(source, /\blazyWithRetry\s*\(/g));
    expect(count(source, /\bReact\.lazy\s*\(/g)).toBe(0);
  });

  it('wraps the component-level lazy loads in the same recovery', () => {
    for (const [file, label] of [
      ['components/guide/GuideEntry.tsx', 'robot-guide'],
      ['pages/UserProfile.tsx', 'profile-lanyard-card'],
      ['pages/Support.tsx', 'support-lanyard'],
      ['components/ExtraFeatures.tsx', 'settings-security'],
    ] as const) {
      const source = readFileSync(join(SRC, file), 'utf8');
      expect(source).toContain('lazyWithChunkRecovery');
      expect(source).toContain(label);
    }
  });

  it('keeps an open quiz attempt out of the automatic reload', () => {
    // The reload lands back on the same route, but it still throws away an answer sheet. The decision
    // has to keep asking the live page whether an attempt is open, not only whether a reload is spare.
    const source = readFileSync(join(SRC, 'lib', 'routeLoadRecovery.ts'), 'utf8');
    expect(source).toContain('quizAttemptOpen: isQuizAttemptOpen()');
    expect(source).toContain("if (state.quizAttemptOpen) return 'give-up';");
  });
});
