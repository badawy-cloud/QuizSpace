/**
 * The figure printed inside a question, attached to that question.
 *
 * A picture question extracted without its picture is not the paper's question: "What is the name
 * of the apparatus shown in the figure?" with no figure cannot be answered. The text layer never
 * carried the image, so the rows came back bare. This reads the page the way it is laid out -
 * question stems and painted images both know where they sit - and gives each image to the
 * question whose block it falls in: the last stem that started above it, before the next stem.
 * The image bytes come from the file's own XObject, re-encoded as PNG; nothing is invented and
 * no model is asked which question a figure belongs to.
 */
import { getDocument, OPS } from 'unpdf/pdfjs';
import { buildPdfTextLines } from '../pdfTextLines';

export interface PdfFigure {
  /** The number the paper printed on the question this figure sits inside. */
  paperNumber: number;
  page: number;
  /** PNG bytes, ready to store. */
  png: Uint8Array;
  width: number;
  height: number;
}

interface PlacedImage {
  page: number;
  /** Centre of the painted rect, in PDF points (origin bottom-left). */
  centreY: number;
  area: number;
  name: string;
}

interface QuestionStart {
  page: number;
  y: number;
  paperNumber: number;
}

const ARABIC_DIGITS = '٠١٢٣٤٥٦٧٨٩';
function toWesternDigits(text: string): string {
  return text.replace(/[٠-٩]/g, digit => String(ARABIC_DIGITS.indexOf(digit)));
}

/**
 * A line that opens a numbered question: "1. ...", "١٢) ...", "Q3: ...", "(4) ...".
 * The stem must carry words, so an answer-key row ("1 D 12 C") or a lone number never opens one.
 */
export function questionStartNumber(line: string): number | null {
  const text = toWesternDigits(String(line || '')).trim();
  const match = text.match(/^(?:q(?:uestion)?\s*)?\(?\s*(\d{1,3})\s*[.)\]:\-]\s*(\S.*)$/iu)
    || text.match(/^السؤال\s*(?:رقم\s*)?(\d{1,3})\s*[:.)\-]?\s*(\S.*)$/u);
  if (!match) return null;
  const rest = match[2].trim();
  // A key row or a contents row is numbers and single letters; a stem is words.
  if (rest.length < 8 || !/[A-Za-z\u0600-\u06FF]{3,}/u.test(rest)) return null;
  if (/^(?:[A-Da-dأ-د]\s+){2,}/u.test(rest)) return null;
  const number = Number(match[1]);
  return Number.isInteger(number) && number > 0 ? number : null;
}

/**
 * Keep only the starts that form the paper's own sequence. Numbered options ("1. ... 2. ...")
 * inside a question would otherwise steal its figure; a real next question is the previous
 * number plus one, or a section restarting at 1.
 */
export function sequenceStarts(candidates: QuestionStart[]): QuestionStart[] {
  const starts: QuestionStart[] = [];
  for (const candidate of candidates) {
    const previous = starts.at(-1);
    if (!previous) {
      starts.push(candidate);
      continue;
    }
    if (candidate.paperNumber === previous.paperNumber + 1) starts.push(candidate);
    else if (candidate.paperNumber === 1 && previous.paperNumber > 1) starts.push(candidate);
    // A paper whose first printed question is not 1 (a partial bank) still sequences from there.
    else if (starts.length === 1 && candidate.paperNumber > previous.paperNumber) starts.push(candidate);
  }
  return starts;
}

/** Which question an image belongs to: the last stem started above it in reading order. */
export function figureOwner(starts: QuestionStart[], image: { page: number; centreY: number }): number | null {
  let owner: number | null = null;
  for (const start of starts) {
    if (start.page < image.page || (start.page === image.page && start.y >= image.centreY)) {
      owner = start.paperNumber;
    } else {
      break;
    }
  }
  return owner;
}

type Matrix = [number, number, number, number, number, number];
function multiply(m: Matrix, n: Matrix): Matrix {
  return [
    m[0] * n[0] + m[1] * n[2],
    m[0] * n[1] + m[1] * n[3],
    m[2] * n[0] + m[3] * n[2],
    m[2] * n[1] + m[3] * n[3],
    m[4] * n[0] + m[5] * n[2] + n[4],
    m[4] * n[1] + m[5] * n[3] + n[5],
  ];
}

/** Painted image rects on one page, from the operator list's own transforms. */
export function placedImages(fnArray: number[], argsArray: unknown[][], ops: Record<string, number>): Array<{ name: string; x: number; y: number; width: number; height: number }> {
  const paint = new Set([
    ops.paintImageXObject, ops.paintJpegXObject, ops.paintInlineImageXObject,
    ops.paintImageXObjectRepeat, ops.paintImageMaskXObject,
  ].filter((value): value is number => typeof value === 'number'));
  const images: Array<{ name: string; x: number; y: number; width: number; height: number }> = [];
  let ctm: Matrix = [1, 0, 0, 1, 0, 0];
  const stack: Matrix[] = [];
  for (let index = 0; index < fnArray.length; index += 1) {
    const fn = fnArray[index];
    const args = argsArray[index] as unknown[];
    if (fn === ops.save) stack.push(ctm);
    else if (fn === ops.restore) ctm = stack.pop() || [1, 0, 0, 1, 0, 0];
    else if (fn === ops.transform && Array.isArray(args) && args.length >= 6) {
      ctm = multiply(args.slice(0, 6).map(Number) as Matrix, ctm);
    } else if (paint.has(fn) && typeof args?.[0] === 'string') {
      // The image is painted into the unit square under the CTM.
      const corners = [[0, 0], [1, 0], [0, 1], [1, 1]].map(([x, y]) => [
        ctm[0] * x + ctm[2] * y + ctm[4],
        ctm[1] * x + ctm[3] * y + ctm[5],
      ]);
      const xs = corners.map(corner => corner[0]);
      const ys = corners.map(corner => corner[1]);
      images.push({
        name: args[0],
        x: Math.min(...xs),
        y: Math.min(...ys),
        width: Math.max(...xs) - Math.min(...xs),
        height: Math.max(...ys) - Math.min(...ys),
      });
    }
  }
  return images;
}

const CRC_TABLE = (() => {
  const table = new Int32Array(256);
  for (let n = 0; n < 256; n += 1) {
    let c = n;
    for (let k = 0; k < 8; k += 1) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    table[n] = c;
  }
  return table;
})();

function crc32(bytes: Uint8Array): number {
  let crc = 0xffffffff;
  for (let index = 0; index < bytes.length; index += 1) {
    crc = CRC_TABLE[(crc ^ bytes[index]) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function pngChunk(type: string, data: Uint8Array): Uint8Array {
  const chunk = new Uint8Array(12 + data.length);
  const view = new DataView(chunk.buffer);
  view.setUint32(0, data.length);
  for (let index = 0; index < 4; index += 1) chunk[4 + index] = type.charCodeAt(index);
  chunk.set(data, 8);
  view.setUint32(8 + data.length, crc32(chunk.subarray(4, 8 + data.length)));
  return chunk;
}

async function deflate(bytes: Uint8Array): Promise<Uint8Array> {
  const stream = new CompressionStream('deflate');
  const writer = stream.writable.getWriter();
  void writer.write(bytes as BufferSource);
  void writer.close();
  const chunks: Uint8Array[] = [];
  const reader = stream.readable.getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    if (value) chunks.push(value);
  }
  const out = new Uint8Array(chunks.reduce((sum, chunk) => sum + chunk.length, 0));
  let at = 0;
  for (const chunk of chunks) { out.set(chunk, at); at += chunk.length; }
  return out;
}

/**
 * Encode decoded pixels as PNG. pdf.js hands back 1bpp grey, 24bpp RGB or 32bpp RGBA;
 * everything becomes RGB (alpha flattened on white, as the paper printed it), downscaled so a
 * 1300px scan does not become a multi-megabyte question image.
 */
export async function encodePng(
  width: number,
  height: number,
  data: Uint8ClampedArray | Uint8Array,
  kind: number,
  maxWidth = 900,
): Promise<{ png: Uint8Array; width: number; height: number } | null> {
  if (!width || !height || !data?.length) return null;
  const scale = Math.min(1, maxWidth / width);
  const outWidth = Math.max(1, Math.round(width * scale));
  const outHeight = Math.max(1, Math.round(height * scale));
  const rowBytes = 1 + outWidth * 3;
  const raw = new Uint8Array(rowBytes * outHeight);
  const pixel = (x: number, y: number): [number, number, number] => {
    if (kind === 3) { // RGBA
      const at = (y * width + x) * 4;
      const alpha = data[at + 3] / 255;
      return [
        Math.round(data[at] * alpha + 255 * (1 - alpha)),
        Math.round(data[at + 1] * alpha + 255 * (1 - alpha)),
        Math.round(data[at + 2] * alpha + 255 * (1 - alpha)),
      ];
    }
    if (kind === 2) { // RGB
      const at = (y * width + x) * 3;
      return [data[at], data[at + 1], data[at + 2]];
    }
    // 1bpp grey, packed MSB first.
    const byte = data[y * Math.ceil(width / 8) + (x >> 3)] ?? 0;
    const value = (byte >> (7 - (x & 7))) & 1 ? 255 : 0;
    return [value, value, value];
  };
  for (let y = 0; y < outHeight; y += 1) {
    const sourceY = Math.min(height - 1, Math.floor(y / scale));
    let at = y * rowBytes + 1;
    for (let x = 0; x < outWidth; x += 1) {
      const sourceX = Math.min(width - 1, Math.floor(x / scale));
      const [r, g, b] = pixel(sourceX, sourceY);
      raw[at] = r; raw[at + 1] = g; raw[at + 2] = b;
      at += 3;
    }
  }
  const header = new Uint8Array(13);
  const view = new DataView(header.buffer);
  view.setUint32(0, outWidth);
  view.setUint32(4, outHeight);
  header[8] = 8; // bit depth
  header[9] = 2; // colour type RGB
  const signature = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]);
  const parts = [signature, pngChunk('IHDR', header), pngChunk('IDAT', await deflate(raw)), pngChunk('IEND', new Uint8Array(0))];
  const png = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0));
  let at = 0;
  for (const part of parts) { png.set(part, at); at += part.length; }
  return { png, width: outWidth, height: outHeight };
}

/**
 * Every figure in the file with the question it belongs to. Fail-soft: a file whose images
 * cannot be read returns what it could, never an error that costs the extraction itself.
 */
export async function extractPdfFigures(data: Uint8Array): Promise<PdfFigure[]> {
  const figures: PdfFigure[] = [];
  try {
    const pdf = await getDocument({ data: data.slice(), useWorkerFetch: false }).promise;
    const candidates: QuestionStart[] = [];
    const placed: PlacedImage[] = [];
    const pageObjects: Array<{ objs: { get: (name: string) => unknown } }> = [];
    for (let n = 1; n <= pdf.numPages; n += 1) {
      const page = await pdf.getPage(n);
      pageObjects.push(page as never);
      const viewport = page.getViewport({ scale: 1 });
      const opList = await page.getOperatorList();
      for (const image of placedImages(opList.fnArray as number[], opList.argsArray as unknown[][], OPS as unknown as Record<string, number>)) {
        // A logo or an icon is not a question figure.
        if (image.width < 60 || image.height < 40) continue;
        if (image.width * image.height < viewport.width * viewport.height * 0.01) continue;
        placed.push({ page: n, centreY: image.y + image.height / 2, area: image.width * image.height, name: image.name });
      }
      const content = await page.getTextContent();
      for (const line of buildPdfTextLines(content.items as never[])) {
        const paperNumber = questionStartNumber(line.text);
        if (paperNumber != null && typeof line.y === 'number') {
          candidates.push({ page: n, y: line.y, paperNumber });
        }
      }
    }
    if (!placed.length) return [];
    const starts = sequenceStarts(candidates);
    if (!starts.length) return [];
    // One figure per question: the largest image inside its block.
    const best = new Map<number, PlacedImage>();
    for (const image of placed) {
      const owner = figureOwner(starts, image);
      if (owner == null) continue;
      const current = best.get(owner);
      if (!current || image.area > current.area) best.set(owner, image);
    }
    for (const [paperNumber, image] of [...best.entries()].sort((a, b) => a[0] - b[0])) {
      try {
        const object = pageObjects[image.page - 1].objs.get(image.name) as
          { width?: number; height?: number; data?: Uint8ClampedArray; kind?: number } | null;
        if (!object?.width || !object?.height || !object?.data) continue;
        const encoded = await encodePng(object.width, object.height, object.data, object.kind ?? 2);
        if (encoded) figures.push({ paperNumber, page: image.page, ...encoded });
      } catch {
        // One unreadable figure never costs the rest.
      }
    }
  } catch (error) {
    console.warn('PDF figure extraction skipped:', error);
  }
  return figures;
}

export interface FigureUploadEnv {
  SUPABASE_URL: string;
  SUPABASE_SERVICE_ROLE_KEY?: string;
}

function base64FromBytes(bytes: Uint8Array): string {
  let binary = '';
  for (let index = 0; index < bytes.length; index += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(index, index + 0x8000));
  }
  return btoa(binary);
}

/**
 * Store one figure where question images live and return its public URL. The path follows the
 * web editor's own shape (<user>/questions/<asset>.png) so a figure the extractor attached and
 * one the maker uploaded by hand are the same kind of object. Null when storage refuses; the
 * caller then falls back to an inline data URL the editor persists on save.
 */
export async function uploadFigure(
  env: FigureUploadEnv,
  userId: string,
  jobId: string,
  figure: PdfFigure,
): Promise<string | null> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL) return null;
  const safeUser = userId.replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 80);
  const safeJob = jobId.replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 60);
  if (!safeUser || !safeJob) return null;
  const path = `${safeUser}/questions/extract-${safeJob}-q${figure.paperNumber}.png`;
  try {
    const response = await fetch(
      `${env.SUPABASE_URL.replace(/\/$/, '')}/storage/v1/object/quiz-question-media/${path.split('/').map(encodeURIComponent).join('/')}`,
      {
        method: 'POST',
        headers: {
          apikey: key,
          Authorization: `Bearer ${key}`,
          'Content-Type': 'image/png',
          'x-upsert': 'true',
          'cache-control': '31536000',
        },
        body: figure.png as BodyInit,
      },
    );
    if (!response.ok) return null;
    return `${env.SUPABASE_URL.replace(/\/$/, '')}/storage/v1/object/public/quiz-question-media/${path}`;
  } catch {
    return null;
  }
}

/**
 * Give every extracted row the figure printed inside it. Rows are matched by the paper's own
 * number (paperNumber where the extractor kept it, else the row number); a paper that restarts
 * numbering per section matches figures to same-numbered rows in order. A row that already
 * carries an image keeps it.
 */
export async function attachPdfFigures(
  questions: any[],
  source: Uint8Array,
  env: FigureUploadEnv,
  userId: string,
  jobId: string,
): Promise<{ questions: any[]; attached: number }> {
  const figures = await extractPdfFigures(source);
  if (!figures.length || !questions.length) return { questions, attached: 0 };
  const rowsByNumber = new Map<number, any[]>();
  questions.forEach((question, index) => {
    const number = Number(question?.paperNumber) > 0 ? Number(question.paperNumber)
      : Number(question?.number) > 0 ? Number(question.number)
        : index + 1;
    const rows = rowsByNumber.get(number) || [];
    rows.push(question);
    rowsByNumber.set(number, rows);
  });
  const usedByNumber = new Map<number, number>();
  let attached = 0;
  for (const figure of figures) {
    const rows = rowsByNumber.get(figure.paperNumber);
    if (!rows?.length) continue;
    const at = usedByNumber.get(figure.paperNumber) || 0;
    const row = rows[Math.min(at, rows.length - 1)];
    usedByNumber.set(figure.paperNumber, at + 1);
    if (!row || (typeof row.imageUrl === 'string' && row.imageUrl.trim())) continue;
    row.imageUrl = (await uploadFigure(env, userId, jobId, figure))
      || `data:image/png;base64,${base64FromBytes(figure.png)}`;
    attached += 1;
  }
  return { questions, attached };
}
