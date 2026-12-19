import { describe, expect, it, vi } from 'vitest';
import { CHUNK_LOAD_DEADLINE_MS, loadChunkWithRecovery, requireLoadedModule } from './lazyChunk';
import { isChunkLoadError } from './chunkReload';

// No build to move to and no reload to spend: the import is simply over.
vi.mock('./routeLoadRecovery', () => ({
  MAX_IMPORT_ATTEMPTS: 2,
  recoverRouteLoad: vi.fn(async () => 'give-up'),
}));

describe('a module that came back empty', () => {
  it('is a missing chunk, not an undefined component', () => {
    // This is the shape the live site handed back when a chunk was gone: the import resolved with
    // nothing, and reading the component off it threw "Cannot read properties of undefined (reading
    // 'ExploreSection')" or "... (reading 'default')".
    for (const empty of [undefined, null]) {
      let error: unknown;
      try {
        requireLoadedModule(empty as { default?: unknown } | null | undefined, 'explore');
      } catch (caught) {
        error = caught;
      }
      expect(error).toBeInstanceOf(Error);
      expect(isChunkLoadError(error)).toBe(true);
      expect((error as Error).message).toContain('CHUNK_LOAD_EMPTY_MODULE:explore');
    }
  });

  it('covers a module whose named export is missing', () => {
    // `import('./ExtraFeatures').then(m => ({ default: m.ExploreSection }))` with an empty namespace.
    expect(() => requireLoadedModule({ default: undefined }, 'explore')).toThrow(/CHUNK_LOAD_EMPTY_MODULE/);
    expect(() => requireLoadedModule({} as { default?: unknown }, 'support')).toThrow(/CHUNK_LOAD_EMPTY_MODULE/);
  });

  it('lets a module that has its component through unchanged', () => {
    const Component = () => null;
    expect(requireLoadedModule({ default: Component }, 'support')).toEqual({ default: Component });
  });
});

describe('loadChunkWithRecovery', () => {
  it('returns the module when the import works', async () => {
    const Component = () => null;
    await expect(loadChunkWithRecovery(async () => ({ default: Component }), 'support')).resolves.toEqual({ default: Component });
  });

  it('does not retry an error the module throws while it renders', async () => {
    const renderFault = new Error("Cannot read properties of undefined (reading 'quizzes')");
    const loader = vi.fn(async () => {
      throw renderFault;
    });
    await expect(loadChunkWithRecovery(loader, 'explore')).rejects.toBe(renderFault);
    expect(loader).toHaveBeenCalledTimes(1);
  });

  it('reports a chunk that never arrives as a route load failure', async () => {
    const loader = vi.fn(async () => {
      throw new TypeError('Failed to fetch dynamically imported module: /assets/ExtraFeatures-old.js');
    });
    let error: unknown;
    try {
      await loadChunkWithRecovery(loader, 'explore');
    } catch (caught) {
      error = caught;
    }
    expect((error as { routeLoadFailed?: boolean } | undefined)?.routeLoadFailed).toBe(true);
    expect((error as Error | undefined)?.message).toBe('CHUNK_LOAD_FAILED:explore');
  });
});

describe('a chunk that never arrives', () => {
  it('rejects at the deadline instead of waiting forever', async () => {
    // The reported state: the page sits on the skeleton and never resolves. Nothing threw, so no
    // boundary ever heard about it. The deadline is what ends the wait.
    vi.useFakeTimers();
    try {
      const load = loadChunkWithRecovery(() => new Promise<never>(() => undefined), 'explore');
      const assertion = expect(load).rejects.toThrow('CHUNK_LOAD_TIMEOUT:explore');
      await vi.advanceTimersByTimeAsync(CHUNK_LOAD_DEADLINE_MS + 1);
      await assertion;
    } finally {
      vi.useRealTimers();
    }
  });

  it('is reported as a route load failure, not as a missing chunk', async () => {
    // A chunk that never arrived has no missing-file story to tell, so it must not send the page
    // into the reload-into-the-new-build recovery. It goes straight to the screen with the button.
    vi.useFakeTimers();
    try {
      let error: unknown;
      loadChunkWithRecovery(() => new Promise<never>(() => undefined), 'support').catch((caught) => { error = caught; });
      await vi.advanceTimersByTimeAsync(CHUNK_LOAD_DEADLINE_MS + 1);
      expect(error).toBeInstanceOf(Error);
      expect(isChunkLoadError(error)).toBe(false);
      expect((error as { routeLoadFailed?: boolean }).routeLoadFailed).toBe(true);
    } finally {
      vi.useRealTimers();
    }
  });

  it('leaves no timer behind when the chunk does arrive', async () => {
    vi.useFakeTimers();
    try {
      const load = loadChunkWithRecovery(async () => ({ default: () => null }), 'landing');
      await vi.advanceTimersByTimeAsync(5);
      await expect(load).resolves.toBeTruthy();
      expect(vi.getTimerCount()).toBe(0);
    } finally {
      vi.useRealTimers();
    }
  });

  it('lets a load that takes longer than the measured cold start through', async () => {
    // A cold browser on the live site took 67 s to render Explore. The deadline has to sit well
    // above honest slowness, or the card becomes a new bug on exactly the phones that need patience.
    vi.useFakeTimers();
    try {
      const load = loadChunkWithRecovery(
        () => new Promise((resolve) => { setTimeout(() => resolve({ default: () => null }), 67_000); }),
        'support',
      );
      await vi.advanceTimersByTimeAsync(67_001);
      await expect(load).resolves.toBeTruthy();
    } finally {
      vi.useRealTimers();
    }
  });
});
