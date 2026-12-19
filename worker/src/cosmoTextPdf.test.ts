import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { PDFDocument } from 'pdf-lib';
import { baseLetters, hasPresentationForms, remapCmap, remapPdfToUnicode } from './cosmoTextPdf';

const fixture = () => new Uint8Array(readFileSync(new URL('./fixtures/jspdf-arabic.pdf', import.meta.url)));
const latin1 = (bytes: Uint8Array) => new TextDecoder('latin1').decode(bytes);

describe('baseLetters', () => {
  it('turns a presentation form back into the letter it is a shape of', () => {
    expect(baseLetters('fe97')).toBe('ت');
    expect(baseLetters('fefb')).toBe('لا');
  });
});

describe('remapCmap', () => {
  it('rewrites every glyph entry and leaves the rest of the map alone', () => {
    const { text, replaced } = remapCmap('1 beginbfchar\n<01> <fe8d>\n<02> <fe91>\nendbfchar');
    expect(replaced).toBe(2);
    expect(text).toContain('<01> <0627>');
    expect(text).toContain('<02> <0628>');
    expect(hasPresentationForms(text)).toBe(false);
  });
});

describe('remapPdfToUnicode', () => {
  it('makes the Arabic in a jsPDF file the letters a person typed', async () => {
    const before = fixture();
    expect(/<[0-9a-fA-F]{4}>\s*<f[ef][0-9a-fA-F]{2}/i.test(latin1(before))).toBe(true);
    const after = await remapPdfToUnicode(before);
    const raw = latin1(after);
    expect(raw.startsWith('%PDF')).toBe(true);
    // The map no longer points at presentation forms (the font's own bytes are not the map, so scan the blocks).
    const blocks = raw.match(/beginbfchar[\s\S]*?endbfchar/g) || [];
    expect(blocks.length).toBeGreaterThan(0);
    for (const block of blocks) expect(/<[0-9a-fA-F]{4}>\s*<f[ef][0-9a-fA-F]{2}/i.test(block)).toBe(false);
    expect(raw).toContain('<0644>');
    // The file still opens and still has its page and its text operators.
    const doc = await PDFDocument.load(after);
    expect(doc.getPageCount()).toBe(1);
    expect(raw).toContain('Tj');
  });

  it('leaves a PDF with nothing to rewrite byte for byte', async () => {
    const plain = await PDFDocument.create();
    plain.addPage([200, 200]);
    const bytes = new Uint8Array(await plain.save({ useObjectStreams: false }));
    const after = await remapPdfToUnicode(bytes);
    expect(after).toBe(bytes);
  });
});
