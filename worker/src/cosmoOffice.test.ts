import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import JSZip from 'jszip';
import { editDocx, editPptx, editXlsx, officeToPdfDoc, readDocx, readPptx, readXlsx } from './cosmoOffice';
import { storableFormat } from './cosmoFiles';

const load = (n: string) => new Uint8Array(readFileSync(new URL(`./fixtures/${n}`, import.meta.url)));

describe('editDocx', () => {
  it('replaces text inside one run and across runs, and appends Arabic paragraphs', async () => {
    const out = await editDocx(load('sample.docx'), { replacements: [{ find: 'Alpha', replace: 'Beta' }, { find: 'Beta is due', replace: 'Beta will ship' }, { find: '5000', replace: '7500' }], append: ['خاتمة التقرير'] });
    const { paragraphs } = await readDocx(out.bytes);
    expect(paragraphs.join('\n')).toContain('Project Beta will ship in March.');
    expect(paragraphs.join('\n')).toContain('7500');
    expect(paragraphs.at(-1)).toBe('خاتمة التقرير');
  });
  it('fails loudly when the text is not there and returns nothing', async () => {
    await expect(editDocx(load('sample.docx'), { replacements: [{ find: 'does not exist', replace: 'x' }] })).rejects.toThrow(/ما لقيتش النص/);
  });
});

describe('editXlsx', () => {
  it('sets cells, a formula and appends rows on a named sheet', async () => {
    const out = await editXlsx(load('sample.xlsx'), { sheet: 'المبيعات', cells: [{ ref: 'B2', value: 9 }, { ref: 'E1', value: 'Note' }], appendRows: [['Bag', 1, 30, '=B4*C4']] });
    const { sheets } = await readXlsx(out.bytes);
    const s = sheets.find(x => x.name === 'المبيعات')!;
    expect(s.lines.join('\n')).toContain('B2=9');
    expect(s.lines.join('\n')).toContain('E1=Note');
    expect(s.lines.join('\n')).toContain('D4==B4*C4');
    expect(s.lines.at(-1)).toContain('A4=Bag');
  });
  it('names the sheets that exist when the sheet is wrong', async () => {
    await expect(editXlsx(load('sample.xlsx'), { sheet: 'Nope', cells: [{ ref: 'A1', value: 1 }] })).rejects.toThrow(/المبيعات.*Notes/);
  });
});

describe('editPptx', () => {
  it('replaces slide text and leaves every other part of the deck as it was', async () => {
    const before = load('sample.pptx');
    const read = await readPptx(before);
    expect(read.slides.length).toBe(3);
    const out = await editPptx(before, { replacements: [
      { find: 'الخلية تحصل على الطاقة من الجلوكوز', replace: 'الخلية تحصل على الطاقة من الغذاء والأكسجين' },
      { find: 'Chlorophyll absorbs light', replace: 'Chlorophyll absorbs red and blue light' },
    ] });
    const after = await readPptx(out.bytes);
    expect(after.slides.length).toBe(read.slides.length);
    const text = JSON.stringify(after.slides);
    expect(text).toContain('الغذاء والأكسجين');
    expect(text).toContain('red and blue light');
    // The slide that was not asked about keeps its text exactly.
    expect(after.slides[2].lines).toEqual(read.slides[2].lines);
  });

  it('refuses text that is not in the deck instead of returning an unchanged copy', async () => {
    await expect(editPptx(load('sample.pptx'), { replacements: [{ find: 'not in this deck', replace: 'x' }] }))
      .rejects.toThrow(/ما لقيتش النص/);
  });
});

describe('office kinds are storable', () => {
  it('can store and sign every kind the edit tools produce', () => {
    // A kind that the edit tool can produce but storage rejects fails at the last step, after the user was told the
    // file was edited: that is how edit_pptx shipped and returned a generic error.
    for (const format of ['docx', 'xlsx', 'pptx', 'pdf']) {
      expect(storableFormat(format)).toBe(true);
    }
  });
});

describe('officeToPdfDoc', () => {
  it('keeps every Word paragraph as the text of the PDF copy', async () => {
    const bytes = load('sample.docx');
    const doc = await officeToPdfDoc(bytes, 'docx');
    const { paragraphs } = await readDocx(bytes);
    expect(doc.paragraphs).toBe(paragraphs.length);
    expect(doc.content).toContain('Project Alpha');
    expect(doc.chars).toBe(doc.content.length);
    expect(doc.truncated).toBe(0);
  });
  it('lays out every sheet and row of a workbook, not a preview of it', async () => {
    const doc = await officeToPdfDoc(load('sample.xlsx'), 'xlsx');
    expect(doc.content).toContain('## المبيعات');
    expect(doc.content).toContain('A1=');
    expect(doc.sheets).toBeGreaterThan(0);
    expect(doc.rows).toBeGreaterThan(0);
  });
  it('refuses a file with no text instead of handing back a blank PDF', async () => {
    const zip = new JSZip();
    zip.file('word/document.xml', '<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p/></w:body></w:document>');
    const bytes = await zip.generateAsync({ type: 'uint8array' });
    await expect(officeToPdfDoc(new Uint8Array(bytes), 'docx')).rejects.toThrow(/مفيهوش نص/);
  });
});
