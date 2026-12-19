// @vitest-environment jsdom
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import React from 'react';
import { afterEach, beforeAll, describe, expect, it } from 'vitest';
import { cleanup, render, screen } from '@testing-library/react';
import { ThinkingRow, waitingTasks } from './CosmoThinkingIndicator';
import type { CosmoPalette } from './CosmoPalette';

beforeAll(() => {
  // jsdom has neither, and the React Bits thought line measures itself with the first and
  // asks for reduced motion with the second.
  if (typeof globalThis.ResizeObserver === 'undefined') {
    globalThis.ResizeObserver = class {
      observe() {}
      unobserve() {}
      disconnect() {}
    } as unknown as typeof ResizeObserver;
  }
  if (!window.matchMedia) {
    window.matchMedia = ((query: string) => ({
      matches: false,
      media: query,
      onchange: null,
      addListener() {},
      removeListener() {},
      addEventListener() {},
      removeEventListener() {},
      dispatchEvent: () => false,
    })) as unknown as typeof window.matchMedia;
  }
});

afterEach(cleanup);

const THEME = {
  FG: '#0f172a',
  SUBTLE_TEXT: '#64748b',
  BORDER: '#2AC3BB40',
  CARD: '#ffffff',
  SURFACE: '#ffffff',
  IS_DARK: false,
} as unknown as CosmoPalette;

describe('Cosmo waiting row', () => {
  it('shows the thinking mascot and the line with no box around either', () => {
    const { container } = render(<ThinkingRow isAr theme={THEME} />);
    expect(screen.getAllByText('كوزمو بيفكر…').length).toBeGreaterThan(0);
    // Cosmo himself is there, thinking...
    expect(container.querySelector('[data-mascot-state="thinking"]')).toBeTruthy();
    // ...and neither the mascot nor the line paints a card, border or panel behind it.
    const ball = container.querySelector('[data-mascot-state="thinking"]');
    const line = container.querySelector('[data-working]');
    expect(ball).toBeTruthy();
    expect(line).toBeTruthy();
    for (const node of [ball, line]) {
      expect(node!.getAttribute('class') ?? '').not.toMatch(/border|rounded|bg-|shadow/);
    }
    expect(container.querySelector('[class*="rounded-2xl"]')).toBeNull();
  });

  it('announces the wait to a screen reader', () => {
    render(<ThinkingRow isAr theme={THEME} state="solving" />);
    expect(screen.getByRole('status').textContent).toContain('كوزمو بيحلل السؤال…');
  });

  it('lists each step that has actually run, one row per step', () => {
    render(
      <ThinkingRow
        isAr
        theme={THEME}
        chips={[
          { name: 'read_file', status: 'done', label: 'قرأت الملف' },
          { name: 'web_search', status: 'running' },
        ]}
      />,
    );
    const steps = screen.getAllByRole('listitem');
    expect(steps).toHaveLength(2);
    expect(steps[0].textContent).toContain('قرأت الملف');
    expect(steps[1].textContent).toContain('أبحث في الويب');
  });

  it('says it is reading the attachment before any tool reports back', () => {
    const tasks = waitingTasks({ attachmentName: 'محاضرة.pdf', isAr: true });
    expect(tasks).toHaveLength(1);
    expect(tasks[0].label).toBe('بقرأ الملف: محاضرة.pdf');
    expect(tasks[0].status).toBe('running');
  });

  it('does not invent steps for a request that has taken none', () => {
    expect(waitingTasks({ isAr: true })).toEqual([]);
  });
});

describe('the waiting row only exists while Cosmo is working', () => {
  const source = readFileSync(resolve(process.cwd(), 'src/pages/AIChat.tsx'), 'utf8');

  it('feeds the row the live steps instead of a plan written up front', () => {
    expect(source).toContain('chips={liveTools}');
    expect(source).not.toContain('AgentPlanRow');
    expect(source).not.toContain('خطة التنفيذ');
  });

  it('swaps it for the streaming row the moment text arrives', () => {
    const analyzing = source.slice(source.indexOf('{/* Streaming or Thinking state */}'));
    const block = analyzing.slice(0, analyzing.indexOf('{/* Error state */}'));
    expect(block.indexOf('<StreamingRow')).toBeGreaterThan(-1);
    expect(block.indexOf('<StreamingRow')).toBeLessThan(block.indexOf('<ThinkingRow'));
  });
});
