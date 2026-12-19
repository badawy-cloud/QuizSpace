import { describe, expect, it } from 'vitest';
import { splitTranscriptionSections, TRANSCRIPTION_SECTION_MAX_CHARS, TRANSCRIPTION_SECTION_MIN_CHARS } from './transcriptionSections';

function solvedSheet(count: number): string {
  const lines: string[] = [];
  for (let i = 1; i <= count; i += 1) {
    lines.push(`${i} In animal production, question number ${i} asks about welfare state ${i}?`);
    lines.push(`a Compete with other animals ${i}`);
    lines.push(`b Increase its body weight ${i}`);
    lines.push(`c Cope with its environment ${i}`);
    lines.push(`d Reproduce more offspring ${i}`);
    lines.push('');
  }
  return lines.join('\n');
}

describe('splitTranscriptionSections', () => {
  it('uses 6,000 character sections', () => {
    expect(TRANSCRIPTION_SECTION_MAX_CHARS).toBe(6_000);
    expect(TRANSCRIPTION_SECTION_MIN_CHARS).toBe(500);
  });

  it('never drops a character', () => {
    const text = solvedSheet(60);
    const sections = splitTranscriptionSections(text);
    expect(sections.map(section => section.text).join('')).toBe(text);
  });

  it('cuts a document of 60 questions into several sections', () => {
    const sections = splitTranscriptionSections(solvedSheet(60));
    expect(sections.length).toBeGreaterThanOrEqual(2);
    // Every section but the last is cut at the section size; the last one is what remains.
    const oversized = sections.filter(section => section.text.length > TRANSCRIPTION_SECTION_MAX_CHARS);
    expect(oversized.length).toBeLessThanOrEqual(1);
  });

  it('never ends a section on a stem whose choices are in the next one', () => {
    const sections = splitTranscriptionSections(solvedSheet(60));
    for (const section of sections.slice(0, -1)) {
      const lines = section.text.split('\n').filter(line => line.trim());
      const lastLine = lines[lines.length - 1] || '';
      expect(/^\s*(?:[a-d]|[0-9]{1,4}\s*[.)])/u.test(lastLine)).toBe(true);
      expect(lastLine.trim()).not.toMatch(/^[0-9]{1,4}\s/);
    }
  });

  it('folds a stub tail into the section before it', () => {
    const text = solvedSheet(10) + 'ملاحظة قصيرة في آخر الصفحة.';
    const sections = splitTranscriptionSections(text, 900);
    const last = sections[sections.length - 1];
    expect(last.text.trim().length).toBeGreaterThanOrEqual(TRANSCRIPTION_SECTION_MIN_CHARS);
  });
});

/** A sheet printed in columns: the number sits alone, options are indented, no punctuation. */
function printedSheet(count: number): string {
  const lines: string[] = [];
  for (let i = 1; i <= count; i += 1) {
    lines.push('');
    lines.push(`   ${i}       Question number ${i} about the welfare of an animal?`);
    lines.push('');
    lines.push(`        a   Compete with other animals ${i}`);
    lines.push('');
    lines.push(`        b   Cope with its environment ${i}`);
    lines.push('');
    lines.push(`        c   Reproduce more offspring ${i}`);
    lines.push('');
    lines.push(`        d   Increase its body weight ${i}`);
  }
  return lines.join('\n') + '\n';
}

describe('splitTranscriptionSections on a printed sheet', () => {
  // A section that opens on an option line hands the composer a fragment it cannot use, and the
  // question is lost with no counter to show it. Every cut has to land on a question start.
  it('never starts a section inside a question', () => {
    const text = printedSheet(60);
    const sections = splitTranscriptionSections(text);
    expect(sections.length).toBeGreaterThan(1);
    expect(sections.map(section => section.text).join('')).toBe(text);
    for (const section of sections.slice(1)) {
      const first = section.text.split('\n').find(line => line.trim()) || '';
      expect(first).toMatch(/^\s*[0-9]{1,4}\s{2,}\S/u);
    }
  });

  it('leaves a prose page as one section', () => {
    const prose = 'يقع السد العالي جنوب مدينة أسوان. وتبلغ السعة القصوى للبحيرة نحو 169 مليار متر مكعب عند منسوب 183 مترًا.';
    expect(splitTranscriptionSections(prose)).toHaveLength(1);
  });
});

describe('splitTranscriptionSections question cap', () => {
  const bank = Array.from({ length: 28 }, (_, i) => {
    const n = i + 1;
    return `${n}  Which statement about topic ${n} is correct?\nA) first option here\nB) second option here\nC) third option here\nD) fourth option here`;
  }).join('\n');

  it('never asks one reply for more than the cap, however short the questions are', () => {
    expect(bank.length).toBeLessThan(6_000);
    const sections = splitTranscriptionSections(bank);
    expect(sections.length).toBeGreaterThan(1);
    for (const section of sections) {
      const questions = section.text.split('\n').filter(line => /^\s*\d{1,4}\s{2,}\S/.test(line)).length;
      expect(questions).toBeLessThanOrEqual(15);
    }
  });

  it('still loses no characters when it splits by numbering', () => {
    const sections = splitTranscriptionSections(bank);
    expect(sections.map(section => section.text).join('')).toBe(bank);
    expect(sections.map(section => section.index)).toEqual(sections.map((_, index) => index + 1));
  });

  it('starts every section at a question, never mid question', () => {
    const sections = splitTranscriptionSections(bank);
    for (const section of sections.slice(1)) {
      expect(/^\s*\d{1,4}\s{2,}\S/.test(section.text)).toBe(true);
    }
  });
});
