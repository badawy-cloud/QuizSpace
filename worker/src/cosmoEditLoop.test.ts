import { readFileSync as readFileSyncUntyped } from 'node:fs';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const replies: string[] = [];
vi.mock('./providerChain', () => ({ generateWithProviderChain: vi.fn(async () => ({ text: replies.shift() ?? 'خلص', provider: 'x', model: 'y' })) }));
import { detectEditIntent, runCosmoEditLoop } from './cosmoTools';

// @cloudflare/workers-types shims node:fs, node:path and node:url with zero-argument
// functions, so the fixture path is plain string work on import.meta.url and the read goes
// through one cast. The tests run on POSIX, where that URL is file:///abs/path/x.test.ts.
const fixturesDir = decodeURIComponent(import.meta.url.replace(/^file:\/\//, '').replace(/\/[^/]+$/, ''));
const readFileSync = readFileSyncUntyped as unknown as (path: string) => Buffer;
const fixturePath = (name: string) => `${fixturesDir}/fixtures/${name}`;
// Buffer from the workers shim declares toString() with no encoding.
const readFixture = (name: string) =>
  (readFileSync(fixturePath(name)) as unknown as { toString(encoding: string): string }).toString('base64');

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k' } as any;
const att = (n: string, m: string) => ({ name: n, mimeType: m, data: readFixture(n) });
const call = (name: string, args: unknown) => `<tool_call>${JSON.stringify({ name, args })}</tool_call>`;
const ctx = (a: any) => ({ env, request: new Request('https://w'), userId: 'u1', isGuest: false, attachment: a });

beforeEach(() => {
  replies.length = 0;
  // The file quota fails closed on an unreadable counter, so the stub
  // answers its count read like Supabase instead of a bare {}.
  vi.stubGlobal('fetch', vi.fn(async (url: string) => String(url).includes('/object/sign/')
    ? new Response(JSON.stringify({ signedURL: '/object/sign/b/p?token=t' }))
    : String(url).includes('ai_performance_logs')
      ? new Response('[]', { headers: { 'content-range': '0-0/0' } })
      : new Response('{}')));
});

describe('edit loop', () => {
  it('reads first, recovers from a missing text, then returns a real file', async () => {
    replies.push(call('edit_docx', { replacements: [{ find: 'Project Alpha', replace: 'X' }] }), call('read_file', {}), call('edit_docx', { replacements: [{ find: 'nothing here', replace: 'X' }] }), call('edit_docx', { replacements: [{ find: '5000', replace: '7500' }] }), 'تم التعديل');
    const out = await runCosmoEditLoop(env, [{ role: 'system', content: 's' }], ctx(att('sample.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document')), {});
    expect(out.action && 'link' in out.action).toBe(true);
    expect(out.text).toContain('https://x.supabase.co/storage/v1/object/sign/b/p?token=t');
  });
  it('never claims a file when every attempt failed, and stops at the step cap', async () => {
    replies.push(call('read_file', {}));
    for (let i = 0; i < 14; i++) replies.push(call('edit_xlsx', { sheet: 'nope', cells: [{ ref: 'A1', value: 1 }] }));
    const out = await runCosmoEditLoop(env, [{ role: 'system', content: 's' }], ctx(att('sample.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')), {});
    expect(out.action).toBeUndefined();
    expect(out.text).toMatch(/10 خطوات/);
  });
  it('a claim without a file becomes an honest failure', async () => {
    replies.push('تم إنشاء الملف المعدّل بنجاح');
    const out = await runCosmoEditLoop(env, [{ role: 'system', content: 's' }], ctx(att('sample.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document')), {});
    expect(out.action).toBeUndefined();
    expect(out.text).toMatch(/مفيش ملف جديد/);
  });
  it('detects edit intent only for Word/Excel attachments', () => {
    expect(detectEditIntent('غيّر 5000 إلى 7500', { name: 'a.docx', mimeType: '' })).toBe(true);
    expect(detectEditIntent('لخص الملف', { name: 'a.docx', mimeType: '' })).toBe(false);
    expect(detectEditIntent('غيّر ده', { name: 'a.pdf', mimeType: 'application/pdf' })).toBe(false);
  });
});
