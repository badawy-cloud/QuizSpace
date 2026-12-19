/**
 * Cosmo smoke test: one call per tool, the way the model would call it, through the real code paths. Run this after
 * any change to the tools, the edit loop or the file storage: `npx vitest run worker/src/cosmoSmoke.test.ts` from the
 * repo root. It needs no credentials and no network; the model and storage are the only things faked.
 */
import { readFileSync as readFileSyncUntyped } from 'node:fs';
import { PDFDocument } from 'pdf-lib';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const replies: string[] = [];
vi.mock('./providerChain', () => ({ generateWithProviderChain: vi.fn(async () => ({ text: replies.shift() ?? 'تم', provider: 'smoke', model: 'smoke' })) }));

import { runCosmoTool, runCosmoEditLoop, runCosmoPdfLoop } from './cosmoTools';

// @cloudflare/workers-types shims node:fs, node:path and node:url with zero-argument
// functions, so the fixture path is plain string work on import.meta.url and the read goes
// through one cast. The tests run on POSIX, where that URL is file:///abs/path/x.test.ts.
const fixturesDir = decodeURIComponent(import.meta.url.replace(/^file:\/\//, '').replace(/\/[^/]+$/, ''));
const readFileSync = readFileSyncUntyped as unknown as (path: string) => Buffer;
const fixturePath = (name: string) => `${fixturesDir}/fixtures/${name}`;
// Buffer from the workers shim declares toString() with no encoding.
const readFixture = (name: string) =>
  (readFileSync(fixturePath(name)) as unknown as { toString(encoding: string): string }).toString('base64');

const env = {
  SUPABASE_URL: 'https://smoke.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'service',
  SUPABASE_ANON_KEY: 'anon',
  TAVILY_API_KEY: '',
} as any;
const ctx = (attachment?: { data: string; mimeType: string; name: string }) => ({
  env,
  request: new Request('https://worker.example/api/ai/chat', { headers: { Authorization: 'Bearer smoke' } }),
  userId: 'smoke-user',
  isGuest: false,
  // The subject the file tools are asked about, in the person's own words, so the subject guard runs for real.
  requestText: 'اعملي ملف csv فيه درجات الطلاب',
  ...(attachment ? { attachment } : {}),
});
const fixture = (name: string, mimeType = '') => ({ data: readFixture(name), mimeType, name });

/** A real PDF, built in memory so no binary fixture has to live in the repo. */
const pdfFixture = async (pages: number) => {
  const doc = await PDFDocument.create();
  for (let i = 0; i < pages; i += 1) doc.addPage([595, 842]).drawText(`page ${i + 1}`, { x: 40, y: 800, size: 12 });
  return { data: Buffer.from(await doc.save()).toString('base64'), mimeType: 'application/pdf', name: 'مذكرة.pdf' };
};

const pdfFormFixture = async () => {
  const doc = await PDFDocument.create();
  const page = doc.addPage([595, 842]);
  page.drawText('form', { x: 40, y: 800, size: 12 });
  doc.getForm().createTextField('student.name').addToPage(page, { x: 40, y: 700, width: 240, height: 24 });
  return { data: Buffer.from(await doc.save()).toString('base64'), mimeType: 'application/pdf', name: 'نموذج.pdf' };
};
const call = (name: string, args: unknown) => `<tool_call>${JSON.stringify({ name, args })}</tool_call>`;

beforeEach(() => {
  replies.length = 0;
  vi.stubGlobal('fetch', vi.fn(async (url: string, init?: RequestInit) => {
    const u = String(url);
    if (u.includes('/object/sign/')) return new Response(JSON.stringify({ signedURL: '/object/sign/b/p?token=t' }));
    if (u.includes('/object/list/')) return new Response(JSON.stringify([]));
    if (u.includes('/bucket')) return new Response('{}');
    if (u.includes('/rest/v1/ai_performance_logs')) return new Response('[]', { status: 200, headers: { 'content-range': '0-0/0' } });
    if (u.includes('/rest/v1/quizzes')) return new Response(JSON.stringify([{ id: 'q1', title: 'اختبار', category: 'عام' }]));
    if (init?.method === 'POST') return new Response('{}');
    return new Response('{}');
  }));
});

describe('cosmo smoke: one request per tool', () => {
  it('create_file returns a CSV file action with the model\'s content', async () => {
    const out = await runCosmoTool({ name: 'create_file', args: { format: 'csv', title: 'درجات', content: 'الاسم,الدرجة\nأحمد,10' } }, ctx());
    expect(out.ok).toBe(true);
    expect(out.action).toMatchObject({ type: 'file', format: 'csv', title: 'درجات' });
  });

  it('read_file reads an attached Word file and names its paragraphs', async () => {
    const out = await runCosmoTool({ name: 'read_file', args: {} }, ctx(fixture('sample.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document')));
    expect(out.ok).toBe(true);
    expect(out.result).toContain('تقرير المشروع');
  });

  it('edit_docx makes a new Word file and returns its one-hour link', async () => {
    replies.push(call('read_file', {}), call('edit_docx', { replacements: [{ find: '5000', replace: '7500' }] }), 'عدّلت الملف');
    const out = await runCosmoEditLoop(env, [{ role: 'system', content: 's' }], ctx(fixture('sample.docx', '')), {});
    expect(out.action).toMatchObject({ type: 'file', format: 'docx' });
    expect(out.text).toContain('https://smoke.supabase.co/storage/v1/object/sign/');
  });

  it('edit_xlsx makes a new Excel file', async () => {
    replies.push(call('read_file', {}), call('edit_xlsx', { sheet: 'المبيعات', cells: [{ ref: 'B2', value: 9 }] }), 'عدّلت الشيت');
    const out = await runCosmoEditLoop(env, [{ role: 'system', content: 's' }], ctx(fixture('sample.xlsx', '')), {});
    expect(out.action).toMatchObject({ type: 'file', format: 'xlsx' });
  });

  it('a failed edit never becomes a file and says so', async () => {
    replies.push(call('read_file', {}), call('edit_docx', { replacements: [{ find: 'not in the file', replace: 'x' }] }), 'تم إنشاء الملف المعدّل');
    const out = await runCosmoEditLoop(env, [{ role: 'system', content: 's' }], ctx(fixture('sample.docx', '')), {});
    expect(out.action).toBeUndefined();
    expect(out.text).toMatch(/مفيش ملف جديد/);
  });

  it('open_page and summarize_text answer without a file', async () => {
    const page = await runCosmoTool({ name: 'open_page', args: { page: 'explore' } }, ctx());
    expect(page.action).toMatchObject({ type: 'navigate', page: 'explore' });
    const summary = await runCosmoTool({ name: 'summarize_text', args: { text: 'نص طويل '.repeat(50) } }, ctx());
    expect(summary.ok).toBe(true);
  });

  it('web_search without a key fails honestly instead of pretending to search', async () => {
    const out = await runCosmoTool({ name: 'web_search', args: { query: 'أخبار' } }, ctx());
    expect(out.ok).toBe(false);
    expect(out.result).toContain('غير مفعّل');
  });

  it('create_file refuses a format it cannot build', async () => {    const out = await runCosmoTool({ name: 'create_file', args: { format: 'pptx', title: 'x', content: 'y' } }, ctx());
    expect(out.ok).toBe(false);
    expect(out.action).toBeUndefined();
  });

  it('the wrong edit tool for the attached file is refused, not guessed at', async () => {
    const out = await runCosmoTool({ name: 'edit_xlsx', args: { sheet: 'x', cells: [{ ref: 'A1', value: 1 }] } }, ctx(fixture('sample.docx', '')));
    expect(out.ok).toBe(false);
    expect(out.result).toContain('ليس Excel');
  });

  it('an edit before read_file is refused by the server', async () => {
    const out = await runCosmoTool({ name: 'edit_docx', args: { replacements: [{ find: '5000', replace: '1' }] } }, ctx(fixture('sample.docx', '')));
    expect(out.ok).toBe(false);
    expect(out.result).toContain('read_file');
  });

  it('pdf_pages extracts the pages asked for and returns a new PDF with its one-hour link', async () => {
    replies.push(call('read_file', {}), call('pdf_pages', { op: 'extract', ranges: '2-3' }), 'استخرجت الصفحتين');
    const out = await runCosmoPdfLoop(env, [{ role: 'system', content: 's' }], ctx(await pdfFixture(5)), {});
    expect(out.action).toMatchObject({ type: 'file', format: 'pdf' });
    expect(out.text).toContain('http');
  });

  it('a file turn that answers in prose instead of calling a tool is retried, not shown', async () => {
    replies.push('سأبدأ بفحص الملف لمعرفة الحقول.', call('read_file', {}), call('pdf_pages', { op: 'extract', ranges: '2-3' }), 'استخرجت الصفحتين');
    const out = await runCosmoPdfLoop(env, [{ role: 'system', content: 's' }], ctx(await pdfFixture(5)), {});
    expect(out.action).toMatchObject({ type: 'file', format: 'pdf' });
    expect(out.text).not.toContain('سأبدأ بفحص الملف');
  });

  it('pdf_pages refuses a page past the end by number and makes no file', async () => {
    const out = await runCosmoTool({ name: 'pdf_pages', args: { op: 'extract', ranges: '2-9' } }, { ...ctx(await pdfFixture(3)), state: { read: true } });
    expect(out.ok).toBe(false);
    expect(out.result).toContain('الصفحة 9 مش موجودة في الملف، عدد صفحاته 3');
    expect(out.action).toBeUndefined();
  });

  it('pdf_pages refuses a PDF operation before read_file', async () => {
    const out = await runCosmoTool({ name: 'pdf_pages', args: { op: 'extract', ranges: '1' } }, ctx(await pdfFixture(2)));
    expect(out.ok).toBe(false);
    expect(out.result).toContain('read_file');
  });

  it('pdf_fill_form refuses a field name that is not in the document, with the real list', async () => {
    const out = await runCosmoTool({ name: 'pdf_fill_form', args: { fields: { 'student.nam': 'Youssef' } } }, { ...ctx(await pdfFormFixture()), state: { read: true } });
    expect(out.ok).toBe(false);
    expect(out.result).toContain('student.nam');
    expect(out.result).toContain('student.name');
    expect(out.action).toBeUndefined();
  });

  it('pdf_fill_form fills a real field and returns the stored file', async () => {
    const out = await runCosmoTool({ name: 'pdf_fill_form', args: { fields: { 'student.name': 'Youssef' } } }, { ...ctx(await pdfFormFixture()), state: { read: true } });
    expect(out.ok).toBe(true);
    expect(out.action).toMatchObject({ type: 'file', format: 'pdf' });
    // The reply names the field and the value it was filled with. It does not pin the punctuation around them: a
    // backtick added for the person reading the chat must not turn a working feature into a red test.
    expect(out.result).toContain('student.name');
    expect(out.result).toContain('Youssef');
  });

  it('a file reply is the sentence the check produced, not the model story about it', async () => {
    replies.push(call('read_file', {}), call('pdf_fill_form', { fields: { 'student.name': 'Youssef' } }), 'سأعيد المحاولة على مربع الاختيار بعد شوية');
    const out = await runCosmoPdfLoop(env, [{ role: 'system', content: 's' }], ctx(await pdfFormFixture()), {});
    expect(out.action).toMatchObject({ type: 'file', format: 'pdf' });
    expect(out.text).toContain('student.name');
    expect(out.text).toContain('Youssef');
    expect(out.text).not.toContain('سأعيد المحاولة');
  });

  it('a PDF tool on a Word attachment is refused, not guessed at', async () => {
    const out = await runCosmoTool({ name: 'pdf_pages', args: { op: 'extract', ranges: '1' } }, { ...ctx(fixture('sample.docx', '')), state: { read: true } });
    expect(out.ok).toBe(false);
    expect(out.result).toContain('PDF');
  });

  it('create_chart returns a chart the browser draws, and refuses data that is not a chart', async () => {
    const ok = await runCosmoTool({ name: 'create_chart', args: { kind: 'bar', title: 'درجاتي', labels: ['رياضيات', 'علوم'], series: [{ name: 'الدرجات', values: [18, 15] }] } }, ctx());
    expect(ok.ok).toBe(true);
    expect(ok.action).toMatchObject({ type: 'file', format: 'pdf', title: 'درجاتي' });
    const bad = await runCosmoTool({ name: 'create_chart', args: { kind: 'bar', title: 'x', labels: ['أ', 'ب'], series: [{ name: 'x', values: [1] }] } }, ctx());
    expect(bad.ok).toBe(false);
    expect(bad.result).toContain('فيها 1 قيمة والتسميات 2');
    expect(bad.action).toBeUndefined();
  });

  it('a guest cannot use the tools at all', async () => {
    const out = await runCosmoTool({ name: 'create_file', args: { format: 'txt', title: 'x', content: 'y' } }, { ...ctx(), isGuest: true });
    expect(out.ok).toBe(false);
  });
});
