import { describe, expect, it, vi } from 'vitest';
import { refersToMadeFile } from './routes/aiRoutes';
import { latestCosmoFile } from './cosmoFiles';

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k' } as any;

describe('refersToMadeFile', () => {
  it('recognises a request to change the file Cosmo already made', () => {
    expect(refersToMadeFile('عدّل الملف اللي عملته وضيف فقرة')).toBe(true);
    expect(refersToMadeFile('change the file you made, add a row')).toBe(true);
  });
  it('does not fire on a normal request, or on reading the file', () => {
    expect(refersToMadeFile('اعمل لي ملخص PDF')).toBe(false);
    expect(refersToMadeFile('لخص الملف اللي عملته')).toBe(false);
  });
});

describe('latestCosmoFile', () => {
  it('reads the newest Word/Excel file from the caller\'s own folder only', async () => {
    const calls: string[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string) => {
      calls.push(String(url));
      if (String(url).includes('/object/list/')) {
        return new Response(JSON.stringify([
          { name: 'old.docx', id: '1', created_at: '2026-12-08T09:00:00Z' },
          { name: 'newer.xlsx', id: '2', created_at: '2026-12-08T10:00:00Z' },
          { name: 'a.pdf', id: '3', created_at: '2026-12-08T11:00:00Z' },
        ]));
      }
      return new Response(new Uint8Array([1, 2, 3]));
    }));
    const out = await latestCosmoFile(env, 'user-1');
    expect(out?.name).toBe('newer.xlsx');
    expect(out?.path).toBe('user-1/newer.xlsx');
    expect(calls.every((u) => !u.includes('user-2'))).toBe(true);
    vi.unstubAllGlobals();
  });
  it('returns null when the user has no Office file of their own', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify([]))));
    expect(await latestCosmoFile(env, 'user-1')).toBeNull();
    vi.unstubAllGlobals();
  });
});
