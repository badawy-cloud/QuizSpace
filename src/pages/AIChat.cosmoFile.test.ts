import { describe, expect, it } from 'vitest';
import { readCosmoFile } from './AIChat';

const base = { type: 'file', format: 'pdf', title: 'ملخص' } as const;
const liveLink = { url: 'https://example.supabase.co/object/sign/x', path: 'u1/x.pdf', expiresAt: new Date(Date.now() + 3_600_000).toISOString() };
const deadLink = { ...liveLink, expiresAt: new Date(Date.now() - 60_000).toISOString() };

describe('readCosmoFile restores what the card needs', () => {
  it('keeps the text of a small card', () => {
    const action = readCosmoFile({ ...base, content: '# الخلية' });
    expect(action?.content).toBe('# الخلية');
    expect(action?.contentOmitted).toBeUndefined();
  });

  it('marks a card whose text was too large to store', () => {
    const action = readCosmoFile({ ...base, content: 'x'.repeat(40_001), link: liveLink });
    expect(action?.content).toBeUndefined();
    expect(action?.contentOmitted).toBe(true);
    expect(action?.link?.url).toBe(liveLink.url);
  });

  it('keeps a card that says its text was omitted, even with no link to the stored copy', () => {
    const action = readCosmoFile({ ...base, contentOmitted: true });
    expect(action).toMatchObject({ type: 'file', format: 'pdf', title: 'ملخص', contentOmitted: true });
    expect(action?.link).toBeUndefined();
  });

  it('keeps an expired stored link on a card with no text, so the card can say the file is gone', () => {
    const action = readCosmoFile({ ...base, link: deadLink, contentOmitted: true });
    expect(action?.contentOmitted).toBe(true);
    expect(action?.link?.expiresAt).toBe(deadLink.expiresAt);
  });

  it('still drops a card with neither text, chart, link nor the omitted flag', () => {
    expect(readCosmoFile(base)).toBeUndefined();
  });
});
