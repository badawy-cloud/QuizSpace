import { describe, expect, it, vi } from 'vitest';
import { buildWithRepair, PdfReviewError } from './cosmoFile';

const spec = (content: string) => ({ format: 'pdf' as const, title: 't', content });

describe('buildWithRepair', () => {
  it('returns the first build when the review passed', async () => {
    const build = vi.fn(async () => 'ok');
    const repair = vi.fn(async () => null);
    const out = await buildWithRepair(build, spec('a'), repair);
    expect(out).toMatchObject({ value: 'ok', repaired: false });
    expect(repair).not.toHaveBeenCalled();
  });
  it('asks for one repair naming the empty page, then builds the rebuilt spec', async () => {
    const build = vi.fn(async (s: { content: string }) => {
      if (s.content === 'a') throw new PdfReviewError([2], 3);
      return 'ok';
    });
    const repair = vi.fn(async () => spec('b'));
    const out = await buildWithRepair(build as never, spec('a'), repair);
    expect(repair).toHaveBeenCalledTimes(1);
    expect(repair.mock.calls[0][0]).toContain('2');
    expect(out.repaired).toBe(true);
    expect(out.spec.content).toBe('b');
  });
  it('throws the review error when the repair is refused or still broken', async () => {
    const broken = vi.fn(async () => { throw new PdfReviewError([1], 1); });
    await expect(buildWithRepair(broken as never, spec('a'), async () => null)).rejects.toBeInstanceOf(PdfReviewError);
    await expect(buildWithRepair(broken as never, spec('a'), async () => spec('b'))).rejects.toBeInstanceOf(PdfReviewError);
  });
  it('never swallows a different error', async () => {
    const build = vi.fn(async () => { throw new Error('upload failed (500)'); });
    await expect(buildWithRepair(build as never, spec('a'), async () => spec('b'))).rejects.toThrow('upload failed');
  });
});
