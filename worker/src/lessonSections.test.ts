import { describe, expect, it } from 'vitest';
import { sectionSource, sectionsCoverSource } from './lessonSections';

const page = (n: number) => `## صفحة ${n}\n\n${`هذا نص الصفحة رقم ${n} ويشرح الفكرة الأساسية فيها بتفصيل كافٍ للطالب. `.repeat(12)}`;

describe('whole-file lesson sections', () => {
  it('keeps every word of the document, in order, across all sections', () => {
    const source = Array.from({ length: 40 }, (_, i) => page(i + 1)).join('\n\n');
    const sections = sectionSource(source, { target: 3_000, max: 5_000 });
    expect(sections.length).toBeGreaterThan(5);
    expect(sectionsCoverSource(source, sections)).toBe(true);
    // the last page is in the last section, so nothing at the end is lost
    expect(sections[sections.length - 1].text).toContain('صفحة 40');
  });

  it('starts a section at a heading and carries its title', () => {
    const source = '## الفصل الأول\n\nنص الفصل الأول.\n\n## الفصل الثاني\n\nنص الفصل الثاني.';
    const sections = sectionSource(source, { target: 100, max: 200 });
    expect(sections.map(s => s.title)).toEqual(['## الفصل الأول', '## الفصل الثاني']);
    expect(sections[0].text).toContain('نص الفصل الأول');
  });

  it('splits a single paragraph that is longer than the ceiling, at a sentence end', () => {
    const sentence = 'هذه جملة كاملة تنتهي بنقطة. ';
    const source = sentence.repeat(200);
    const sections = sectionSource(source, { target: 2_000, max: 2_500 });
    expect(sections.length).toBeGreaterThanOrEqual(3);
    for (const section of sections) expect(section.text.length).toBeLessThanOrEqual(2_501);
    expect(sectionsCoverSource(source, sections)).toBe(true);
  });

  it('returns nothing for empty input rather than an empty section', () => {
    expect(sectionSource('   \n\n  ')).toEqual([]);
  });

  it('covers a long English document too', () => {
    const source = Array.from({ length: 30 }, (_, i) => `Chapter ${i + 1}\n\n${'This paragraph explains the concept in enough detail for a student. '.repeat(20)}`).join('\n\n');
    const sections = sectionSource(source, { target: 4_000, max: 6_000 });
    expect(sectionsCoverSource(source, sections)).toBe(true);
    expect(sections[sections.length - 1].text).toContain('Chapter 30');
  });
});
