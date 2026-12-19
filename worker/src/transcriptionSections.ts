/** A bounded transcription section. Offsets are UTF-16 indices in the original string. */
export interface TranscriptionSection {
  index: number;
  start: number;
  end: number;
  text: string;
}

// One call is asked to carry one section. At about 450 characters per question, 6,000 characters
// is 13 to 15 questions, roughly 3,000 output tokens against the composer's 8,000 cap, so the
// model is never asked for more than it can return in one reply. 24,000 put 50 questions in a
// single request, and a live run came back with 45 of a document's 80.
export const TRANSCRIPTION_SECTION_MAX_CHARS = 6_000;

// A section shorter than this is folded into the one before it: a stub section costs a model call
// and produces nothing worth having.
export const TRANSCRIPTION_SECTION_MIN_CHARS = 500;

// Characters were the wrong unit on their own: a solved bank's questions are short (about 230
// characters), so a 6,000-character section asked for 28 of them in one reply and the payload failed
// validation twice, dropping Q52-Q79 of an 80-question file. The real load is how many questions a
// reply has to carry, so a section is also capped by the numbering it contains.
export const TRANSCRIPTION_SECTION_MAX_QUESTIONS = 15;

// A printed sheet puts the number in its own column with no punctuation after it ("33     The ..."),
// while a model writing from a transcription puts "33." or "33)". Both are a question start.
const QUESTION_MARKER = /^\s*(?:[0-9]{1,4}|[\u0660-\u0669]{1,4})\s*(?:[.)\-:]\s*|\s{2,})\S/u;
// Some transcriptions collapse the column to a single space; used only when the strict form finds
// nothing in the document, so prose that happens to start a line with a number is not a question.
const QUESTION_MARKER_LOOSE = /^\s*(?:[0-9]{1,4}|[\u0660-\u0669]{1,4})\s+\S/u;
const OPTION_MARKER = /^\s*(?:[a-dA-D]|[أ-د])\s*[.)\-:]?\s+\S/u;

interface LineSpan {
  offset: number;
  text: string;
}

function questionMarkerOffsets(text: string, from: number, to: number, marker: RegExp): number[] {
  const offsets: number[] = [];
  let offset = from;
  for (const line of text.slice(from, to).split('\n')) {
    if (marker.test(line)) offsets.push(offset);
    offset += line.length + 1;
  }
  return offsets;
}

function lineSpans(text: string, from: number, to: number): LineSpan[] {
  const spans: LineSpan[] = [];
  let offset = from;
  for (const line of text.slice(from, to).split('\n')) {
    spans.push({ offset, text: line });
    offset += line.length + 1;
  }
  return spans;
}

function countMarkers(text: string, marker: RegExp): number {
  let count = 0;
  for (const line of text.split('\n')) if (marker.test(line)) count += 1;
  return count;
}

/**
 * The marker shape this document actually uses. A sheet printed in columns needs the layout form;
 * a transcription that collapsed the column needs the loose one.
 */
function questionMarkerFor(text: string): RegExp {
  return countMarkers(text, QUESTION_MARKER) >= 2 ? QUESTION_MARKER : QUESTION_MARKER_LOOSE;
}

/**
 * Move a cut so a question bank never starts a section inside a question. A section that opens on
 * an option line, or on a page header inside a stem, hands the model a fragment it cannot compose
 * from, and the question is lost with no counter to show it. Prose is left alone: this only applies
 * where the region already reads as numbered questions.
 */
function snapToQuestionStart(text: string, start: number, end: number, floor: number, marker: RegExp): number {
  if (end >= text.length || end <= start) return end;
  if (countMarkers(text.slice(start, end), marker) < 2) return end;
  const nextLine = lineSpans(text, end, Math.min(text.length, end + 400)).find(span => span.text.trim());
  if (nextLine && marker.test(nextLine.text)) return end;
  // The cut is inside a question: keep it with the stem that owns it, if the section stays long
  // enough. Otherwise push the cut forward to the next stem, which costs a slightly larger section
  // but never a fragment.
  const stems = lineSpans(text, start, end).filter(span => marker.test(span.text));
  const owner = stems.length ? stems[stems.length - 1].offset : -1;
  if (owner > floor) return owner;
  const next = lineSpans(text, end, text.length).find(span => marker.test(span.text));
  if (next && next.offset > end) return next.offset;
  return end;
}

/** True when the text ends inside a question: a stem with fewer than two choices under it. */
function endsInsideQuestion(tail: string): boolean {
  const lines = tail.split(/\r?\n/);
  let markerAt = -1;
  for (let i = lines.length - 1; i >= 0; i -= 1) {
    if (QUESTION_MARKER.test(lines[i])) { markerAt = i; break; }
  }
  if (markerAt < 0) return false;
  const choices = lines.slice(markerAt + 1).filter(line => OPTION_MARKER.test(line)).length;
  return choices < 2;
}

/** Where to cut so a question stem keeps its choices, given the paragraph-aware candidate. */
function avoidSplittingAQuestion(text: string, start: number, end: number): number {
  const floor = start + Math.floor((end - start) * 0.5);
  const tailStart = Math.max(start, end - 400);
  const tail = text.slice(tailStart, end);
  if (!endsInsideQuestion(tail)) return end;
  // Move the cut back to the start of the line that opens the unfinished question.
  const tailLines = tail.split(/\r?\n/);
  let offset = 0;
  let cut = -1;
  for (let i = 0; i < tailLines.length; i += 1) {
    if (QUESTION_MARKER.test(tailLines[i])) cut = tailStart + offset;
    offset += tailLines[i].length + 1;
  }
  return cut > floor ? cut : end;
}

/** Split the whole transcript without dropping characters; prefer paragraph/sentence boundaries. */
export function splitTranscriptionSections(
  transcription: string,
  maxChars = TRANSCRIPTION_SECTION_MAX_CHARS,
  minChars = TRANSCRIPTION_SECTION_MIN_CHARS,
): TranscriptionSection[] {
  if (!Number.isInteger(maxChars) || maxChars < 1) throw new Error('maxChars must be a positive integer');
  const sections: TranscriptionSection[] = [];
  const marker = questionMarkerFor(transcription);
  let start = 0;
  while (start < transcription.length) {
    const maxEnd = Math.min(transcription.length, start + maxChars);
    let end = maxEnd;
    if (end < transcription.length) {
      const minEnd = start + Math.floor(maxChars * 0.65);
      const candidates = [
        transcription.lastIndexOf('\n\n', end),
        transcription.lastIndexOf('\n', end),
        transcription.lastIndexOf('. ', end),
        transcription.lastIndexOf('؟ ', end),
        transcription.lastIndexOf('! ', end),
        transcription.lastIndexOf('。', end),
        transcription.lastIndexOf('；', end),
        transcription.lastIndexOf('; ', end),
        transcription.lastIndexOf('? ', end),
      ];
      const boundary = Math.max(...candidates.filter(candidate => candidate >= minEnd));
      if (boundary > start) {
        const separator = transcription[boundary];
        const separatorLength = separator === '\n' || separator === '。' || separator === '；' ? 1 : 2;
        end = Math.min(maxEnd, boundary + separatorLength);
      }
      end = avoidSplittingAQuestion(transcription, start, end);
      end = snapToQuestionStart(transcription, start, end, start + Math.floor(maxChars * 0.5), marker);
    }
    if (end <= start) end = Math.min(transcription.length, start + maxChars);
    sections.push({ index: sections.length + 1, start, end, text: transcription.slice(start, end) });
    start = end;
  }
  // A section that carries more questions than one reply can hold is split at the numbering, not at
  // a character count: the boundary has to fall between two questions or the reply has to finish a
  // half question.
  const capped: TranscriptionSection[] = [];
  for (const section of sections) {
    const starts = questionMarkerOffsets(transcription, section.start, section.end, marker).filter(offset => offset > section.start);
    if (starts.length + 1 <= TRANSCRIPTION_SECTION_MAX_QUESTIONS) {
      capped.push(section);
      continue;
    }
    let pieceStart = section.start;
    let pieceQuestions = 1;
    for (const offset of starts) {
      if (pieceQuestions >= TRANSCRIPTION_SECTION_MAX_QUESTIONS) {
        capped.push({ index: capped.length + 1, start: pieceStart, end: offset, text: transcription.slice(pieceStart, offset) });
        pieceStart = offset;
        pieceQuestions = 1;
        continue;
      }
      pieceQuestions += 1;
    }
    if (pieceStart < section.end) {
      capped.push({ index: capped.length + 1, start: pieceStart, end: section.end, text: transcription.slice(pieceStart, section.end) });
    }
  }
  sections.length = 0;
  sections.push(...capped);

  // Fold a stub tail section into the one before it rather than spending a call on it.
  if (sections.length > 1 && sections[sections.length - 1].text.trim().length < minChars) {
    const last = sections.pop()!;
    const previous = sections[sections.length - 1];
    previous.end = last.end;
    previous.text = transcription.slice(previous.start, previous.end);
  }
  return sections.map((section, index) => ({ ...section, index: index + 1 }));
}
