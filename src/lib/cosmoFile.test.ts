// @vitest-environment jsdom
import { describe, expect, it, vi } from 'vitest';
import { downloadUrlAsFile, fileExtension, parseDocument, safeFileName } from './cosmoFile';

describe('cosmo file helpers', () => {
  it('parses headings, bullets, numbered items and paragraphs', () => {
    expect(parseDocument('# العنوان\n\nسطر أول\nسطر ثان\n- **نقطة** مهمة\n١. بند')).toEqual([
      { kind: 'h1', text: 'العنوان' },
      { kind: 'p', text: 'سطر أول سطر ثان' },
      { kind: 'li', marker: '•', text: 'نقطة مهمة' },
      { kind: 'li', marker: '١.', text: 'بند' },
    ]);
  });
  it('parses ### as h3 and deeper headings as h3 too', () => {
    expect(parseDocument('## عنوان فرعي\n### أصغر\n#### أعمق')).toEqual([
      { kind: 'h2', text: 'عنوان فرعي' },
      { kind: 'h3', text: 'أصغر' },
      { kind: 'h3', text: 'أعمق' },
    ]);
  });
  it('parses a pipe table with a separator row', () => {
    const md = [
      'قبل الجدول',
      '',
      '| العضو | الوظيفة |',
      '|---|---|',
      '| القلب | **ضخ** الدم |',
      '| الكبد |',
      '',
      'بعد الجدول',
    ].join('\n');
    expect(parseDocument(md)).toEqual([
      { kind: 'p', text: 'قبل الجدول' },
      { kind: 'table', header: ['العضو', 'الوظيفة'], rows: [['القلب', 'ضخ الدم'], ['الكبد', '']] },
      { kind: 'p', text: 'بعد الجدول' },
    ]);
  });
  it('parses a table without outer pipes and keeps escaped pipes in cells', () => {
    expect(parseDocument('A | B\n--- | ---\nx \\| y | 3')).toEqual([
      { kind: 'table', header: ['A', 'B'], rows: [['x | y', '3']] },
    ]);
  });
  it('leaves a pipe in prose as prose when there is no separator row', () => {
    expect(parseDocument('الاختيار أ | ب هو الأفضل\nسطر تاني')).toEqual([
      { kind: 'p', text: 'الاختيار أ | ب هو الأفضل سطر تاني' },
    ]);
  });
  it('maps blockquote labels to callout tones', () => {
    expect(parseDocument('> تعريف: الخلية هي وحدة البناء')).toEqual([
      { kind: 'callout', tone: 'def', title: 'تعريف', items: [{ text: 'الخلية هي وحدة البناء' }] },
    ]);
    expect(parseDocument('> **تنبيه امتحان:** ركّز على الأرقام')).toEqual([
      { kind: 'callout', tone: 'tip', title: 'تنبيه امتحان', items: [{ text: 'ركّز على الأرقام' }] },
    ]);
    expect(parseDocument('> معادلة: E = mc^2')).toEqual([
      { kind: 'callout', tone: 'formula', title: 'معادلة', items: [{ text: 'E = mc^2' }] },
    ]);
    expect(parseDocument('> قانون: القوة تساوي الكتلة في العجلة')).toEqual([
      { kind: 'callout', tone: 'formula', title: 'قانون', items: [{ text: 'القوة تساوي الكتلة في العجلة' }] },
    ]);
    expect(parseDocument('> Formula: V = IR')).toEqual([
      { kind: 'callout', tone: 'formula', title: 'Formula', items: [{ text: 'V = IR' }] },
    ]);
    expect(parseDocument('> Definition: a cell is the unit of life')).toEqual([
      { kind: 'callout', tone: 'def', title: 'Definition', items: [{ text: 'a cell is the unit of life' }] },
    ]);
  });
  it('keeps a dash subtitle in the callout title and list items in its body', () => {
    const md = '> اسكيمة الحفظ — قواعد التصحيح\n> - كل ٣ درجات فرق\n> - البروتين يطرح ٠.٠٠٣';
    expect(parseDocument(md)).toEqual([
      {
        kind: 'callout',
        tone: 'mem',
        title: 'اسكيمة الحفظ — قواعد التصحيح',
        items: [
          { marker: '•', text: 'كل ٣ درجات فرق' },
          { marker: '•', text: 'البروتين يطرح ٠.٠٠٣' },
        ],
      },
    ]);
    expect(parseDocument('> للحفظ: أ ب ج')).toEqual([
      { kind: 'callout', tone: 'mem', title: 'للحفظ', items: [{ text: 'أ ب ج' }] },
    ]);
    expect(parseDocument('> خلاصة الدرس في سطر')).toEqual([
      { kind: 'callout', tone: 'mem', title: 'خلاصة', items: [{ text: 'الدرس في سطر' }] },
    ]);
  });
  it('puts a short phrase before the colon into the callout title', () => {
    expect(parseDocument('> تعريف الخلية: هي وحدة البناء والوظيفة')).toEqual([
      { kind: 'callout', tone: 'def', title: 'تعريف الخلية', items: [{ text: 'هي وحدة البناء والوظيفة' }] },
    ]);
  });
  it('groups consecutive quote lines and titles an unlabelled quote ملحوظة', () => {
    const md = '> سطر أول\n> سطر ثان\n\nفقرة\n\n> مهم: انتبه هنا';
    expect(parseDocument(md)).toEqual([
      { kind: 'callout', tone: 'def', title: 'ملحوظة', items: [{ text: 'سطر أول سطر ثان' }] },
      { kind: 'p', text: 'فقرة' },
      { kind: 'callout', tone: 'tip', title: 'مهم', items: [{ text: 'انتبه هنا' }] },
    ]);
  });
  it('makes a safe file name', () => {
    expect(safeFileName('ملخص: الخلية/النواة?', 'pdf')).toBe('ملخص الخلية النواة .pdf'.replace(' .', '.'));
    expect(safeFileName('   ', 'txt')).toBe('cosmo.txt');
  });
});

describe('downloadUrlAsFile', () => {
  it('saves the fetched bytes through a blob URL with the given filename, never navigating to the signed link', async () => {
    const blob = new Blob(['png-bytes'], { type: 'image/png' });
    vi.stubGlobal('fetch', vi.fn(async () => new Response(blob, { status: 200 })));
    const createObjectURL = vi.fn(() => 'blob:preview');
    const revokeObjectURL = vi.fn();
    vi.stubGlobal('URL', Object.assign(URL, { createObjectURL, revokeObjectURL }));
    const clicked: Array<{ href: string; download: string }> = [];
    const realCreate = document.createElement.bind(document);
    vi.spyOn(document, 'createElement').mockImplementation(((tag: string) => {
      const el = realCreate(tag) as HTMLAnchorElement;
      if (tag === 'a') el.click = () => clicked.push({ href: el.href, download: el.download });
      return el;
    }) as typeof document.createElement);
    const ok = await downloadUrlAsFile('https://x.supabase.co/storage/v1/object/sign/cosmo-generated-files/u/a.png?token=secret', 'صورة الحب.png');
    expect(ok).toBe(true);
    expect(clicked).toEqual([{ href: 'blob:preview', download: 'صورة الحب.png' }]);
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
  });

  it('reports a dead link instead of navigating to it', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response('gone', { status: 404 })));
    expect(await downloadUrlAsFile('https://x.supabase.co/a.png?token=secret', 'a.png')).toBe(false);
    vi.unstubAllGlobals();
  });

  it('reads the original extension off a signed URL', () => {
    expect(fileExtension('https://x.supabase.co/storage/v1/object/sign/b/u/a.PNG?token=t', 'bin')).toBe('png');
    expect(fileExtension('https://x.supabase.co/noext?token=t', 'mp3')).toBe('mp3');
  });
});
