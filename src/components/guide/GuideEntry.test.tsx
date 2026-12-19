// @vitest-environment jsdom
import React from 'react';
import { act, cleanup, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { TAB_GUIDES, readGuideState, writeGuideState } from '../../lib/appGuide';

const mocked = vi.hoisted(() => ({ imported: vi.fn(), read: vi.fn(), record: vi.fn() }));
vi.mock('../../lib/appGuideServer', () => ({ loadServerGuideState: mocked.read, recordGuideShown: mocked.record }));
vi.mock('./RobotGuide', () => {
  mocked.imported();
  return { default: function Visual({ mode, onShown }: { mode: { kind: string }; onShown: () => void }) {
    React.useEffect(onShown, [onShown]);
    return <p>{mode.kind}</p>;
  } };
});
import { GuideEntry } from './GuideEntry';

const go = (ms: number) => act(async () => { await vi.advanceTimersByTimeAsync(ms); });
function Page({ ready, suppressed }: { ready: boolean; suppressed?: boolean }) {
  return <><input data-guide="explore-search" /><div data-guide="explore-feed" />{ready && <div data-guide-content-ready="explore" />}<GuideEntry tab="explore" userId="member" lang="ar" suppressed={suppressed} /></>;
}

beforeEach(() => { vi.useFakeTimers(); window.localStorage.clear(); mocked.read.mockReset().mockResolvedValue(null); mocked.record.mockReset(); });
afterEach(() => { cleanup(); vi.useRealTimers(); });

describe('automatic guide on demand', () => {
  it('does not import the guide if the server says this member has seen it', async () => {
    mocked.read.mockResolvedValue({ intro: ['explore'], updates: [] });
    render(<Page ready />);
    await go(1200);
    expect(mocked.read).toHaveBeenCalledWith('member');
    expect(mocked.imported).not.toHaveBeenCalled();
    expect(mocked.record).not.toHaveBeenCalled();
  });

  it('automatically opens only after the cards arrive, and stays closed on the next open', async () => {
    const page = render(<Page ready={false} />);
    await go(1400);
    expect(mocked.imported).not.toHaveBeenCalled();
    page.rerender(<Page ready />);
    await go(200);
    await act(async () => { await vi.dynamicImportSettled(); });
    await go(400);
    expect(screen.getByText('intro')).toBeTruthy();
    expect(mocked.imported).toHaveBeenCalledTimes(1);
    expect(readGuideState(window.localStorage, 'member').intro).toEqual(['explore']);
    page.unmount();
    render(<Page ready />);
    await go(1400);
    expect(screen.queryByText('intro')).toBeNull();
    expect(mocked.record).toHaveBeenCalledTimes(1);
  });

  it('announces a new feature once to a member who has seen the intro', async () => {
    const original = TAB_GUIDES.explore;
    TAB_GUIDES.explore = { ...original, updates: [{ id: 'new-feature', title: { ar: 'جديد', en: 'New' }, body: { ar: 'ميزة', en: 'Feature' } }] };
    try {
      writeGuideState(window.localStorage, 'member', { intro: ['explore'], updates: [] });
      const page = render(<Page ready />);
      await go(1400);
      await act(async () => { await vi.dynamicImportSettled(); });
      await go(400);
      expect(screen.getByText('update')).toBeTruthy();
      expect(mocked.record).toHaveBeenCalledWith(null, ['new-feature']);
      page.unmount();
      render(<Page ready />);
      await go(1400);
      expect(screen.queryByText('update')).toBeNull();
    } finally { TAB_GUIDES.explore = original; }
  });
});
