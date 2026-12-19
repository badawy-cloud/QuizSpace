import { describe, expect, it } from 'vitest';
import { inferStepLayout } from './layout';
import { validateAiLesson } from './lessonDrafts';
import { columnEdges, tableCells, tableGeometryOf, tableRules } from './tableLayout';
import type { LessonStep } from './lessonSchema';

const lesson = (steps: object[], lang = 'ar') => ({ schema_version: 1, id: 'l', title: 'دورة الماء', lang, steps });
const t = (id: string, x: number, y: number, text: string, extra: object = {}) => ({ id, type: 'text', x, y, text, fontSize: 40, color: 'ink', align: 'start', ...extra });
const head = (text: string) => t('h', 640, 100, text, { fontSize: 72, align: 'center', color: 'primary' });
const rows = [['العنصر', 'المعنى'], ['التبخر', 'تحول الماء إلى غاز'], ['التكاثف', 'تحول البخار إلى قطرات']];

describe('per-step layout', () => {
  it('keeps the layout the writer chose', () => {
    const r = validateAiLesson(lesson([{
      id: 's1', narration: 'شرح', layout: 'columns',
      nodes: [head('مقارنة'), t('a', 1180, 300, 'السطر الأول من الشرح'), t('b', 1180, 360, 'السطر الثاني من الشرح')],
    }]));
    expect(r.ok).toBe(true);
    expect(r.lesson!.steps[0].layout).toBe('columns');
  });

  it('ignores an unknown layout instead of failing the lesson', () => {
    const r = validateAiLesson(lesson([{ id: 's1', narration: 'شرح', layout: 'poster', nodes: [t('a', 600, 300, 'سطر من الشرح')] }]));
    expect(r.ok).toBe(true);
    expect(r.lesson!.steps[0].layout).toBeUndefined();
    expect(r.warnings.some(w => w.includes('layout'))).toBe(true);
  });

  it('infers the layout from the content when the writer says nothing', () => {
    const plain = { id: 's1', narration: 'شرح', nodes: [t('a', 600, 300, 'سطر')] } as LessonStep;
    expect(inferStepLayout(plain)).toBe('text');
    const withTable = { id: 's1', narration: 'شرح', nodes: [{ id: 'tb', type: 'table', x: 200, y: 300, rows, color: 'ink' }] } as unknown as LessonStep;
    expect(inferStepLayout(withTable)).toBe('table');
  });

  it('lays a two-column step on one baseline grid with the reading column on the right', () => {
    const body = ['الأول', 'الثاني', 'الثالث', 'الرابع', 'الخامس', 'السادس'].map((s, i) => t(`b${i}`, 1180, 300 + i * 50, `سطر ${s} يشرح الفكرة`));
    const r = validateAiLesson(lesson([{ id: 's1', narration: 'شرح', layout: 'columns', nodes: [head('المقارنة'), ...body] }]), undefined, { generated: true });
    expect(r.ok).toBe(true);
    const lines = r.lesson!.steps[0].nodes.filter(n => n.type === 'text' && n.align === 'start');
    expect(lines).toHaveLength(6);
    const xs = [...new Set(lines.map(n => n.x))].sort((a, b) => b - a);
    expect(xs).toHaveLength(2);
    const right = lines.filter(n => n.x === xs[0]).sort((a, b) => a.y - b.y);
    const left = lines.filter(n => n.x === xs[1]).sort((a, b) => a.y - b.y);
    expect(right.length).toBeGreaterThan(0);
    expect(left.length).toBeGreaterThan(0);
    // Both columns start on the same baseline and step by the same amount.
    expect(right[0].y).toBe(left[0].y);
    const rightStep = right.length > 1 ? right[1].y - right[0].y : null;
    const leftStep = left.length > 1 ? left[1].y - left[0].y : null;
    if (rightStep !== null && leftStep !== null) expect(rightStep).toBe(leftStep);
    // A clear gutter between them.
    expect(xs[0] - xs[1]).toBeGreaterThan(200);
  });

  it('places a table as a board node with its first column at the right edge in Arabic', () => {
    const r = validateAiLesson(lesson([{
      id: 's1', narration: 'شرح', layout: 'table',
      nodes: [head('جدول التغيرات'), { id: 'tb', type: 'table', x: 200, y: 300, rows, color: 'ink' }],
    }]), undefined, { generated: true });
    expect(r.ok).toBe(true);
    const tb = r.lesson!.steps[0].nodes.find(n => n.type === 'table')!;
    expect(tb.rows).toEqual(rows);
    expect(tb.x).toBeGreaterThanOrEqual(0);
    expect(tb.x + (tb.w ?? 0)).toBeLessThanOrEqual(1280);
    expect(tb.y + (tb.h ?? 0)).toBeLessThanOrEqual(720);
    const geom = tableGeometryOf(tb);
    const edges = columnEdges(tb, geom, true);
    expect(edges[0]).toBeGreaterThan(edges[1]);
    const cells = tableCells(tb, geom, true);
    expect(cells[0].text).toBe('العنصر');
    expect(cells[0].x).toBeGreaterThan(cells[1].x);
    expect(cells[0].header).toBe(true);
    expect(tableRules(tb, geom, true).length).toBeGreaterThan(4);
  });

  it('drops a table that has no data row and keeps the step as text', () => {
    const r = validateAiLesson(lesson([{ id: 's1', narration: 'شرح', nodes: [head('عنوان'), { id: 'tb', type: 'table', x: 200, y: 300, rows: [['عمود', 'آخر']], color: 'ink' }] }]));
    expect(r.ok).toBe(true);
    expect(r.lesson!.steps[0].nodes.some(n => n.type === 'table')).toBe(false);
    expect(r.warnings.some(w => w.includes('table'))).toBe(true);
  });

  it('a text step drops the drawing the writer added', () => {
    const sticker = { id: 's', type: 'sticker', x: 900, y: 300, w: 150, h: 150, name: 'cloud', keyword: 'cloud', color: 'ink' };
    const r = validateAiLesson(lesson([{ id: 's1', narration: 'شرح', layout: 'text', nodes: [head('عنوان'), t('a', 1180, 300, 'سطر من الشرح'), sticker] }]), undefined, { generated: true });
    expect(r.ok).toBe(true);
    expect(r.lesson!.steps[0].nodes.some(n => n.type === 'sticker')).toBe(false);
  });

  it('a table step drops a stray arrow so no rule is drawn across the board', () => {
    const arrow = { id: 'ar', type: 'arrow', x: 700, y: 300, x2: 1100, y2: 300, color: 'ink' };
    const r = validateAiLesson(lesson([{
      id: 's1', narration: 'شرح', layout: 'table',
      nodes: [head('جدول المراحل'), { id: 'tb', type: 'table', x: 200, y: 300, rows, color: 'ink' }, arrow],
    }]), undefined, { generated: true });
    expect(r.ok).toBe(true);
    expect(r.lesson!.steps[0].nodes.some(n => n.type === 'arrow')).toBe(false);
    expect(r.lesson!.steps[0].nodes.some(n => n.type === 'table')).toBe(true);
  });

  it('renders two parallel lines as columns instead of rejecting the step', () => {
    const steps = [
      { id: 's1', narration: 'شرح', nodes: [head('ما التبخر؟'), t('a', 1180, 300, 'الماء يتحول إلى بخار'), t('b', 1180, 360, 'الحرارة تسرع التبخر')] },
      { id: 's2', narration: 'شرح', nodes: [head('التبخر والتكاثف'), t('c', 1180, 300, 'التبخر: سائل إلى غاز'), t('d', 1180, 360, 'التكاثف: غاز إلى سائل')] },
      { id: 's3', narration: 'شرح', nodes: [head('لماذا يهم؟'), t('e', 1180, 300, 'يعيد الماء إلى الأرض'), t('f', 1180, 360, 'ينقي الماء طبيعيا')] },
    ];
    const r = validateAiLesson(lesson(steps), undefined, { generated: true });
    expect(r.ok).toBe(true);
    expect(inferStepLayout(r.lesson!.steps[1])).toBe('columns');
    const kept = r.lesson!.steps[1].nodes.filter(n => n.type === 'text').map(n => (n as any).text);
    expect(kept.some(x => String(x).includes('التبخر'))).toBe(true);
    expect(kept.some(x => String(x).includes('التكاثف'))).toBe(true);
  });

});
