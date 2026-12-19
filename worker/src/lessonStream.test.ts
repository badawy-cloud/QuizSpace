import { describe, expect, it } from 'vitest';
import { LessonStepScanner } from './lessonStream';

const doc = JSON.stringify({
  schema_version: 1, id: 'x', title: 'درس "اختبار"', lang: 'ar', metadata: { source: 'ai' },
  steps: [
    { id: 's1', narration: 'a } ] { [ "q"', nodes: [{ id: 'n1', type: 'text', text: '}' }] },
    { id: 's2', narration: 'b', nodes: [] },
    { id: 's3', narration: 'c', nodes: [{ id: 'n', type: 'arrow' }], tryIt: 't' },
  ],
});

describe('LessonStepScanner', () => {
  it('emits the header once and every step as it completes, whatever the chunking', () => {
    for (const size of [1, 3, 7, 50, doc.length]) {
      const s = new LessonStepScanner();
      const steps: any[] = [];
      let headers = 0;
      let header: any;
      for (let i = 0; i < doc.length; i += size) {
        const ev = s.push(doc.slice(i, i + size));
        if (ev.header) { headers += 1; header = ev.header; }
        steps.push(...ev.steps);
      }
      expect(headers).toBe(1);
      expect(header.title).toBe('درس "اختبار"');
      expect(header.lang).toBe('ar');
      expect(steps.map(x => x.id)).toEqual(['s1', 's2', 's3']);
      expect(steps[0].narration).toBe('a } ] { [ "q"');
    }
  });
  it('does not emit a step before it closes', () => {
    const s = new LessonStepScanner();
    const ev = s.push(doc.slice(0, doc.indexOf('"s2"')));
    expect(ev.steps.map((x: any) => x.id)).toEqual(['s1']);
  });
  it('ignores text around the JSON and skips malformed steps', () => {
    const s = new LessonStepScanner();
    const ev = s.push('```json\n{"title":"t","steps":[{"id":"a","x":nope},{"id":"b"}]}\n```');
    expect(ev.steps).toEqual([{ id: 'b' }]);
  });
});

describe('LessonStepScanner.finish', () => {
  it('reads a title that came after the steps', () => {
    const scanner = new LessonStepScanner();
    const events = scanner.push('{"schema_version":1,"steps":[{"id":"s1","title":"نشأة الحضارة","narration":"ن","nodes":[]}],"title":"الحضارة المصرية القديمة","lang":"ar"}');
    expect(events.steps).toHaveLength(1);
    expect(scanner.finish()).toMatchObject({ title: 'الحضارة المصرية القديمة', lang: 'ar' });
  });

  it('returns nothing for an unfinished document', () => {
    const scanner = new LessonStepScanner();
    scanner.push('{"schema_version":1,"steps":[');
    expect(scanner.finish()).toBeNull();
  });
});
