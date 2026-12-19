/**
 * Split an uploaded document into ordered sections for a whole-file whiteboard lesson.
 *
 * The lesson used to be built from the first 20k characters of the source, which is six to eight
 * pages of a book: everything after that was silently gone. A whole file is planned section by
 * section instead, so the only real limit is time. This module owns the split, and its one hard
 * rule is that no text is dropped: the sections are consecutive, non-empty, and together they cover
 * the source from its first character to its last.
 */

export interface LessonSection {
  /** 1-based position in the document. */
  index: number;
  /** Heading the section starts under, when the source has one. */
  title?: string;
  text: string;
  /** Character offsets in the normalised source, for tracing a section back to its pages. */
  start: number;
  end: number;
}

export interface SectionOptions {
  /** Target characters per section. A section may run a little over to finish its paragraph. */
  target?: number;
  /** Hard ceiling; a single paragraph longer than this is split at a sentence boundary. */
  max?: number;
}

const DEFAULT_TARGET = 16_000;
const DEFAULT_MAX = 22_000;

/** A line that reads like a heading rather than a sentence. */
function isHeading(line: string): boolean {
  const t = line.trim();
  if (!t || t.length > 90) return false;
  if (/^(?:الفصل|الباب|الوحدة|القسم|الدرس|Chapter|Unit|Section|Part)\b/i.test(t)) return true;
  if (/^#{1,6}\s+/.test(t)) return true;
  if (/^\d+(?:[.)]|\s*[-–—])\s*\S/.test(t)) return true;
  // A short line with no sentence punctuation at all is a title in practice.
  return t.length <= 60 && !/[.!?،؛:]/.test(t) && t.split(/\s+/).length <= 8;
}

/** Split a paragraph that is longer than the ceiling, at a sentence end where one is available. */
function splitLong(paragraph: string, max: number): string[] {
  if (paragraph.length <= max) return [paragraph];
  const out: string[] = [];
  let rest = paragraph;
  while (rest.length > max) {
    const window = rest.slice(0, max);
    const cut = Math.max(
      window.lastIndexOf('. '), window.lastIndexOf('؟ '), window.lastIndexOf('! '),
      window.lastIndexOf('۔ '), window.lastIndexOf('\n'),
    );
    const at = cut > max * 0.4 ? cut + 1 : max;
    out.push(rest.slice(0, at).trim());
    rest = rest.slice(at).trim();
  }
  if (rest) out.push(rest);
  return out;
}

/**
 * Split the document into ordered sections. Paragraph and heading boundaries are preferred; a
 * section only overruns its target to keep a paragraph whole, and only splits inside a paragraph
 * when that paragraph alone is longer than the ceiling.
 */
export function sectionSource(source: string, options: SectionOptions = {}): LessonSection[] {
  const target = options.target ?? DEFAULT_TARGET;
  const max = options.max ?? DEFAULT_MAX;
  const text = source.replace(/\r\n?/g, '\n').replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
  if (!text) return [];

  const paragraphs: { text: string; heading: boolean }[] = [];
  for (const block of text.split(/\n{2,}/)) {
    const trimmed = block.trim();
    if (!trimmed) continue;
    const lines = trimmed.split('\n');
    // A heading at the top of a block is kept with its body, so a section never starts mid-thought.
    if (lines.length > 1 && isHeading(lines[0])) {
      paragraphs.push({ text: lines[0].trim(), heading: true });
      const body = lines.slice(1).join('\n').trim();
      if (body) paragraphs.push({ text: body, heading: false });
      continue;
    }
    for (const piece of splitLong(trimmed, max)) paragraphs.push({ text: piece, heading: isHeading(piece) });
  }

  const sections: LessonSection[] = [];
  let current: string[] = [];
  let currentTitle: string | undefined;
  let length = 0;
  let start = 0;
  let cursor = 0;

  const flush = () => {
    const body = current.join('\n\n').trim();
    if (!body) { current = []; length = 0; return; }
    sections.push({ index: sections.length + 1, title: currentTitle, text: body, start, end: start + body.length });
    current = [];
    length = 0;
    currentTitle = undefined;
  };

  for (const paragraph of paragraphs) {
    if (paragraph.heading) {
      // A heading always opens a section, unless the section is still empty.
      if (current.length) flush();
      currentTitle = paragraph.text;
      start = cursor;
      current.push(paragraph.text);
      length += paragraph.text.length;
      cursor += paragraph.text.length + 2;
      continue;
    }
    if (!current.length) start = cursor;
    if (length >= target && current.length) { flush(); start = cursor; }
    current.push(paragraph.text);
    length += paragraph.text.length + 2;
    cursor += paragraph.text.length + 2;
  }
  flush();
  return sections;
}

/** True when the sections cover every non-space character of the source, in order. */
export function sectionsCoverSource(source: string, sections: LessonSection[]): boolean {
  const squash = (s: string) => s.replace(/\s+/g, '');
  return squash(source) === squash(sections.map(s => s.text).join(''));
}
