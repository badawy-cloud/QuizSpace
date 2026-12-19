/**
 * A PDF Cosmo drew with jsPDF stores Arabic as presentation forms, so copying a sentence out of it and pasting it
 * somewhere else gives glyph shapes instead of letters. This rewrites the font's ToUnicode map back to the letters a
 * person typed, which is what a clipboard, a search box and a screen reader all read.
 *
 * The drawing itself is untouched: only the map from glyph to character changes, so the page looks the same and the
 * text it stands for becomes the text the file was converted from.
 */
import { PDFDocument, PDFName, PDFRawStream } from 'pdf-lib';

const CMAP_BLOCK = /beginbfchar[\s\S]*?endbfchar/g;
const CMAP_ENTRY = /<([0-9a-fA-F]{2,8})>\s*<([0-9a-fA-F]+)>/g;
/** Arabic presentation forms: what jsPDF writes, and what nobody wants on their clipboard. */
const PRESENTATION_FORM = /[\uFB50-\uFDFF\uFE70-\uFEFF]/;

/** The letters behind a run of presentation-form code points, in logical order. */
export function baseLetters(hex: string): string {
  const chars: string[] = [];
  for (let i = 0; i + 4 <= hex.length; i += 4) chars.push(String.fromCharCode(parseInt(hex.slice(i, i + 4), 16)));
  return chars.join('').normalize('NFKC');
}

const hexOf = (text: string) => [...text].map(c => c.codePointAt(0)!.toString(16).padStart(4, '0')).join('');

/** Rewrites every glyph-to-character entry in a ToUnicode map. Returns the count it changed. */
export function remapCmap(text: string): { text: string; replaced: number } {
  let replaced = 0;
  const out = text.replace(CMAP_BLOCK, (block) =>
    block.replace(CMAP_ENTRY, (_all, glyph: string, target: string) => {
      const base = baseLetters(target);
      if (!base) return _all;
      const hex = hexOf(base);
      if (hex === target.toLowerCase()) return _all;
      replaced += 1;
      return `<${glyph}> <${hex}>`;
    }),
  );
  return { text: out, replaced };
}

/** True when a string still carries Arabic presentation forms, which means the map was not fully rewritten. */
export const hasPresentationForms = (text: string) => PRESENTATION_FORM.test(text);

/**
 * The same PDF with its ToUnicode maps rewritten. A file with no such map (nothing to fix) comes back unchanged, so
 * this is safe to run on every PDF the chat stores.
 */
export async function remapPdfToUnicode(bytes: Uint8Array): Promise<Uint8Array> {
  const doc = await PDFDocument.load(bytes, { updateMetadata: false });
  let touched = 0;
  for (const [ref, object] of doc.context.enumerateIndirectObjects()) {
    if (!(object instanceof PDFRawStream)) continue;
    const text = new TextDecoder('latin1').decode(object.contents);
    if (!/beginbfchar/.test(text)) continue;
    const { text: fixed, replaced } = remapCmap(text);
    if (!replaced || fixed === text) continue;
    const dict = object.dict;
    dict.delete(PDFName.of('Filter'));
    dict.delete(PDFName.of('DecodeParms'));
    doc.context.assign(ref, PDFRawStream.of(dict, new TextEncoder().encode(fixed)));
    touched += 1;
  }
  if (!touched) return bytes;
  return new Uint8Array(await doc.save({ useObjectStreams: false }));
}
