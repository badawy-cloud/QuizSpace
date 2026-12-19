import { describe, expect, it } from 'vitest';
import {
  LESSON_SECTIONS_MAX, LESSON_TOTAL_STEPS_MAX, SECTION_MAX_STEPS, SECTION_MIN_STEPS,
  buildSectionPrompt, gapStep, mergeSectionLessons, needsSections, planSectionSteps, planSourceCoverage, planWholeFileLesson, planSourceParts } from './lessonFromSections';
import { sectionsCoverSource, type LessonSection } from './lessonSections';

const section = (index: number, chars: number, title?: string): LessonSection => ({
  index, title, text: 'ن'.repeat(chars), start: 0, end: chars,
});

const step = (title: string) => ({ id: 'x', title, nodes: [] as unknown[] });

describe('whole-file lesson planning', () => {
  it('splits a long document so no text is dropped', () => {
    const page = (n: number) => `## صفحة ${n}\n\n${'شرح الفكرة الأساسية في هذه الصفحة بتفصيل كافٍ للطالب. '.repeat(40)}`;
    const source = Array.from({ length: 30 }, (_, i) => page(i + 1)).join('\n\n');
    const { sections, parts } = planWholeFileLesson(source, 5);
    expect(sections.length).toBeGreaterThan(1);
    expect(sectionsCoverSource(source, sections)).toBe(true);
    expect(parts.length).toBe(Math.min(sections.length, LESSON_SECTIONS_MAX));
  });

  it('gives every section at least two steps and never more than six', () => {
    const parts = planSectionSteps([section(1, 40_000), section(2, 1_000), section(3, 1_000)], 5);
    for (const part of parts) {
      expect(part.steps).toBeGreaterThanOrEqual(SECTION_MIN_STEPS);
      expect(part.steps).toBeLessThanOrEqual(SECTION_MAX_STEPS);
    }
    // the longest section earns the most steps
    expect(parts[0].steps).toBeGreaterThan(parts[1].steps);
  });

  it('keeps the whole lesson inside the total ceiling while leaving every section its floor', () => {
    const many = Array.from({ length: 12 }, (_, i) => section(i + 1, 10_000));
    const parts = planSectionSteps(many, 60);
    expect(parts.length).toBe(LESSON_SECTIONS_MAX);
    const total = parts.reduce((sum, p) => sum + p.steps, 0);
    expect(total).toBeLessThanOrEqual(LESSON_TOTAL_STEPS_MAX);
    expect(Math.min(...parts.map(p => p.steps))).toBeGreaterThanOrEqual(SECTION_MIN_STEPS);
  });

  it('treats a short source as one prompt, not many', () => {
    expect(needsSections('نص قصير')).toBe(false);
    expect(needsSections('ن'.repeat(16_001))).toBe(true);
  });
});

describe('one section at a time', () => {
  it('asks for this section only, with its own step budget', () => {
    const s = section(2, 100, '## الفصل الثاني');
    const prompt = buildSectionPrompt({ topic: '', lang: 'ar', steps: 5 }, s, { index: 2, title: s.title, steps: 3 }, 4);
    expect(prompt).toContain('القسم 2 من 4');
    expect(prompt).toContain('الفصل الثاني');
    expect(prompt).toContain('عددها 3');
    expect(prompt).toContain(s.text);
  });
});

describe('stitching sections into one lesson', () => {
  it('keeps document order and renumbers ids', () => {
    const merged = mergeSectionLessons([
      { section: section(1, 100), steps: [step('أ'), step('ب')] },
      { section: section(2, 100), steps: [step('ج')] },
    ]);
    expect(merged.steps.map(s => s.title)).toEqual(['أ', 'ب', 'ج']);
    expect(merged.steps.map(s => s.id)).toEqual(['s1', 's2', 's3']);
    expect(merged.gaps).toEqual([]);
  });

  it('leaves a visible gap step when a section could not be written', () => {
    const merged = mergeSectionLessons([
      { section: section(1, 100), steps: [step('أ')] },
      { section: section(2, 100, '## الفصل الثاني'), steps: null },
      { section: section(3, 100), steps: [step('ج')] },
    ]);
    expect(merged.gaps).toEqual([2]);
    expect(merged.steps.map(s => s.title)).toEqual(['أ', 'الفصل الثاني', 'ج']);
    expect(merged.steps[1].gap).toBe(true);
    // a gap step is a real step: it carries a heading and two explaining lines
    const nodes = merged.steps[1].nodes as { type: string; text: string }[];
    expect(nodes.filter(n => n.type === 'text').length).toBe(3);
  });

  it('drops a step that repeats a title already on the board', () => {
    const merged = mergeSectionLessons([
      { section: section(1, 100), steps: [step('التبخر'), step('التكثف')] },
      { section: section(2, 100), steps: [step('التكثف'), step('الهطول')] },
    ]);
    expect(merged.steps.map(s => s.title)).toEqual(['التبخر', 'التكثف', 'الهطول']);
    expect(merged.duplicatesDropped).toBe(1);
  });

  it('names a gap step after its section, or by number when it has no title', () => {
    expect(gapStep(3).title).toBe('القسم 3');
    expect(gapStep(3, '## الباب الثالث').title).toBe('الباب الثالث');
  });
});

describe('planSourceParts', () => {
  const source = Array.from({ length: 3600 }, (_, i) => `بند ${i + 1}: تحدث المصري القديم عن الزراعة والري والحصاد، وبنى المعابد من الحجر، وكتب بالهيروغليفية على جدران المقابر، واحتفل بالفيضان كل عام.`).join('\n\n');

  it('splits a long document into parts and says which part it is writing', () => {
    const first = planSourceParts(source, 24, 1);
    expect(source.length).toBeGreaterThan(400_000);
    expect(first.coverage.partCount).toBeGreaterThan(1);
    expect(first.coverage.partIndex).toBe(1);
    expect(first.coverage.startChar).toBe(0);
    expect(first.coverage.coveredChars).toBeLessThan(first.coverage.totalChars);
    expect(first.coverage.totalChars).toBe(source.length);
    expect(first.sections.length).toBeLessThanOrEqual(8);
  });

  it('continues where the previous part stopped and the last part reaches the end', () => {
    const first = planSourceParts(source, 24, 1);
    const second = planSourceParts(source, 24, 2);
    // Sections are trimmed, so a part can start a few characters of whitespace after the previous one ended.
    expect(second.coverage.startChar).toBeGreaterThanOrEqual(first.coverage.coveredChars);
    expect(second.coverage.startChar - first.coverage.coveredChars).toBeLessThan(50);
    expect(second.coverage.coveredChars).toBeGreaterThan(first.coverage.coveredChars);
    const last = planSourceParts(source, 24, first.coverage.partCount);
    expect(last.coverage.coveredChars).toBe(last.coverage.totalChars);
    expect(last.coverage.partIndex).toBe(last.coverage.partCount);
  });

  it('never asks for a part that does not exist', () => {
    const beyond = planSourceParts(source, 24, 99);
    expect(beyond.coverage.partIndex).toBe(beyond.coverage.partCount);
    expect(beyond.sections.length).toBeGreaterThan(0);
  });
});

describe('planSourceCoverage', () => {
  const source = Array.from({ length: 3600 }, (_, i) => `بند ${i + 1}: تحدث المصري القديم عن الزراعة والري والحصاد، وبنى المعابد من الحجر، وكتب بالهيروغليفية على جدران المقابر، واحتفل بالفيضان كل عام.`).join('\n\n');

  it('names every part and where it starts and ends, without writing a lesson', () => {
    const plan = planSourceCoverage(source);
    expect(plan.partCount).toBeGreaterThan(1);
    expect(plan.parts).toHaveLength(plan.partCount);
    expect(plan.parts[0].partIndex).toBe(1);
    expect(plan.parts[0].startChar).toBe(0);
    expect(plan.parts[plan.partCount - 1].coveredChars).toBe(plan.totalChars);
    for (let i = 1; i < plan.parts.length; i += 1) {
      expect(plan.parts[i].startChar).toBeGreaterThanOrEqual(plan.parts[i - 1].coveredChars);
    }
  });
});
