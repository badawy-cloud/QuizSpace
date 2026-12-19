import { describe, expect, it } from 'vitest';
import { buildOfficeTextPdf } from './cosmoOfficePdf';

const text = async (blob: Blob) => new TextDecoder('latin1').decode(new Uint8Array(await blob.arrayBuffer()));

describe('buildOfficeTextPdf', () => {
  it('draws the words as text with the embedded font, not as a picture of the page', async () => {
    const blob = await buildOfficeTextPdf({
      title: 'convert-a (PDF)',
      content: 'تقرير تجربة التحويل\n\nهذه نسخة تجريبية لاختبار التحويل.\n\n## المبيعات\n- A1=Item | B1=Qty\n- A2=Pen | B2=3',
    });
    const raw = await text(blob);
    expect(raw.startsWith('%PDF')).toBe(true);
    expect(raw).toContain('/Cairo');
    expect(raw).toContain('ToUnicode');
    // The regression this test exists for: a page of JPEG is not preserved text.
    expect(raw.includes('/DCTDecode')).toBe(false);
    expect(blob.size).toBeGreaterThan(3000);
  });

  it('refuses to hand over a document with nothing drawn', async () => {
    await expect(buildOfficeTextPdf({ title: 'x', content: '   ' })).rejects.toThrow(/no drawn content|review failed/);
  });
});
