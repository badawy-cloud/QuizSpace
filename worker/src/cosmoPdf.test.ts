import { describe, expect, it } from 'vitest';
import { PDFDocument } from 'pdf-lib';
import {
  describePages,
  extractPdfPages,
  fillPdfForm,
  fieldsNotDrawn,
  isPdfFile,
  mergePdfDocs,
  normalizeDigits,
  parsePageRanges,
  pdfInfo,
  PdfOpError,
  reviewPdf,
  verifyFilled,
} from './cosmoPdf';

async function blankPdf(pages: number, ink = true): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  for (let i = 0; i < pages; i += 1) {
    const page = doc.addPage([595, 842]);
    if (ink && i < pages) page.drawText(`page ${i + 1}`, { x: 40, y: 800, size: 14 });
  }
  return await doc.save();
}

async function formPdf(): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  const page = doc.addPage([595, 842]);
  page.drawText('form', { x: 40, y: 800, size: 14 });
  const form = doc.getForm();
  const name = form.createTextField('student.name');
  name.addToPage(page, { x: 40, y: 700, width: 240, height: 24 });
  const agree = form.createCheckBox('agree');
  agree.addToPage(page, { x: 40, y: 660, width: 16, height: 16 });
  const grade = form.createDropdown('grade');
  grade.setOptions(['A', 'B', 'C']);
  grade.addToPage(page, { x: 40, y: 620, width: 120, height: 24 });
  return await doc.save();
}

describe('parsePageRanges', () => {
  it('reads 1-based inclusive ranges in the order written', () => {
    expect(parsePageRanges('1-3,7', 10)).toEqual([1, 2, 3, 7]);
    expect(parsePageRanges('5', 5)).toEqual([5]);
    expect(parsePageRanges('3-4', 4)).toEqual([3, 4]);
  });

  it('accepts Arabic-Indic digits, the Arabic comma and the Arabic "and"', () => {
    expect(parsePageRanges('١-٣، ٧', 10)).toEqual([1, 2, 3, 7]);
    expect(parsePageRanges('2 و 5', 10)).toEqual([2, 5]);
    expect(normalizeDigits('١٢٣')).toBe('123');
  });

  it('refuses a page past the end by number, with the real page count', () => {
    expect(() => parsePageRanges('2-9', 8)).toThrow(PdfOpError);
    expect(() => parsePageRanges('2-9', 8)).toThrow(/الصفحة 9 مش موجودة في الملف، عدد صفحاته 8/);
    expect(() => parsePageRanges('12', 8)).toThrow(/الصفحة 12 مش موجودة/);
  });

  it('refuses page zero, a reversed range, and an unreadable token', () => {
    expect(() => parsePageRanges('0', 5)).toThrow(/الترقيم يبدأ من 1/);
    expect(() => parsePageRanges('5-3', 8)).toThrow(/مقلوب/);
    expect(() => parsePageRanges('كل الصفحات', 8)).toThrow(/مش فاهم نطاق الصفحات/);
    expect(() => parsePageRanges('', 8)).toThrow(PdfOpError);
  });

  it('does not repeat a page asked for twice', () => {
    expect(parsePageRanges('2-3,3,2', 5)).toEqual([2, 3]);
  });

  it('describes a page list back in short form', () => {
    expect(describePages([1, 2, 3, 7])).toBe('1-3، 7');
    expect(describePages([4])).toBe('4');
  });
});

describe('isPdfFile', () => {
  it('recognises a PDF by name or by type', () => {
    expect(isPdfFile('ملخص.pdf', '')).toBe(true);
    expect(isPdfFile('file', 'application/pdf')).toBe(true);
    expect(isPdfFile('notes.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document')).toBe(false);
  });
});

describe('extractPdfPages', () => {
  it('keeps exactly the pages asked for, in order, and passes its own review', async () => {
    const source = await blankPdf(5);
    const out = await extractPdfPages(source, [4, 2]);
    const info = await pdfInfo(out);
    expect(info.pages).toBe(2);
    expect(await reviewPdf(out, 2)).toMatchObject({ ok: true, pages: 2 });
  });
});

describe('mergePdfDocs', () => {
  it('appends the documents in the order given', async () => {
    const out = await mergePdfDocs([await blankPdf(2), await blankPdf(3)]);
    expect(await reviewPdf(out, 5)).toMatchObject({ ok: true, pages: 5 });
  });
});

describe('pdfInfo and fillPdfForm', () => {
  it('lists the real field names, types and choices', async () => {
    const info = await pdfInfo(await formPdf());
    expect(info.pages).toBe(1);
    expect(info.fields.map((field) => [field.name, field.type])).toEqual([
      ['student.name', 'text'],
      ['agree', 'checkbox'],
      ['grade', 'dropdown'],
    ]);
    expect(info.fields[2].options).toEqual(['A', 'B', 'C']);
  });

  it('fills the fields and reads the saved document back', async () => {
    const filled = await fillPdfForm(await formPdf(), { 'student.name': 'Youssef', agree: 'نعم', grade: 'B' });
    expect(filled.filled).toEqual([
      { name: 'student.name', value: 'Youssef' },
      { name: 'agree', value: 'نعم' },
      { name: 'grade', value: 'B' },
    ]);
    expect(await verifyFilled(filled.bytes, filled.filled)).toEqual({ ok: true });
    const again = await pdfInfo(filled.bytes);
    expect(again.fields.find((field) => field.name === 'grade')?.value).toBe('B');
  });

  it('refuses an Arabic value in a form whose own font cannot hold it, and makes no file', async () => {
    await expect(fillPdfForm(await formPdf(), { 'student.name': 'يوسف' })).rejects.toThrow(/مش بيقبل حروف عربية/);
    await expect(fillPdfForm(await formPdf(), { 'student.name': 'يوسف' })).rejects.toThrow(/«student\.name»/);
  });

  it('refuses a field name that is not in the document, with the real list', async () => {    const call = fillPdfForm(await formPdf(), { 'student.nam': 'يوسف' });
    await expect(call).rejects.toThrow(/مفيش حقل بالاسم «student.nam»/);
    await expect(call).rejects.toThrow(/student\.name، agree، grade/);
  });

  it('refuses a value that is not one of the field choices', async () => {
    await expect(fillPdfForm(await formPdf(), { grade: 'Z' })).rejects.toThrow(/الاختيارات: A، B، C/);
  });

  it('refuses a PDF that has no form fields at all', async () => {
    await expect(fillPdfForm(await blankPdf(1), { any: 'x' })).rejects.toThrow(/مفيش فيه حقول نموذج/);
  });

  it('keeps the fields editable unless flattening was asked for', async () => {
    const plain = await fillPdfForm(await formPdf(), { 'student.name': 'Youssef' });
    expect(plain.flattened).toBe(false);
    expect((await pdfInfo(plain.bytes)).fields).toHaveLength(3);
    const flat = await fillPdfForm(await formPdf(), { 'student.name': 'Youssef' }, { flatten: true });
    expect(flat.flattened).toBe(true);
    expect((await pdfInfo(flat.bytes)).fields).toHaveLength(0);
  });
});

describe('a flattened form must show its values', () => {
  it('draws every filled value on the page it hands over', async () => {
    const flat = await fillPdfForm(await formPdf(), { 'student.name': 'Youssef Badawy', grade: 'B' }, { flatten: true });
    expect(flat.flattened).toBe(true);
    expect(await fieldsNotDrawn(flat.bytes, flat.filled)).toEqual([]);
  });

  it('names a field whose value never reached the page', async () => {
    // The shape of the shipped bug: a form flattened with nothing typed into it, so the page draws blank boxes while
    // the reply says the form was filled.
    const doc = await PDFDocument.load(await formPdf());
    doc.getForm().flatten();
    const bytes = await doc.save();
    expect(await fieldsNotDrawn(bytes, [{ name: 'student.name', value: 'Youssef Badawy' }])).toEqual(['student.name']);
  });
});

describe('reviewPdf', () => {
  it('catches a page that came out with nothing drawn on it', async () => {
    const doc = await PDFDocument.create();
    doc.addPage([595, 842]).drawText('one', { x: 40, y: 800, size: 12 });
    doc.addPage([595, 842]);
    const review = await reviewPdf(await doc.save(), 2);
    expect(review.ok).toBe(false);
    expect(review.emptyPages).toEqual([2]);
  });

  it('catches a page count that does not match what was asked for', async () => {
    const review = await reviewPdf(await blankPdf(3), 2);
    expect(review.ok).toBe(false);
    expect(review.problem).toContain('3 صفحة بدل 2');
  });

  it('accepts a page whose only content is a form field', async () => {
    const doc = await PDFDocument.create();
    const page = doc.addPage([595, 842]);
    doc.getForm().createTextField('only').addToPage(page, { x: 40, y: 700, width: 200, height: 20 });
    expect(await reviewPdf(await doc.save(), 1)).toMatchObject({ ok: true, pages: 1 });
  });
});
