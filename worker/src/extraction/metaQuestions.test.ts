import { describe, expect, it } from 'vitest';
import { dropMetaQuestions, isMetaQuestion } from './metaQuestions';

describe('a row that asks about the transcription', () => {
  it('drops the two rows dr. Mona\'s scan returned', () => {
    expect(isMetaQuestion('ماذا تفعل هذه الصفحة من التفريغ؟')).toBe(true);
    expect(isMetaQuestion('ما هو المحتوى التعليمي الموجود في هذه الصفحة من التفريغ؟')).toBe(true);
  });

  it('drops the English shape', () => {
    expect(isMetaQuestion('What does this page of the transcription do?')).toBe(true);
    expect(isMetaQuestion('What educational content is in this page of the transcript?')).toBe(true);
  });

  it('keeps a question that only mentions a page of the chapter', () => {
    expect(isMetaQuestion('في الصفحة الأولى من الفصل، ما وظيفة المبيض؟')).toBe(false);
    expect(isMetaQuestion('Which hormone stimulates follicular development in farm animals?')).toBe(false);
    expect(isMetaQuestion('The life span of corpus luteum in primates is about ............ days.')).toBe(false);
  });

  it('keeps a question about the document\'s subject that happens to name a file', () => {
    expect(isMetaQuestion('ما هي البيانات التي يجب تسجيلها في ملف الحيوان؟')).toBe(false);
  });

  it('counts what it dropped and keeps the rest in order', () => {
    const report = dropMetaQuestions([
      { text: 'ماذا تفعل هذه الصفحة من التفريغ؟' },
      { text: 'Which hormone stimulates follicular development in farm animals?' },
      { text: 'What does this page of the transcription do?' },
    ]);
    expect(report.dropped).toBe(2);
    expect(report.rows).toHaveLength(1);
    expect(report.rows[0].text).toContain('follicular');
    expect(report.samples).toHaveLength(2);
  });

  it('treats a missing stem as nothing to drop', () => {
    expect(dropMetaQuestions([{ text: '' }, {}]).dropped).toBe(0);
  });
});
