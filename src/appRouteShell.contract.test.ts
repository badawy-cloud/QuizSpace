import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import { KNOWN_TABS } from './lib/appRoute';

const worker = readFileSync(resolve(process.cwd(), 'public/_worker.js'), 'utf8');

const setMembers = (source: string, name: string): string[] => {
  const match = source.match(new RegExp(`const ${name} = new Set\\(\\[([\\s\\S]*?)\\]\\);`));
  if (!match) throw new Error(`${name} not found in public/_worker.js`);
  return [...match[1].matchAll(/'([^']+)'/g)].map((entry) => entry[1]);
};

describe('app route shell contract', () => {
  it('serves the app shell for direct hits on app routes instead of the 404 page', () => {
    expect(worker).toContain('function isAppRoute(');
    expect(worker).toContain('if (isAppRoute(path)) {');
    expect(worker).toContain('return renderAppShell(request, env);');
    expect(worker).toContain("headers.set('Cache-Control', 'no-cache, no-store, must-revalidate');");
  });

  it('covers every dashboard tab the router knows, so no direct link lands on the 404 page', () => {
    const tabs = setMembers(worker, 'APP_ROUTE_TABS');
    const prefixes = setMembers(worker, 'APP_ROUTE_PREFIXES');
    for (const tab of KNOWN_TABS) {
      expect(tabs.includes(tab) || prefixes.includes(tab)).toBe(true);
    }
  });

  it('covers the dynamic route prefixes the router reads from the pathname', () => {
    const prefixes = setMembers(worker, 'APP_ROUTE_PREFIXES');
    for (const prefix of ['dashboard', 'quiz', 'quizzes', 'profile', 'creators', 'legal', 'offer', 'join', 'play', 'create']) {
      expect(prefixes).toContain(prefix);
    }
  });

  it('serves clean public aliases without depending on the Accept header', () => {
    const tabs = setMembers(worker, 'APP_ROUTE_TABS');
    for (const tab of ['quizzes', 'pricing', 'help']) {
      expect(tabs).toContain(tab);
    }
  });
});
