/**
 * A Word document as lines that know whether the file set them in a heavier face.
 *
 * A solved paper that arrives as .docx carries its answer mark as formatting: the correct option is the
 * bold one, and `mammoth.extractRawText` throws that away, so the row came back with no answer at all.
 * The HTML mammoth produces keeps `<strong>`, and this module reads the paragraphs from it, splitting a
 * line that carries several options inline ("(a) Luteolysis  (b) Ovulation ...") into one line per
 * option so each option keeps its own weight.
 */
import mammoth from 'mammoth';

export interface FormattedLine {
  text: string;
  bold: boolean;
}

const ENTITIES: Record<string, string> = {
  amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', '#39': "'",
};

export function decodeEntities(value: string): string {
  return value.replace(/&(#x?[0-9a-fA-F]+|[a-zA-Z]+);/g, (whole, name: string) => {
    if (ENTITIES[name]) return ENTITIES[name];
    if (name.startsWith('#x') || name.startsWith('#X')) {
      const code = Number.parseInt(name.slice(2), 16);
      return Number.isFinite(code) ? String.fromCodePoint(code) : whole;
    }
    if (name.startsWith('#')) {
      const code = Number.parseInt(name.slice(1), 10);
      return Number.isFinite(code) ? String.fromCodePoint(code) : whole;
    }
    return whole;
  });
}

/** One paragraph's text, with a per-character mask of which characters the file set in a heavier face. */
interface Paragraph {
  text: string;
  boldMask: boolean[];
}

const BOLD_OPEN = /<(strong|b)(\s[^>]*)?>/gi;
const BOLD_CLOSE = /<\/(strong|b)>/gi;

/** Read a paragraph's HTML into text plus a bold mask. Nested tags other than strong/b are dropped. */
export function readParagraph(html: string): Paragraph {
  let text = '';
  const boldMask: boolean[] = [];
  let boldDepth = 0;
  let index = 0;
  const tag = /<[^>]+>/g;
  let match: RegExpExecArray | null;
  const push = (chunk: string, bold: boolean) => {
    for (const character of chunk) {
      text += character;
      boldMask.push(bold);
    }
  };
  while ((match = tag.exec(html))) {
    push(decodeEntities(html.slice(index, match.index)), boldDepth > 0);
    const name = match[0].toLowerCase();
    if (/^<(strong|b)(\s|>)/.test(name)) boldDepth += 1;
    else if (/^<\/(strong|b)>/.test(name)) boldDepth = Math.max(0, boldDepth - 1);
    else if (/^<(br|br\/)\s*\/?>$/.test(name)) push('\n', false);
    index = match.index + match[0].length;
  }
  push(decodeEntities(html.slice(index)), boldDepth > 0);
  return { text, boldMask };
}

/** An option label at a word boundary: "(a)", "a)", "أ)" and the numbered "1)" form. */
const OPTION_LABEL = /(?:^|\s)([\(\[]?)([a-dA-D]|[أ-ي]|[1-6])\s*([\)\.\-:])\s+/gu;

/**
 * Where the options on a line start.
 *
 * A paper that puts its four options on one line gives them as a run of labels; one label is a sentence
 * ("(a) ..." quoted inside a stem) and must not split the line. Two or more in order is a run.
 */
export function inlineOptionStarts(text: string): number[] {
  const starts: number[] = [];
  OPTION_LABEL.lastIndex = 0;
  let match: RegExpExecArray | null;
  while ((match = OPTION_LABEL.exec(text))) {
    const at = match.index + (match[1] ? 0 : 1);
    const before = text.slice(0, match.index);
    // A digit label ("1)") is only an option when an option run has already started: question numbers
    // and numbered lists look exactly the same at the start of a line.
    if (/\d/.test(match[2]) && starts.length === 0) continue;
    starts.push(at);
    if (before.length > 4000) break;
  }
  return starts.length >= 2 ? starts : [];
}

function pieceBold(paragraph: Paragraph, from: number, to: number): boolean {
  let bold = 0;
  let total = 0;
  for (let i = from; i < to; i += 1) {
    const character = paragraph.text[i];
    if (!character || /\s/.test(character)) continue;
    total += 1;
    if (paragraph.boldMask[i]) bold += 1;
  }
  return total > 0 && bold * 2 > total;
}

/**
 * A paragraph as one line, or one line per option when the options sit inline.
 *
 * The split is what makes the mark readable: a line holding four options, one of them bold, is not a
 * bold line, and a reader that only knows "is this line bold" has to throw the mark away.
 */
export function linesFromParagraph(paragraph: Paragraph): FormattedLine[] {
  const text = paragraph.text.replace(/\s+$/g, '');
  if (!text.trim()) return [];
  const starts = inlineOptionStarts(text);
  if (!starts.length) {
    return [{ text: text.replace(/\s+/g, ' ').trim(), bold: pieceBold(paragraph, 0, text.length) }];
  }
  const lines: FormattedLine[] = [];
  const head = text.slice(0, starts[0]).trim();
  if (head) lines.push({ text: head.replace(/\s+/g, ' ').trim(), bold: pieceBold(paragraph, 0, starts[0]) });
  starts.forEach((start, index) => {
    const end = index + 1 < starts.length ? starts[index + 1] : text.length;
    const piece = text.slice(start, end).replace(/\s+/g, ' ').trim();
    if (!piece) return;
    lines.push({ text: piece, bold: pieceBold(paragraph, start, end) });
  });
  return lines;
}

/** Every paragraph of a docx, in order, as lines that carry the file's own weight. */
export function linesFromDocxHtml(html: string): FormattedLine[] {
  const lines: FormattedLine[] = [];
  for (const block of html.split(/<\/p\s*>/i)) {
    const cleaned = block.replace(/^[\s\S]*?<p(\s[^>]*)?>/i, '');
    if (!cleaned.trim()) continue;
    lines.push(...linesFromParagraph(readParagraph(cleaned)));
  }
  return lines;
}

export async function readDocxLines(arrayBuffer: ArrayBuffer): Promise<FormattedLine[]> {
  const result = await mammoth.convertToHtml({ arrayBuffer });
  return linesFromDocxHtml(result.value);
}
