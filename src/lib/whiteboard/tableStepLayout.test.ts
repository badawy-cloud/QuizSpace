import { describe, expect, it } from 'vitest';
import { inferStepLayout, layoutLesson } from './layout';

const step = (layout: string) => ({
  id: 's1',
  title: 'خطأ شائع: الأهرامات مقابر',
  narration: 'شرح.',
  layout,
  nodes: [
    { id: 'h', type: 'text', x: 640, y: 100, text: 'خطأ شائع: الأهرامات مقابر', fontSize: 60, color: 'primary', align: 'center' },
    { id: 'b1', type: 'text', x: 1200, y: 220, text: 'الظن الخاطئ: قصور للسكن', fontSize: 30, color: 'ink', align: 'start' },
    { id: 'b2', type: 'text', x: 1200, y: 268, text: 'الحقيقة: مقابر للدفن', fontSize: 30, color: 'ink', align: 'start' },
    { id: 't', type: 'table', x: 160, y: 220, rows: [['الاعتقاد الخاطئ', 'الصواب'], ['قصور للسكن', 'مقابر للدفن'], ['بيوت من الطين', 'حجر ضخم']], color: 'ink' },
  ],
});

const lesson = (layout: string): any => ({
  schema_version: 1, id: 'l', title: 'الحضارة المصرية القديمة', lang: 'ar',
  metadata: { source: 'ai', status: 'draft' },
  steps: [step(layout)],
});

describe('a step that carries a table', () => {
  it('is laid out as a table even when the writer called it two columns', () => {
    expect(inferStepLayout(step('columns') as any)).toBe('table');
    expect(inferStepLayout(step('text+drawing') as any)).toBe('table');
  });

  it('puts the heading above the table, never on top of it', () => {
    const laid = layoutLesson(lesson('columns'), { generated: true }).lesson.steps[0].nodes;
    const heading = laid.find(n => n.type === 'text' && n.align === 'center')!;
    const table = laid.find(n => n.type === 'table')!;
    const headingBottom = (heading.y ?? 0) + (heading.fontSize ?? 30);
    expect(table.y ?? 0).toBeGreaterThan(headingBottom);
  });

  it('uses the width of the board instead of the width of its own words', () => {
    const laid = layoutLesson(lesson('table'), { generated: true }).lesson.steps[0].nodes;
    const table = laid.find(n => n.type === 'table')!;
    expect(table.w ?? 0).toBeGreaterThan(900);
    expect(table.x ?? 0).toBeLessThan(120);
  });
});
