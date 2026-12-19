import { describe, expect, it } from 'vitest';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { decideGuide, markGuideShown, mergeGuideStates, readGuideState, writeGuideState, EMPTY_GUIDE_STATE, TAB_GUIDES, type TabGuide } from './appGuide';

const guides: Record<string, TabGuide> = {
  create: {
    name: { ar: 'إنشاء', en: 'Create' },
    steps: [{ title: { ar: 'أ', en: 'a' }, body: { ar: 'ب', en: 'b' } }],
    updates: [{ id: 'u1', title: { ar: 'ج', en: 'c' }, body: { ar: 'د', en: 'd' } }],
  },
};

describe('app guide', () => {
  it('shows the intro on the first visit and nothing on the second', () => {
    const first = decideGuide('create', EMPTY_GUIDE_STATE, guides);
    expect(first?.kind).toBe('intro');
    const after = markGuideShown('create', first!, EMPTY_GUIDE_STATE, guides);
    expect(decideGuide('create', after, guides)).toBeNull();
  });

  it('does not announce an update to someone who just got the intro that covers it', () => {
    const first = decideGuide('create', EMPTY_GUIDE_STATE, guides)!;
    const after = markGuideShown('create', first, EMPTY_GUIDE_STATE, guides);
    expect(after.updates).toContain('u1');
  });

  it('announces a new update once to someone who already saw the intro', () => {
    const state = { intro: ['create'], updates: [] };
    const mode = decideGuide('create', state, guides);
    expect(mode?.kind).toBe('update');
    const after = markGuideShown('create', mode!, state, guides);
    expect(decideGuide('create', after, guides)).toBeNull();
  });

  it('says nothing on a tab with no guide', () => {
    expect(decideGuide('aichat', EMPTY_GUIDE_STATE, guides)).toBeNull();
  });

  it('keeps each account separate and survives corrupt storage', () => {
    const store: Record<string, string> = {};
    const storage = { getItem: (k: string) => store[k] ?? null, setItem: (k: string, v: string) => { store[k] = v; } };
    writeGuideState(storage, 'a', { intro: ['create'], updates: [] });
    expect(readGuideState(storage, 'a').intro).toEqual(['create']);
    expect(readGuideState(storage, 'b').intro).toEqual([]);
    store['quizspace_app_guide:c'] = '{not json';
    expect(readGuideState(storage, 'c')).toEqual({ intro: [], updates: [] });
  });
});

/** Every `data-guide` value the app actually renders, read from the source. */
function renderedGuideTargets(dir: string, found = new Set<string>()): Set<string> {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) {
      renderedGuideTargets(path, found);
      continue;
    }
    if (!/\.tsx?$/.test(entry.name) || /\.test\.tsx?$/.test(entry.name)) continue;
    const source = readFileSync(path, 'utf8');
    for (const match of source.matchAll(/data-guide="([^"]+)"/g)) found.add(match[1]);
  }
  return found;
}

describe('server and browser records', () => {
  it('counts a tab or an update as told when either record has it', () => {
    const merged = mergeGuideStates({ intro: ['explore'], updates: [] }, { intro: ['create'], updates: ['u1'] });
    expect(merged.intro.sort()).toEqual(['create', 'explore']);
    expect(merged.updates).toEqual(['u1']);
  });

  it('keeps the browser record when there is nothing from the server', () => {
    expect(mergeGuideStates({ intro: ['explore'], updates: [] }, null)).toEqual({ intro: ['explore'], updates: [] });
  });
});

describe('every step points at something real', () => {
  const src = fileURLToPath(new URL('..', import.meta.url));
  const rendered = renderedGuideTargets(src);

  it('finds the targets the app renders', () => {
    expect(rendered.has('games-guide')).toBe(true);
    expect(rendered.size).toBeGreaterThan(10);
  });

  it('anchors every step to an element that exists on that page', () => {
    for (const [tab, guide] of Object.entries(TAB_GUIDES)) {
      expect(guide.steps.length, `${tab} has steps`).toBeGreaterThan(0);
      for (const step of guide.steps) {
        const where = `${tab}: ${step.title.en}`;
        expect(step.target, where).toBeTruthy();
        expect(rendered.has(step.target!), `${where} -> ${step.target}`).toBe(true);
      }
      const targets = guide.steps.map((s) => s.target);
      expect(new Set(targets).size, `${tab} points at a different part each step`).toBe(targets.length);
    }
  });
});
