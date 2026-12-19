/**
 * PDF page work for Cosmo: extract pages, merge with the user's own earlier file, and fill form fields.
 *
 * Every function returns a NEW document and never touches the original. The numbers and names the model sends are
 * checked against the real document (its page count, its real field names) and refused by name, so a wrong range can
 * never quietly produce a PDF with pages missing or a form that looks filled and is not.
 */
import {
  PDFArray,
  PDFCheckBox,
  PDFDocument,
  PDFDropdown,
  PDFName,
  PDFOptionList,
  PDFRadioGroup,
  PDFRawStream,
  PDFTextField,
  StandardFonts,
} from 'pdf-lib';

export class PdfOpError extends Error {}

/** The same ceiling as the attachment cap, so a file we hand back fits the same limit the upload does. */
export const COSMO_PDF_MAX_BYTES = 10 * 1024 * 1024;
export const COSMO_PDF_MAX_PAGES = 500;

export const COSMO_PDF_SIZE_REFUSAL = `الملف الناتج أكبر من الحد المسموح (${Math.round(COSMO_PDF_MAX_BYTES / (1024 * 1024))} ميجابايت). قلّل عدد الصفحات أو ادمج ملفات أصغر.`;

/** A PDF attachment, judged by its name or its type. */
export function isPdfFile(name: string, mimeType: string): boolean {
  return /\.pdf$/i.test(name || '') || /application\/pdf/i.test(mimeType || '');
}

/** Arabic-Indic and Eastern Arabic-Indic digits are what an Arabic keyboard produces; the maths below needs 0-9. */
export function normalizeDigits(value: string): string {
  return String(value ?? '')
    .replace(/[\u0660-\u0669]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[\u06f0-\u06f9]/g, (d) => String(d.charCodeAt(0) - 0x06f0));
}

const RANGE_TOKEN = /^(\d+)(?:\s*(?:-|–|—|to|إلى|الي|لحد)\s*(\d+))?$/i;

/**
 * "1-3, 7" (also "١-٣، ٧", "2 و 5", "3 5") into 1-based page numbers, in the order written.
 *
 * Two decisions worth keeping: a range is inclusive on both ends, and a page or a range end past the last page is
 * refused BY NUMBER with the real page count, never silently dropped. A student who asks for pages 2-9 of an 8-page
 * file must be told page 9 does not exist, not handed a 7-page file that looks right.
 */
export function parsePageRanges(input: string, pageCount: number): number[] {
  const text = normalizeDigits(input).replace(/(\d)\s*و\s*(\d)/g, '$1,$2').trim();
  if (!text) throw new PdfOpError('حدد الصفحات المطلوبة، مثال: 2-5 أو 3،7.');
  const tokens = text.split(/[,،;؛\n]+|\s+/).map((t) => t.trim()).filter(Boolean);
  if (!tokens.length) throw new PdfOpError('حدد الصفحات المطلوبة، مثال: 2-5 أو 3،7.');
  const pages: number[] = [];
  const seen = new Set<number>();
  for (const token of tokens) {
    const match = RANGE_TOKEN.exec(token);
    if (!match) throw new PdfOpError(`مش فاهم نطاق الصفحات «${token}». اكتبه بالشكل 2-5 أو 3.`);
    const from = Number(match[1]);
    const to = match[2] ? Number(match[2]) : from;
    if (!Number.isFinite(from) || !Number.isFinite(to)) throw new PdfOpError(`مش فاهم نطاق الصفحات «${token}».`);
    if (from < 1 || to < 1) throw new PdfOpError(`الصفحة ${from < 1 ? from : to} مش موجودة: الترقيم يبدأ من 1.`);
    if (from > pageCount || to > pageCount) {
      const past = Math.max(from, to);
      throw new PdfOpError(`الصفحة ${past} مش موجودة في الملف، عدد صفحاته ${pageCount}. ما اتعملش أي ملف.`);
    }
    if (to < from) throw new PdfOpError(`النطاق ${from}-${to} مقلوب: البداية بعد النهاية.`);
    for (let page = from; page <= to; page += 1) {
      if (seen.has(page)) continue;
      seen.add(page);
      pages.push(page);
    }
  }
  if (!pages.length) throw new PdfOpError('حدد الصفحات المطلوبة، مثال: 2-5 أو 3،7.');
  if (pages.length > COSMO_PDF_MAX_PAGES) throw new PdfOpError(`أقصى عدد صفحات في الملف الناتج ${COSMO_PDF_MAX_PAGES} صفحة.`);
  return pages;
}

/** Compresses a page list back into the shortest written form, for the reply: [1,2,3,7] -> "1-3، 7". */
export function describePages(pages: number[]): string {
  const parts: string[] = [];
  let start = pages[0];
  let prev = pages[0];
  for (let i = 1; i <= pages.length; i += 1) {
    const page = pages[i];
    if (page === prev + 1) { prev = page; continue; }
    if (start !== undefined) parts.push(start === prev ? `${start}` : `${start}-${prev}`);
    start = page;
    prev = page;
  }
  return parts.join('، ');
}

async function loadPdf(bytes: Uint8Array): Promise<PDFDocument> {
  try {
    return await PDFDocument.load(bytes, { updateMetadata: false });
  } catch (error) {
    const err = error as { name?: string; message?: string };
    if (error instanceof PdfOpError) throw error;
    if (err?.name === 'EncryptedPDFError' || /encrypt/i.test(err?.message ?? '')) {
      throw new PdfOpError('الملف محمي بكلمة سر، ومش قادر أفتحه. شيل الحماية وارفعه تاني.');
    }
    throw new PdfOpError('ما قدرتش أفتح ملف الـPDF. لو الملف تالف أو مش PDF حقيقي، ارفعه تاني.');
  }
}

export interface PdfFormField { name: string; type: string; value: string; options?: string[] }
export interface PdfInfo { pages: number; fields: PdfFormField[] }

function optionsOf(field: { getOptions: () => string[] }): string[] | undefined {
  try { return field.getOptions(); } catch { return undefined; }
}

function fieldValue(field: unknown): string {
  if (field instanceof PDFTextField) return field.getText() ?? '';
  if (field instanceof PDFCheckBox) return field.isChecked() ? 'نعم' : 'لا';
  if (field instanceof PDFDropdown || field instanceof PDFOptionList) return field.getSelected()[0] ?? '';
  if (field instanceof PDFRadioGroup) return field.getSelected() ?? '';
  return '';
}

function readFields(doc: PDFDocument): PdfFormField[] {
  let fields: unknown[] = [];
  try { fields = doc.getForm().getFields(); } catch { return []; }
  return fields.map((raw) => {
    const field = raw as { getName: () => string };
    const name = field.getName();
    if (raw instanceof PDFTextField) return { name, type: 'text', value: fieldValue(raw) };
    if (raw instanceof PDFCheckBox) return { name, type: 'checkbox', value: fieldValue(raw) };
    if (raw instanceof PDFDropdown) return { name, type: 'dropdown', value: fieldValue(raw), options: optionsOf(raw) };
    if (raw instanceof PDFOptionList) return { name, type: 'list', value: fieldValue(raw), options: optionsOf(raw) };
    if (raw instanceof PDFRadioGroup) return { name, type: 'radio', value: fieldValue(raw), options: optionsOf(raw) };
    return { name, type: 'unknown', value: '' };
  });
}

/** Page count and the real form fields, so the model can name pages and fields it has actually seen. */
export async function pdfInfo(bytes: Uint8Array): Promise<PdfInfo> {
  const doc = await loadPdf(bytes);
  return { pages: doc.getPageCount(), fields: readFields(doc) };
}

export async function extractPdfPages(bytes: Uint8Array, pages: number[]): Promise<Uint8Array> {
  const source = await loadPdf(bytes);
  const out = await PDFDocument.create();
  const copied = await out.copyPages(source, pages.map((page) => page - 1));
  copied.forEach((page) => out.addPage(page));
  if (!out.getPageCount()) throw new PdfOpError('الملف الناتج طلع فاضي من غير صفحات. ما اتعملش أي ملف.');
  return await out.save();
}

/** Documents in the order given: the first one's pages come first. */
export async function mergePdfDocs(docs: Uint8Array[]): Promise<Uint8Array> {
  const out = await PDFDocument.create();
  for (const bytes of docs) {
    const source = await loadPdf(bytes);
    const copied = await out.copyPages(source, source.getPageIndices());
    copied.forEach((page) => out.addPage(page));
  }
  if (!out.getPageCount()) throw new PdfOpError('الملف الناتج طلع فاضي من غير صفحات. ما اتعملش أي ملف.');
  return await out.save();
}

// A tick is what a filled box means, so only a clear no leaves it empty: a model that answers «موافق» or «agreed»
// must set the box, and one that answers «لا» must clear it.
const FALSY = /^(0|false|no|off|none|لا|مش موافق|غير موافق|بدون|من غير)$/i;

function matchOption(options: string[], value: string): string | null {
  const wanted = value.trim();
  if (!wanted) return null;
  return options.find((option) => option === wanted)
    ?? options.find((option) => option.trim().toLowerCase() === wanted.toLowerCase())
    ?? null;
}

export interface FilledField { name: string; value: string }

/**
 * Fills the named fields. A name that is not in the document is refused with the real field list, and so is a value
 * that is not one of a choice field's options: a form that comes back looking filled but with an empty field is the
 * exact failure this refuses to produce.
 */
export async function fillPdfForm(
  bytes: Uint8Array,
  values: Record<string, string>,
  opts: { flatten?: boolean } = {},
): Promise<{ bytes: Uint8Array; filled: FilledField[]; flattened: boolean; drawn: string[]; skipped: string[] }> {
  const doc = await loadPdf(bytes);
  let fields: unknown[];
  try { fields = doc.getForm().getFields(); } catch { throw new PdfOpError('ما قدرتش أقرا حقول النموذج في الملف ده.'); }
  if (!fields.length) {
    throw new PdfOpError('الملف ده مفيش فيه حقول نموذج (فورم) تتعبأ. تعبئة النماذج بتشتغل على ملفات PDF اللي فيها حقول قابلة للكتابة.');
  }
  const names = fields.map((field) => (field as { getName: () => string }).getName());
  const byExact = new Map(fields.map((field) => [(field as { getName: () => string }).getName(), field]));
  const byLower = new Map(names.map((name) => [name.toLowerCase(), byExact.get(name)!]));
  const entries = Object.entries(values ?? {}).filter(([key, value]) => key.trim() && typeof value === 'string');
  if (!entries.length) throw new PdfOpError(`مفيش قيم تتعبأ. الحقول الموجودة في الملف: ${names.join('، ')}.`);

  const filled: FilledField[] = [];
  const unknown: string[] = [];
  for (const [rawName, rawValue] of entries) {
    const field = byExact.get(rawName) ?? byLower.get(rawName.trim().toLowerCase());
    if (!field) { unknown.push(rawName); continue; }
    const name = (field as { getName: () => string }).getName();
    const value = rawValue.trim();
    if (field instanceof PDFTextField) {
      field.setText(value);
    } else if (field instanceof PDFCheckBox) {
      if (FALSY.test(value)) field.uncheck(); else field.check();
    } else if (field instanceof PDFDropdown || field instanceof PDFOptionList) {
      const options = optionsOf(field) ?? [];
      const option = matchOption(options, value);
      if (!option) throw new PdfOpError(`القيمة «${value}» مش من اختيارات الحقل «${name}». الاختيارات: ${options.join('، ') || 'مفيش'}. ما اتعملش أي ملف.`);
      field.select(option);
    } else if (field instanceof PDFRadioGroup) {
      const options = optionsOf(field) ?? [];
      const option = matchOption(options, value);
      if (!option) throw new PdfOpError(`القيمة «${value}» مش من اختيارات الحقل «${name}». الاختيارات: ${options.join('، ') || 'مفيش'}. ما اتعملش أي ملف.`);
      field.select(option);
    } else {
      throw new PdfOpError(`الحقل «${name}» نوعه مش مدعوم للتعبئة.`);
    }
    const stored = fieldValue(field);
    if (!stored && value && !(field instanceof PDFCheckBox)) {
      throw new PdfOpError(`الحقل «${name}» رفض القيمة «${value}» (غالبًا فيه حد أقصى للحروف أو قفل). ما اتعملش أي ملف.`);
    }
    filled.push({ name, value: stored });
  }
  if (unknown.length) {
    throw new PdfOpError(`مفيش حقل بالاسم ${unknown.map((name) => `«${name}»`).join('، ')} في الملف. الحقول الموجودة: ${names.join('، ')}. ما اتعملش أي ملف.`);
  }
  const flattened = opts.flatten === true;
  if (flattened) {
    // pdf-lib draws the widget's own appearance stream when it flattens, and a form filled for the first time still
    // carries the empty stream it was created with. Without redrawing them first the page comes back as blank boxes
    // that say "filled" and hold nothing, which is the failure this whole file exists to refuse.
    try {
      const font = await doc.embedFont(StandardFonts.Helvetica);
      doc.getForm().updateFieldAppearances(font);
    } catch (error) {
      const message = String((error as { message?: string })?.message ?? '');
      if (/cannot encode|WinAnsi/i.test(message)) throw arabicRefusal(filled);
      throw new PdfOpError('ما قدرتش أجهّز النموذج للعرض بعد التعبئة. ما اتعملش أي ملف.');
    }
    // Flattening is a convenience; a document that will not flatten still keeps the values, so it is not a failure.
    try { doc.getForm().flatten(); } catch { /* keep the fields editable */ }
  }
  let saved: Uint8Array;
  try {
    saved = await doc.save();
  } catch (error) {
    // pdf-lib redraws every field with the form's own font. A form whose font is Latin-only cannot hold Arabic, and
    // the honest answer is a refusal that names the fields, not a file whose Arabic came out blank or scrambled.
    const message = String((error as { message?: string })?.message ?? '');
    if (/cannot encode|WinAnsi/i.test(message)) throw arabicRefusal(filled);
    throw new PdfOpError('ما قدرتش أحفظ الملف بعد تعبئة الحقول. ما اتعملش أي ملف.');
  }
  let drawn: string[] = filled.map((field) => field.name);
  let skipped: string[] = [];
  if (flattened) {
    // Read the file we are about to hand over. A flattened form keeps no field to read back, so the check is what the
    // page itself draws: a value that never reached the page refuses the whole file and names its field.
    const missing = await fieldsNotDrawn(saved, filled);
    if (missing.length) {
      throw new PdfOpError(`القيم دي مش ظاهرة على الصفحة بعد التعبئة: ${missing.map((name) => `«${name}»`).join('، ')}. ما اتعملش أي ملف.`);
    }
    // A checkbox draws no text of its own, so the page check cannot see it; it is reported as set but unseen.
    skipped = filled.filter((field) => drawnNeedle(field.value) === null).map((field) => field.name);
    drawn = filled.filter((field) => !skipped.includes(field.name)).map((field) => field.name);
  }
  return { bytes: saved, filled, flattened, drawn, skipped };
}

function arabicRefusal(filled: FilledField[]): PdfOpError {
  const arabic = filled.filter((field) => /[\u0600-\u06ff]/.test(field.value)).map((field) => `«${field.name}»`);
  return new PdfOpError(`خط النموذج نفسه مش بيقبل حروف عربية${arabic.length ? ` في الحقل ${arabic.join('، ')}` : ''}. ما اتعملش أي ملف. جرّب تكتب القيمة بحروف إنجليزية أو أرقام.`);
}

/** FlateDecode is what every content stream we write uses; anything else is returned untouched. */
async function inflateIfNeeded(stream: PDFRawStream): Promise<Uint8Array> {
  const filter = stream.dict.get(PDFName.of('Filter'));
  const name = filter ? String(filter) : '';
  if (!/FlateDecode/i.test(name)) return stream.contents;
  try {
    const pipe = new Blob([stream.contents as unknown as BlobPart]).stream().pipeThrough(new DecompressionStream('deflate'));
    return new Uint8Array(await new Response(pipe).arrayBuffer());
  } catch {
    return stream.contents;
  }
}

/** Every byte the saved document draws, decompressed and read as text, so a check can look for the value. */
async function drawnPageText(doc: PDFDocument): Promise<string> {
  // flatten() draws each widget as a form XObject, so the value lands in a stream the page only points at. Every
  // stream in the document is read instead of walking page resources: a form file is small, and a value that is
  // drawn anywhere in it is drawn.
  let out = '';
  for (const [, object] of doc.context.enumerateIndirectObjects()) {
    if (!(object instanceof PDFRawStream)) continue;
    const bytes = await inflateIfNeeded(object);
    for (let offset = 0; offset < bytes.length; offset += 0x8000) {
      out += String.fromCharCode(...bytes.subarray(offset, offset + 0x8000));
    }
  }
  return out;
}

/**
 * The hex string pdf-lib draws for a standard-font field value, or null when the value is outside the plain ASCII the
 * check can recognise. Only the first line is compared: a multi-line field draws each line as its own string.
 */
function drawnNeedle(value: string): string | null {
  const first = value.split(/\r?\n/)[0].slice(0, 40);
  if (!first) return null;
  const codes: number[] = [];
  for (const char of first) {
    const code = char.codePointAt(0) ?? 0;
    if (code < 0x20 || code > 0x7e) return null;
    codes.push(code);
  }
  return codes.map((code) => code.toString(16).padStart(2, '0')).join('').toUpperCase();
}

/** Which filled fields never reached the page: the read-back that a flattened form cannot answer any other way. */
export async function fieldsNotDrawn(bytes: Uint8Array, filled: FilledField[]): Promise<string[]> {
  const text = await drawnPageText(await loadPdf(bytes));
  const missing: string[] = [];
  for (const field of filled) {
    const needle = drawnNeedle(field.value);
    // A checkbox draws no text of its own, and a value outside ASCII cannot be recognised by this check.
    if (!needle) continue;
    if (!text.includes(needle)) missing.push(field.name);
  }
  return missing;
}

/** Reads the saved document back: every field must hold the value we set, or the fill is not reported as done. */
export async function verifyFilled(bytes: Uint8Array, filled: FilledField[]): Promise<{ ok: boolean; problem?: string }> {
  const doc = await loadPdf(bytes);
  const now = new Map(readFields(doc).map((field) => [field.name, field.value]));
  const wrong = filled.filter((field) => (now.get(field.name) ?? '') !== field.value);
  if (wrong.length) {
    return { ok: false, problem: `الحقول دي مكتبتش فيها القيمة: ${wrong.map((field) => `«${field.name}»`).join('، ')}` };
  }
  return { ok: true };
}

export interface PdfReview { ok: boolean; pages: number; emptyPages: number[]; problem?: string }

/** Rough count of what a page actually draws: its content streams, or its annotations when it has any. */
function pageInk(doc: PDFDocument, index: number): number {
  const node = doc.getPage(index).node;
  let total = 0;
  const contents = node.get(PDFName.of('Contents'));
  if (contents) {
    const resolved = doc.context.lookup(contents as never) as unknown;
    const streams: unknown[] = resolved instanceof PDFArray
      ? Array.from({ length: resolved.size() }, (_, i) => resolved.get(i))
      : [contents];
    for (const streamRef of streams) {
      const stream = doc.context.lookup(streamRef as never);
      if (stream instanceof PDFRawStream) total += stream.contents?.length ?? 0;
    }
  }
  // A blank form page can legitimately have no content stream: its fields are annotations.
  if (node.get(PDFName.of('Annots'))) total = Math.max(total, 8);
  return total;
}

/**
 * The same self-review the drawn PDFs get, for documents we did not draw: the page count must be what we asked for and
 * no page may come back empty. A merged or extracted file that lost its pages is caught here, before it is stored.
 */
export async function reviewPdf(bytes: Uint8Array, expectedPages: number): Promise<PdfReview> {
  const doc = await loadPdf(bytes);
  const pages = doc.getPageCount();
  const emptyPages: number[] = [];
  for (let i = 0; i < pages; i += 1) if (pageInk(doc, i) < 8) emptyPages.push(i + 1);
  if (pages !== expectedPages) {
    return { ok: false, pages, emptyPages, problem: `الملف الناتج فيه ${pages} صفحة بدل ${expectedPages}` };
  }
  if (emptyPages.length) {
    return { ok: false, pages, emptyPages, problem: `الصفحة ${emptyPages.join(' و ')} طلعت فاضية من غير أي محتوى` };
  }
  return { ok: true, pages, emptyPages };
}
