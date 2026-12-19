import { describe, expect, it } from 'vitest';
import { droppedTableReason, hasTableNode, isComparisonStep, needsTableRepair } from './comparisonTable';

const text = (t: string) => ({ type: 'text', text: t });
const table = { type: 'table', rows: [['الوجه', 'التبخر', 'التكاثف'], ['المعنى', 'سائل إلى غاز', 'غاز إلى سائل']] };

describe('a comparison step wants a table', () => {
  it("recognises a comparison or a misconception from the step's own words", () => {
    expect(isComparisonStep({ title: 'مقارنة بين التبخر والتكاثف' })).toBe(true);
    expect(isComparisonStep({ title: 'الفرق بين الفلزات واللافلزات' })).toBe(true);
    expect(isComparisonStep({ title: 'خطأ شائع: الماء لا يوصل الكهرباء' })).toBe(true);
    expect(isComparisonStep({ title: 'Evaporation vs Condensation' })).toBe(true);
    expect(isComparisonStep({ title: 'What is the difference?' })).toBe(true);
    expect(isComparisonStep({ title: 'Common mistake: bigger means heavier' })).toBe(true);
    expect(isComparisonStep({ title: 'موقع مصر القديمة', narration: 'مصر تقع في شمال شرق أفريقيا.' })).toBe(false);
    expect(isComparisonStep({ title: 'خطوة', intent: 'misconception' })).toBe(true);
  });

  it('sends the step back only when it has no table of its own', () => {
    const prose = { title: 'مقارنة بين التبخر والتكاثف', nodes: [text('التبخر'), text('التكاثف')] };
    expect(needsTableRepair(prose)).toEqual({ needed: true, reason: 'no table node: the step arrived as prose' });
    expect(needsTableRepair({ ...prose, nodes: [text('عنوان'), table] }).needed).toBe(false);
    expect(needsTableRepair({ title: 'نهر النيل', nodes: [text('النيل')] }).needed).toBe(false);
  });

  it('reads the schema warning that dropped a table instead of only looking for a missing node', () => {
    const warnings = ['step 4, node 2: a table needs a header row, one data row and at least two columns; dropped.'];
    expect(droppedTableReason(warnings)).toBe('a table needs a header row, one data row and at least two columns; dropped.');
    expect(needsTableRepair({ title: 'الفرق بين الحالتين', nodes: [text('أ'), text('ب')] }, warnings)).toEqual({
      needed: true,
      reason: 'a table needs a header row, one data row and at least two columns; dropped.',
    });
    expect(droppedTableReason(['step 1: type fitted to the band (3 lines at 52, heading 72).'])).toBeNull();
    expect(hasTableNode({ nodes: [table] })).toBe(true);
    expect(hasTableNode({ nodes: [text('لا جدول')] })).toBe(false);
  });
});
