/**
 * Editing existing Word and Excel files for Cosmo. Both functions return a NEW file and never touch the original.
 * They work on the OOXML parts directly (JSZip), so everything the user did not ask to change stays as it was.
 * A replacement that finds nothing, or a sheet that does not exist, throws an Arabic error instead of
 * returning an unchanged copy that looks like success.
 */
import JSZip from 'jszip';

export class OfficeEditError extends Error {}

const ARABIC = /[\u0600-\u06FF]/;
const xmlDecode = (s: string) => s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n))).replace(/&#x([0-9a-f]+);/gi, (_, n) => String.fromCodePoint(parseInt(n, 16))).replace(/&amp;/g, '&');
const xmlEncode = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

export type FileKind = 'docx' | 'xlsx' | 'pptx';
export function officeKind(name: string, mimeType: string): FileKind | null {
  if (/\.docx$/i.test(name) || mimeType.includes('wordprocessingml')) return 'docx';
  if (/\.xlsx$/i.test(name) || mimeType.includes('spreadsheetml')) return 'xlsx';
  if (/\.pptx$/i.test(name) || mimeType.includes('presentationml')) return 'pptx';
  return null;
}
export const OFFICE_MIME: Record<FileKind, string> = {
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
};

async function open(bytes: Uint8Array, kind: FileKind): Promise<JSZip> {
  try {
    const zip = await JSZip.loadAsync(bytes);
    const main = kind === 'docx' ? 'word/document.xml' : kind === 'xlsx' ? 'xl/workbook.xml' : 'ppt/presentation.xml';
    if (!zip.file(main)) throw new Error('missing part');
    return zip;
  } catch {
    throw new OfficeEditError('ما قدرتش أفتح الملف. غالبًا هو بصيغة قديمة (doc أو xls أو ppt) أو تالف. احفظه بصيغة docx أو xlsx أو pptx وارفعه تاني.');
  }
}

/* ------------------------------- Word ------------------------------- */
const PARA = /<w:p(?=[\s>])[\s\S]*?<\/w:p>/g;
const RUN_TEXT = /(<w:t(?:\s[^>]*)?>)([\s\S]*?)(<\/w:t>)/g;
const paraText = (p: string) => [...p.matchAll(RUN_TEXT)].map(m => xmlDecode(m[2])).join('');

export async function readDocx(bytes: Uint8Array): Promise<{ paragraphs: string[] }> {
  const zip = await open(bytes, 'docx');
  const xml = await zip.file('word/document.xml')!.async('string');
  return { paragraphs: (xml.match(PARA) || []).map(paraText).filter(t => t.trim()) };
}

export interface DocxEdit { replacements?: Array<{ find: string; replace: string }>; append?: string[] }

export async function editDocx(bytes: Uint8Array, edit: DocxEdit): Promise<{ bytes: Uint8Array; summary: string; chars: number; preview: string }> {
  const zip = await open(bytes, 'docx');
  let xml = await zip.file('word/document.xml')!.async('string');
  const replacements = (edit.replacements || []).filter(r => r && typeof r.find === 'string' && r.find.length > 0 && typeof r.replace === 'string');
  const append = (edit.append || []).filter(t => typeof t === 'string' && t.trim());
  if (!replacements.length && !append.length) throw new OfficeEditError('ما فيش تعديل مطلوب: لازم تحدد نصًا يتبدّل أو فقرات تتضاف.');

  const counts = replacements.map(() => 0);
  xml = xml.replace(PARA, (para) => {
    let out = para;
    replacements.forEach((r, i) => {
      // 1) The text sits inside one run: replace it there and keep that run's formatting.
      let hit = 0;
      out = out.replace(RUN_TEXT, (all, open_, text, close) => {
        const plain = xmlDecode(text);
        if (!plain.includes(r.find)) return all;
        hit += plain.split(r.find).length - 1;
        return `${open_.replace(/\sxml:space="[^"]*"/, '').replace(/^<w:t/, '<w:t xml:space="preserve"')}${xmlEncode(plain.split(r.find).join(r.replace))}${close}`;
      });
      // 2) The text spans several runs: put the new paragraph text in the first run and empty the others.
      if (!hit) {
        const full = paraText(out);
        if (full.includes(r.find)) {
          hit = full.split(r.find).length - 1;
          const next = xmlEncode(full.split(r.find).join(r.replace));
          let first = true;
          out = out.replace(RUN_TEXT, (_all, open_, _t, close) => {
            const o = open_.replace(/\sxml:space="[^"]*"/, '').replace(/^<w:t/, '<w:t xml:space="preserve"');
            if (first) { first = false; return `${o}${next}${close}`; }
            return `${o}${close}`;
          });
        }
      }
      counts[i] += hit;
    });
    return out;
  });
  const missing = replacements.filter((_, i) => counts[i] === 0).map(r => `«${r.find.slice(0, 60)}»`);
  if (missing.length) {
    throw new OfficeEditError(`ما لقيتش النص ده في الملف: ${missing.join('، ')}. ما اتعملش أي تعديل. راجع النص الأصلي بالحرف (read_file) وحاول تاني.`);
  }

  if (append.length) {
    const paras = append.map(t => {
      const rtl = ARABIC.test(t);
      return `<w:p>${rtl ? '<w:pPr><w:bidi/></w:pPr>' : ''}<w:r>${rtl ? '<w:rPr><w:rtl/></w:rPr>' : ''}<w:t xml:space="preserve">${xmlEncode(t)}</w:t></w:r></w:p>`;
    }).join('');
    const sect = xml.lastIndexOf('<w:sectPr');
    const bodyEnd = xml.lastIndexOf('</w:body>');
    const at = sect !== -1 && sect < bodyEnd && !/<\/w:p>\s*$/.test(xml.slice(sect, bodyEnd)) ? sect : bodyEnd;
    if (bodyEnd === -1) throw new OfficeEditError('بنية ملف Word غير متوقعة، ما قدرتش أضيف الفقرات.');
    xml = xml.slice(0, at) + paras + xml.slice(at);
  }
  zip.file('word/document.xml', xml);
  const out = await zip.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
  const all = (xml.match(PARA) || []).map(paraText).filter(t => t.trim());
  const chars = all.join('\n').length;
  const done = [replacements.length ? `${counts.reduce((a, b) => a + b, 0)} استبدال` : '', append.length ? `${append.length} فقرة مضافة` : ''].filter(Boolean).join(' و');
  return { bytes: out, summary: done, chars, preview: all.slice(0, 6).join(' / ').slice(0, 400) };
}

/* ------------------------------- Excel ------------------------------- */
const colNum = (letters: string) => letters.split('').reduce((n, ch) => n * 26 + ch.charCodeAt(0) - 64, 0);
const colName = (n: number) => { let s = ''; while (n > 0) { const m = (n - 1) % 26; s = String.fromCharCode(65 + m) + s; n = Math.floor((n - 1) / 26); } return s; };
const CELL_REF = /^([A-Z]{1,3})([1-9][0-9]{0,6})$/;

async function sheetIndex(zip: JSZip): Promise<Array<{ name: string; path: string }>> {
  const wb = await zip.file('xl/workbook.xml')!.async('string');
  const relsFile = zip.file('xl/_rels/workbook.xml.rels');
  const rels = relsFile ? await relsFile.async('string') : '';
  const target = new Map<string, string>();
  for (const m of rels.matchAll(/<Relationship\b[^>]*>/g)) {
    const id = /\bId="([^"]*)"/.exec(m[0])?.[1];
    const t = /\bTarget="([^"]*)"/.exec(m[0])?.[1];
    if (id && t) target.set(id, t.startsWith('/') ? t.slice(1) : `xl/${t.replace(/^\.\//, '')}`);
  }
  const out: Array<{ name: string; path: string }> = [];
  for (const m of wb.matchAll(/<sheet\b[^>]*>/g)) {
    const name = /\bname="([^"]*)"/.exec(m[0])?.[1];
    const rid = /\br:id="([^"]*)"/.exec(m[0])?.[1];
    const path = rid ? target.get(rid) : undefined;
    if (name && path && zip.file(path)) out.push({ name: xmlDecode(name), path });
  }
  return out;
}

async function sharedStrings(zip: JSZip): Promise<string[]> {
  const f = zip.file('xl/sharedStrings.xml');
  if (!f) return [];
  const xml = await f.async('string');
  return (xml.match(/<si\b[\s\S]*?<\/si>/g) || []).map(si => [...si.matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map(m => xmlDecode(m[1])).join(''));
}

export async function readXlsx(bytes: Uint8Array, maxRows = 25, maxCellChars = 80): Promise<{ sheets: Array<{ name: string; rows: number; lines: string[]; truncated: number }> }> {
  const zip = await open(bytes, 'xlsx');
  const shared = await sharedStrings(zip);
  const sheets: Array<{ name: string; rows: number; lines: string[]; truncated: number }> = [];
  for (const s of await sheetIndex(zip)) {
    const xml = await zip.file(s.path)!.async('string');
    const rows = xml.match(/<row\b[\s\S]*?(?:<\/row>|\/>)/g) || [];
    const lines: string[] = [];
    // A value longer than the display limit is counted, so a copy made from this read can say it was cut.
    let truncated = 0;
    for (const row of rows.slice(0, maxRows)) {
      const cells: string[] = [];
      for (const c of row.matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
        const ref = /\br="([^"]*)"/.exec(c[1])?.[1] || '';
        const t = /\bt="([^"]*)"/.exec(c[1])?.[1];
        const body = c[2] || '';
        const f = /<f\b[^>]*>([\s\S]*?)<\/f>/.exec(body)?.[1];
        const v = /<v>([\s\S]*?)<\/v>/.exec(body)?.[1];
        const inl = /<is>[\s\S]*?<\/is>/.exec(body);
        let val = '';
        if (f) val = `=${xmlDecode(f)}`;
        else if (t === 's' && v != null) val = shared[Number(v)] ?? '';
        else if (inl) val = [...inl[0].matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map(m => xmlDecode(m[1])).join('');
        else if (v != null) val = xmlDecode(v);
        if (val !== '') {
          if (val.length > maxCellChars) truncated += 1;
          cells.push(`${ref}=${val.slice(0, maxCellChars)}`);
        }
      }
      if (cells.length) lines.push(cells.join(' | '));
    }
    sheets.push({ name: s.name, rows: rows.length, lines, truncated });
  }
  return { sheets };
}

/* --------------------------- Word/Excel to PDF --------------------------- */

/** The text of a Word or Excel file, laid out as the document Cosmo's PDF builder draws. */
export interface OfficePdfDoc { content: string; paragraphs: number; sheets: number; rows: number; chars: number; truncated: number }

/** Beyond this the PDF stops being a copy of the file and becomes a wall of pages the reader cannot use. */
export const OFFICE_PDF_MAX_CHARS = 200_000;

/**
 * The text of the attached Word or Excel file, as the markdown Cosmo's PDF builder already knows how to draw.
 *
 * This is a text-preserving copy, and the receipt says so in those words: the words and the values come through,
 * but the page engine that made the original (columns, images, colours, cell widths) is not reproduced here. A file
 * with no text at all is refused by name instead of becoming a blank PDF that looks like a successful conversion.
 */
export async function officeToPdfDoc(bytes: Uint8Array, kind: 'docx' | 'xlsx'): Promise<OfficePdfDoc> {
  const empty = new OfficeEditError('الملف مفيهوش نص أقدر أحوّله. التحويل بيعمل نسخة PDF من النص، فملف صور أو رسومات بس مش هيتحوّل. لو الملف فيه نص، جرّب ترفعه تاني أو حوّله لـdocx أو xlsx الأول.');
  if (kind === 'docx') {
    const { paragraphs } = await readDocx(bytes);
    const content = paragraphs.map(p => p.trim()).filter(Boolean).join('\n\n');
    if (!content) throw empty;
    if (content.length > OFFICE_PDF_MAX_CHARS) throw new OfficeEditError(`نص الملف أطول من الحد (${content.length} حرف، والحد ${OFFICE_PDF_MAX_CHARS}). قسّم الملف أو حوّل جزءًا منه.`);
    return { content, paragraphs: paragraphs.length, sheets: 0, rows: 0, chars: content.length, truncated: 0 };
  }
  const { sheets } = await readXlsx(bytes, 100_000, 5_000);
  const blocks: string[] = [];
  let rows = 0;
  let truncated = 0;
  for (const sheet of sheets) {
    truncated += sheet.truncated;
    if (!sheet.lines.length) continue;
    blocks.push(`## ${sheet.name}`, ...sheet.lines.map(line => `- ${line}`));
    rows += sheet.lines.length;
  }
  const content = blocks.join('\n').trim();
  if (!content) throw empty;
  if (content.length > OFFICE_PDF_MAX_CHARS) throw new OfficeEditError(`قيم الشيت أطول من الحد (${content.length} حرف، والحد ${OFFICE_PDF_MAX_CHARS}). قسّم الملف أو حوّل شيت واحد.`);
  return { content, paragraphs: 0, sheets: sheets.filter(s => s.lines.length).length, rows, chars: content.length, truncated };
}

export interface XlsxEdit { sheet: string; cells?: Array<{ ref: string; value: string | number }>; appendRows?: Array<Array<string | number>> }

function cellXml(ref: string, value: string | number, style?: string): string {
  const s = style ? ` s="${style}"` : '';
  if (typeof value === 'string' && value.startsWith('=')) return `<c r="${ref}"${s}><f>${xmlEncode(value.slice(1))}</f></c>`;
  if (typeof value === 'number' && Number.isFinite(value)) return `<c r="${ref}"${s}><v>${value}</v></c>`;
  return `<c r="${ref}"${s} t="inlineStr"><is><t xml:space="preserve">${xmlEncode(String(value))}</t></is></c>`;
}

export async function editXlsx(bytes: Uint8Array, edit: XlsxEdit): Promise<{ bytes: Uint8Array; summary: string; sheets: string }> {
  const zip = await open(bytes, 'xlsx');
  const index = await sheetIndex(zip);
  const target = index.find(s => s.name === edit.sheet) || index.find(s => s.name.toLowerCase() === String(edit.sheet || '').toLowerCase());
  if (!target) throw new OfficeEditError(`ما فيش شيت اسمه «${edit.sheet}». الشيتات الموجودة: ${index.map(s => `«${s.name}»`).join('، ') || 'لا يوجد'}. ما اتعملش أي تعديل.`);
  const cells = (edit.cells || []).filter(c => c && typeof c.ref === 'string');
  const appendRows = (edit.appendRows || []).filter(r => Array.isArray(r) && r.length);
  if (!cells.length && !appendRows.length) throw new OfficeEditError('ما فيش تعديل مطلوب: لازم تحدد خلايا تتغيّر أو صفوفًا تتضاف.');
  for (const c of cells) if (!CELL_REF.test(c.ref.toUpperCase())) throw new OfficeEditError(`عنوان الخلية «${c.ref}» غير صالح. استخدم شكل مثل B3.`);

  let xml = await zip.file(target.path)!.async('string');
  if (/<sheetData\s*\/>/.test(xml)) xml = xml.replace(/<sheetData\s*\/>/, '<sheetData></sheetData>');
  if (!/<sheetData[\s>]/.test(xml)) throw new OfficeEditError('بنية الشيت غير متوقعة، ما قدرتش أعدّله.');

  // Parse rows into a map so cells can be placed in order.
  const open_ = xml.indexOf('>', xml.indexOf('<sheetData')) + 1;
  const close_ = xml.indexOf('</sheetData>');
  const rowsXml = xml.slice(open_, close_);
  const rows = new Map<number, { attrs: string; cells: Map<number, string> }>();
  for (const m of rowsXml.matchAll(/<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
    const r = Number(/\br="(\d+)"/.exec(m[1])?.[1]);
    if (!r) continue;
    const cm = new Map<number, string>();
    for (const c of (m[2] || '').matchAll(/<c\b[^>]*?(?:\/>|>[\s\S]*?<\/c>)/g)) {
      const ref = /\br="([A-Z]+)\d+"/.exec(c[0])?.[1];
      if (ref) cm.set(colNum(ref), c[0]);
    }
    rows.set(r, { attrs: m[1].replace(/\sspans="[^"]*"/, ''), cells: cm });
  }
  const put = (ref: string, value: string | number) => {
    const [, col, rowStr] = CELL_REF.exec(ref.toUpperCase()) as RegExpExecArray;
    const r = Number(rowStr);
    const row = rows.get(r) || { attrs: ` r="${r}"`, cells: new Map<number, string>() };
    const old = row.cells.get(colNum(col));
    const style = old ? /\bs="(\d+)"/.exec(old.match(/^<c\b[^>]*/)![0])?.[1] : undefined;
    row.cells.set(colNum(col), cellXml(`${col}${r}`, value, style));
    rows.set(r, row);
  };
  cells.forEach(c => put(c.ref, c.value));
  let last = Math.max(0, ...rows.keys());
  for (const values of appendRows) {
    last += 1;
    values.forEach((v, i) => { if (v !== '' && v != null) put(`${colName(i + 1)}${last}`, v); });
  }
  const rebuilt = [...rows.entries()].sort((a, b) => a[0] - b[0]).map(([, row]) => `<row${row.attrs}>${[...row.cells.entries()].sort((a, b) => a[0] - b[0]).map(([, c]) => c).join('')}</row>`).join('');
  xml = xml.slice(0, open_) + rebuilt + xml.slice(close_);
  xml = xml.replace(/<dimension\b[^>]*\/>/, '');
  zip.file(target.path, xml);

  // Formulas must be recalculated when the file opens, and a stale calculation chain makes Excel offer a repair.
  let wb = await zip.file('xl/workbook.xml')!.async('string');
  wb = /<calcPr\b[^>]*\/>/.test(wb) ? wb.replace(/<calcPr\b([^>]*?)\/>/, (_m, a) => `<calcPr${a.replace(/\sfullCalcOnLoad="[^"]*"/, '')} fullCalcOnLoad="1"/>`) : wb.replace('</workbook>', '<calcPr fullCalcOnLoad="1"/></workbook>');
  zip.file('xl/workbook.xml', wb);
  if (zip.file('xl/calcChain.xml')) {
    zip.remove('xl/calcChain.xml');
    const ct = zip.file('[Content_Types].xml');
    if (ct) zip.file('[Content_Types].xml', (await ct.async('string')).replace(/<Override\b[^>]*calcChain[^>]*\/>/g, ''));
    const rl = zip.file('xl/_rels/workbook.xml.rels');
    if (rl) zip.file('xl/_rels/workbook.xml.rels', (await rl.async('string')).replace(/<Relationship\b[^>]*calcChain[^>]*\/>/g, ''));
  }
  const out = await zip.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
  const summary = [cells.length ? `${cells.length} خلية` : '', appendRows.length ? `${appendRows.length} صف مضاف` : ''].filter(Boolean).join(' و');
  return { bytes: out, summary, sheets: index.map(s => s.name).join('، ') };
}

/* ---------------------------- PowerPoint ---------------------------- */
const SLIDE_PART = /^ppt\/slides\/slide[0-9]+\.xml$/;
const A_PARA = /<a:p(?:\s[^>]*)?>[\s\S]*?<\/a:p>/g;
const A_TEXT = /(<a:t(?:\s[^>]*)?>)([\s\S]*?)(<\/a:t>)/g;
const aParaText = (p: string) => [...p.matchAll(A_TEXT)].map(m => xmlDecode(m[2])).join('');

function slideParts(zip: JSZip): string[] {
  const order = (path: string) => Number((path.match(/([0-9]+)\.xml$/) || [])[1] || 0);
  return Object.keys(zip.files).filter(path => SLIDE_PART.test(path)).sort((a, b) => order(a) - order(b));
}

export async function readPptx(bytes: Uint8Array): Promise<{ slides: Array<{ index: number; lines: string[] }> }> {
  const zip = await open(bytes, 'pptx');
  const parts = slideParts(zip);
  const slides: Array<{ index: number; lines: string[] }> = [];
  for (let i = 0; i < parts.length; i += 1) {
    const xml = await zip.file(parts[i])!.async('string');
    slides.push({ index: i + 1, lines: (xml.match(A_PARA) || []).map(aParaText).filter(t => t.trim()) });
  }
  return { slides };
}

export interface PptxEdit { replacements?: Array<{ find: string; replace: string }> }

/**
 * Text replacements inside the slides, as OOXML surgery: only the runs that carry the text change, so layout,
 * theme, images, notes and animations stay exactly as they were. A find that matches nothing throws instead of
 * returning an unchanged deck that looks like success, and the produced bytes are read back before they are returned.
 */
export async function editPptx(bytes: Uint8Array, edit: PptxEdit): Promise<{ bytes: Uint8Array; summary: string; slides: number; preview: string }> {
  const zip = await open(bytes, 'pptx');
  const replacements = (edit.replacements || []).filter(r => r && typeof r.find === 'string' && r.find.length > 0 && typeof r.replace === 'string');
  if (!replacements.length) throw new OfficeEditError('ما فيش تعديل مطلوب: حدد النص اللي يتبدّل والنص الجديد.');
  const parts = slideParts(zip);
  if (!parts.length) throw new OfficeEditError('ما لقيتش شرائح في الملف ده، فمش قادر أعدّل نص.');

  const counts = replacements.map(() => 0);
  const touched = new Set<string>();
  for (const path of parts) {
    const xml = await zip.file(path)!.async('string');
    const next = xml.replace(A_PARA, (para) => {
      let out = para;
      replacements.forEach((r, i) => {
        // 1) The text sits inside one run: replace it there and keep that run's formatting.
        let hit = 0;
        out = out.replace(A_TEXT, (all, open_, text, close) => {
          const plain = xmlDecode(text);
          if (!plain.includes(r.find)) return all;
          hit += plain.split(r.find).length - 1;
          return `${open_}${xmlEncode(plain.split(r.find).join(r.replace))}${close}`;
        });
        // 2) The text spans several runs: put the new paragraph text in the first run and empty the others.
        if (!hit) {
          const full = aParaText(out);
          if (full.includes(r.find)) {
            hit = full.split(r.find).length - 1;
            const replaced = xmlEncode(full.split(r.find).join(r.replace));
            let first = true;
            out = out.replace(A_TEXT, (_all, open_, _text, close) => {
              if (first) { first = false; return `${open_}${replaced}${close}`; }
              return `${open_}${close}`;
            });
          }
        }
        counts[i] += hit;
      });
      if (out !== para) touched.add(path);
      return out;
    });
    if (next !== xml) zip.file(path, next);
  }
  const missing = replacements.filter((_, i) => counts[i] === 0).map(r => `«${r.find.slice(0, 60)}»`);
  if (missing.length) {
    throw new OfficeEditError(`ما لقيتش النص ده في الشرائح: ${missing.join('، ')}. ما اتعملش أي تعديل. راجع النص بالحرف (read_file) وحاول تاني.`);
  }

  const out = await zip.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
  // Read the produced deck back: the new text has to be in it, and the slide count has to be unchanged.
  const check = await readPptx(out);
  if (check.slides.length !== parts.length) throw new OfficeEditError('عدد الشرائح اتغيّر بعد التعديل، فما اتعملش أي ملف.');
  const allText = check.slides.map(slide => slide.lines.join(' ')).join(' ');
  const absent = replacements.filter(r => !allText.includes(r.replace));
  if (absent.length) {
    throw new OfficeEditError(`التعديل مش ظاهر في الملف الناتج: ${absent.map(r => `«${r.replace.slice(0, 60)}»`).join('، ')}. ما اتعملش أي ملف.`);
  }
  const total = counts.reduce((a, b) => a + b, 0);
  return {
    bytes: out,
    summary: `${total} استبدال في ${touched.size} شريحة`,
    slides: check.slides.length,
    preview: check.slides.slice(0, 4).map(slide => `شريحة ${slide.index}: ${slide.lines.slice(0, 2).join(' / ')}`).join(' | ').slice(0, 400),
  };
}
