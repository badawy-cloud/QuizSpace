/**
 * Build a whole-file whiteboard lesson section by section.
 *
 * The lesson used to be written from the first 20k characters of the source: everything after that
 * was silently gone, and a chapter that ran past page eight simply stopped existing. Here the
 * document is split into ordered sections, each section is written as its own small lesson, and the
 * parts are stitched back into one lesson in document order. A section that cannot be written leaves
 * a visible gap step rather than vanishing, so the board never pretends the document was shorter.
 */
import { sectionSource, type LessonSection } from './lessonSections';
import { buildLessonPrompt, type LessonRequest } from './whiteboardLesson';

/** A section is explained, not just named: two steps at the very least. */
export const SECTION_MIN_STEPS = 2;
/** Past six steps a single section is a lesson of its own, not part of one. */
export const SECTION_MAX_STEPS = 6;
/** A board that needs more than this is a course; the lesson stops here and says so. */
export const LESSON_TOTAL_STEPS_MAX = 24;
/** One part of a long document is a lesson of its own, so it stays short enough to watch in one sitting. */
export const LESSON_PART_STEPS_MAX = 12;
/** How many sections one request may write. Time, not text, is the real limit: four sections is a part
 * a student waits a couple of minutes for, and the rest of the document is one press away. */
export const LESSON_SECTIONS_MAX = 4;

export interface SectionPart {
  index: number;
  title?: string;
  /** Steps this section earns. */
  steps: number;
}

/**
 * Steps per section, in proportion to how much of the document each section holds, with a floor and a
 * ceiling per section and a ceiling for the whole lesson. The last section keeps its floor even when
 * the budget runs out earlier: an ending that is skipped reads as a broken lesson.
 */
export function planSectionSteps(sections: LessonSection[], wanted = LESSON_TOTAL_STEPS_MAX): SectionPart[] {
  if (!sections.length) return [];
  const budget = Math.max(SECTION_MIN_STEPS * Math.min(sections.length, LESSON_SECTIONS_MAX), Math.min(wanted, LESSON_TOTAL_STEPS_MAX));
  const kept = sections.slice(0, LESSON_SECTIONS_MAX);
  const totalChars = kept.reduce((sum, s) => sum + Math.max(1, s.text.length), 0);
  const raw = kept.map(s => (Math.max(1, s.text.length) / totalChars) * budget);
  const steps = raw.map(n => Math.min(SECTION_MAX_STEPS, Math.max(SECTION_MIN_STEPS, Math.round(n))));
  // Trim from the longest section while the lesson is over budget, never below the floor.
  let sum = steps.reduce((a, b) => a + b, 0);
  while (sum > LESSON_TOTAL_STEPS_MAX) {
    let biggest = -1;
    for (let i = 0; i < steps.length; i += 1) {
      if (steps[i] > SECTION_MIN_STEPS && (biggest < 0 || steps[i] > steps[biggest])) biggest = i;
    }
    if (biggest < 0) break;
    steps[biggest] -= 1;
    sum -= 1;
  }
  return kept.map((s, i) => ({ index: s.index, title: s.title, steps: steps[i] }));
}

export interface LessonLikeStep {
  id: string;
  title?: string;
  [key: string]: unknown;
}

/** The prompt for one section: the same schema as a whole lesson, but this section only. */
export function buildSectionPrompt(req: LessonRequest, section: LessonSection, part: SectionPart, total: number): string {
  const base = buildLessonPrompt({ ...req, steps: part.steps, sourceText: section.text });
  const heading = section.title ? `عنوان القسم في الملف: ${section.title}\n` : '';
  return `${base}\n\n<قسم>\nهذا هو القسم ${part.index} من ${total} من الملف المرفق. ${heading}اشرح هذا القسم فقط، بخطوات عددها ${part.steps}، ولا تشرح أقسامًا أخرى ولا تعده من البداية: الدرس يُبنى من الأقسام بالترتيب، والقارئ سيرى الأقسام السابقة قبله.\n</قسم>`;
}

/** A step that stands in for a section whose lesson could not be written. */
export function gapStep(index: number, title?: string): LessonLikeStep {
  const label = title?.replace(/^#+\s*/, '').trim() || `القسم ${index}`;
  return {
    id: `gap-${index}`,
    title: label,
    nodes: [
      { id: `gap-${index}-h`, type: 'text', text: label, x: 640, y: 200, w: 700, h: 70, align: 'center', fontSize: 56 },
      { id: `gap-${index}-b1`, type: 'text', text: 'لم يتم توليد شرح هذا القسم من الملف.', x: 470, y: 330, w: 700, h: 50, fontSize: 30 },
      { id: `gap-${index}-b2`, type: 'text', text: 'راجع هذا الجزء في الملف الأصلي.', x: 470, y: 390, w: 700, h: 50, fontSize: 30 },
    ],
    gap: true,
  };
}

/**
 * Stitch the per-section lessons into one lesson in document order. Ids are renumbered so they are
 * unique and sequential whatever the writer called them, and a section with no steps becomes a gap
 * step: a silent skip is what made a whole chapter disappear without anyone noticing.
 */
export function mergeSectionLessons(
  parts: { section: LessonSection; steps: LessonLikeStep[] | null }[],
): { steps: LessonLikeStep[]; gaps: number[]; duplicatesDropped: number } {
  const out: LessonLikeStep[] = [];
  const gaps: number[] = [];
  let duplicatesDropped = 0;
  for (const { section, steps } of parts) {
    if (!steps || !steps.length) {
      gaps.push(section.index);
      out.push(gapStep(section.index, section.title));
      continue;
    }
    for (const step of steps) {
      // A section writer sometimes repeats the previous section's last step; the board must not.
      const key = (step.title ?? '').replace(/\s+/g, ' ').trim();
      if (key && out.some(s => ((s.title ?? '') as string).replace(/\s+/g, ' ').trim() === key)) {
        duplicatesDropped += 1;
        continue;
      }
      out.push({ ...step, id: `s${out.length + 1}` });
    }
  }
  return { steps: out.map((s, i) => ({ ...s, id: `s${i + 1}` })), gaps, duplicatesDropped };
}

/** True when the source is long enough that one prompt would have to drop text to hold it. */
export function needsSections(sourceText: string, target = 16_000): boolean {
  return sourceText.length > target;
}

/** Split a document for a whole-file lesson and plan how the steps are shared out. */
export function planWholeFileLesson(sourceText: string, wanted?: number): { sections: LessonSection[]; parts: SectionPart[] } {
  const sections = sectionSource(sourceText);
  return { sections, parts: planSectionSteps(sections, wanted) };
}

/** Where one request's share of a document starts and ends, and how many requests the file needs. */
export interface SourceCoverage {
  /** 1-based part this request writes. */
  partIndex: number;
  /** How many parts the whole document needs. */
  partCount: number;
  /** Character offset in the document where this part starts. */
  startChar: number;
  /** Character offset in the document this part reaches. */
  coveredChars: number;
  /** Length of the document as the server received it. */
  totalChars: number;
}

/**
 * One request's share of a long document. A file longer than one request can write is split into
 * parts, and each part says which one it is: a lesson that covers part 1 of 3 has to say so, or the
 * student is taught the beginning of their book and never told the rest exists.
 */
export function planSourceParts(sourceText: string, wanted?: number, partIndex = 1): { sections: LessonSection[]; parts: SectionPart[]; coverage: SourceCoverage } {
  // Offsets come from the normalised text, so the totals are measured on the same text the sections were cut from.
  const normalised = sourceText.replace(/\r\n?/g, '\n').replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
  const all = sectionSource(sourceText);
  const partCount = Math.max(1, Math.ceil(all.length / LESSON_SECTIONS_MAX));
  const wantedPart = Math.min(Math.max(1, Math.floor(partIndex) || 1), partCount);
  const slice = all.slice((wantedPart - 1) * LESSON_SECTIONS_MAX, wantedPart * LESSON_SECTIONS_MAX);
  return {
    sections: slice,
    parts: planSectionSteps(slice, wanted),
    coverage: {
      partIndex: wantedPart,
      partCount,
      startChar: slice.length ? slice[0].start : 0,
      coveredChars: slice.length ? slice[slice.length - 1].end : 0,
      totalChars: normalised.length,
    },
  };
}

/** How many parts a document needs and where each one starts and ends, without writing anything. */
export function planSourceCoverage(sourceText: string): { totalChars: number; partCount: number; parts: { partIndex: number; startChar: number; coveredChars: number }[] } {
  const all = sectionSource(sourceText);
  const partCount = Math.max(1, Math.ceil(all.length / LESSON_SECTIONS_MAX));
  const totalChars = all.length ? all[all.length - 1].end : 0;
  const parts = Array.from({ length: partCount }, (_, i) => {
    const slice = all.slice(i * LESSON_SECTIONS_MAX, (i + 1) * LESSON_SECTIONS_MAX);
    return {
      partIndex: i + 1,
      startChar: slice.length ? slice[0].start : 0,
      coveredChars: slice.length ? slice[slice.length - 1].end : 0,
    };
  });
  return { totalChars, partCount, parts };
}
