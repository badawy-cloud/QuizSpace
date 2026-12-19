import { afterEach, describe, expect, it, vi } from 'vitest';
import { createAcceptedWebUpdate } from './webUpdatePromptState';

afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); });

describe('accepted web update', () => {
  it('does not reload on controller change unless the member accepted', () => {
    const reload = vi.fn();
    createAcceptedWebUpdate(reload).controllerChanged();
    expect(reload).not.toHaveBeenCalled();
  });

  it('reloads once and cancels the armed fallback if the new worker takes control first', () => {
    vi.useFakeTimers();
    const reload = vi.fn();
    const update = createAcceptedWebUpdate(reload);
    expect(update.begin()).toBe(true);
    update.armFallback();
    expect(vi.getTimerCount()).toBe(1);
    update.controllerChanged();
    expect(vi.getTimerCount()).toBe(0);
    vi.advanceTimersByTime(5000);
    update.finish();
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('reloads once if the fallback wins, even if the worker takes control late', () => {
    vi.useFakeTimers();
    const reload = vi.fn();
    const update = createAcceptedWebUpdate(reload);
    expect(update.begin()).toBe(true);
    expect(update.begin()).toBe(false);
    update.armFallback();
    vi.advanceTimersByTime(5000);
    update.controllerChanged();
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('remembers Later across independently loaded pages for only that deployed build', async () => {
    const store = new Map<string, string>();
    vi.stubGlobal('window', { localStorage: { getItem: (k: string) => store.get(k) ?? null, setItem: (k: string, v: string) => store.set(k, v) } });
    const oldPage = await import('./webUpdatePromptState');
    expect(oldPage.visibleWebUpdate('a', 'b')).toBe('b');
    oldPage.rememberSkippedWebBuild('b');
    vi.resetModules();
    const reloadedPage = await import('./webUpdatePromptState');
    expect(reloadedPage.visibleWebUpdate('a', 'b')).toBeNull();
    expect(reloadedPage.visibleWebUpdate('a', 'c')).toBe('c');
    expect(reloadedPage.visibleWebUpdate('c', 'c')).toBeNull();
  });
});
