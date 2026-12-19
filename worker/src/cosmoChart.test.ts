import { describe, expect, it } from 'vitest';
import { ChartSpecError, parseChartSpec } from './cosmoChart';

const bar = {
  kind: 'bar',
  labels: ['رياضيات', 'علوم', 'لغة عربية'],
  series: [{ name: 'الدرجات', values: [18, 15, 20] }],
};

describe('parseChartSpec', () => {
  it('accepts a bar chart with one series', () => {
    expect(parseChartSpec(bar)).toEqual({ kind: 'bar', labels: bar.labels, series: bar.series });
  });

  it('accepts numbers sent as strings and a unit', () => {
    const spec = parseChartSpec({ kind: 'line', labels: ['أ', 'ب'], series: [{ name: 'x', values: ['1', '2'] }], unit: 'درجة' });
    expect(spec.series[0].values).toEqual([1, 2]);
    expect(spec.unit).toBe('درجة');
  });

  it('refuses a series whose values do not line up with the labels, naming the counts', () => {
    expect(() => parseChartSpec({ ...bar, series: [{ name: 'الدرجات', values: [1, 2] }] })).toThrow(/فيها 2 قيمة والتسميات 3/);
  });

  it('refuses an unknown kind and says what is available', () => {
    expect(() => parseChartSpec({ ...bar, kind: 'scatter' })).toThrow(/المتاح: bar/);
  });

  it('refuses a chart with no numbers at all', () => {
    expect(() => parseChartSpec({ kind: 'bar', labels: ['أ', 'ب'], series: [] })).toThrow(/محتاج بيانات/);
  });

  it('refuses fewer than two labels', () => {
    expect(() => parseChartSpec({ kind: 'bar', labels: ['أ'], series: [{ name: 'x', values: [1] }] })).toThrow(/تسميتين على الأقل/);
  });

  it('refuses a pie with more than one series, and a pie that sums to nothing', () => {
    expect(() => parseChartSpec({ kind: 'pie', labels: ['أ', 'ب'], series: [{ name: 'x', values: [1, 2] }, { name: 'y', values: [3, 4] }] })).toThrow(/سلسلة واحدة/);
    expect(() => parseChartSpec({ kind: 'pie', labels: ['أ', 'ب'], series: [{ name: 'x', values: [0, 0] }] })).toThrow(/صفر/);
    expect(() => parseChartSpec({ kind: 'pie', labels: ['أ', 'ب'], series: [{ name: 'x', values: [-1, 2] }] })).toThrow(/سالبة/);
  });

  it('refuses a value that is not a number', () => {
    expect(() => parseChartSpec({ ...bar, series: [{ name: 'الدرجات', values: [18, 'كتير', 20] }] })).toThrow(/مش رقم/);
  });

  it('is a ChartSpecError so the tool can answer with the refusal text', () => {
    expect(() => parseChartSpec({ ...bar, kind: 'nope' })).toThrow(ChartSpecError);
  });
});
