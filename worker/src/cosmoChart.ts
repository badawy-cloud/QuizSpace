/**
 * The numbers behind a chart Cosmo draws. The model sends the data; this decides whether it is a chart at all.
 *
 * Every refusal is written for the student: a series that does not line up with its labels, a pie whose slices sum
 * to nothing, a value that is not a number. A chart with no data must never become an empty PDF with a title on it.
 */
export class ChartSpecError extends Error {}

export type ChartKind = 'bar' | 'line' | 'pie';
export interface CosmoChartSeries { name: string; values: number[] }
export interface CosmoChartSpec { kind: ChartKind; labels: string[]; series: CosmoChartSeries[]; unit?: string }

export const CHART_MAX_LABELS = 24;
export const CHART_MAX_SERIES = 4;
export const CHART_MAX_LABEL_CHARS = 40;

export function parseChartSpec(raw: Record<string, unknown>): CosmoChartSpec {
  const kind = String(raw.kind ?? 'bar').trim().toLowerCase();
  if (kind !== 'bar' && kind !== 'line' && kind !== 'pie') {
    throw new ChartSpecError(`نوع الرسم «${String(raw.kind ?? '').slice(0, 20)}» غير مدعوم. المتاح: bar (أعمدة) أو line (خط) أو pie (دائري).`);
  }
  const labels = Array.isArray(raw.labels)
    ? raw.labels.map((label) => String(label ?? '').trim()).filter(Boolean)
    : [];
  if (labels.length < 2) throw new ChartSpecError('الرسم محتاج تسميتين على الأقل على المحور، زي أسماء المواد أو الشهور.');
  if (labels.length > CHART_MAX_LABELS) throw new ChartSpecError(`أقصى عدد تسميات في الرسم ${CHART_MAX_LABELS}، وعندك ${labels.length}.`);
  if (labels.some((label) => label.length > CHART_MAX_LABEL_CHARS)) {
    throw new ChartSpecError(`في تسمية أطول من ${CHART_MAX_LABEL_CHARS} حرف. اختصرها.`);
  }
  const series: CosmoChartSeries[] = [];
  for (const item of Array.isArray(raw.series) ? raw.series : []) {
    const entry = item as { name?: unknown; values?: unknown };
    const values = Array.isArray(entry?.values) ? entry.values.map((value) => Number(value)) : [];
    if (!values.length) continue;
    const name = String(entry?.name ?? '').trim().slice(0, 40) || `سلسلة ${series.length + 1}`;
    if (values.some((value) => !Number.isFinite(value))) throw new ChartSpecError(`في السلسلة «${name}» قيمة مش رقم.`);
    if (values.length !== labels.length) {
      throw new ChartSpecError(`السلسلة «${name}» فيها ${values.length} قيمة والتسميات ${labels.length}، ولازم يكونوا نفس العدد.`);
    }
    series.push({ name, values });
  }
  if (!series.length) throw new ChartSpecError('الرسم محتاج بيانات: سلسلة واحدة على الأقل فيها أرقام.');
  if (kind === 'pie') {
    if (series.length > 1) throw new ChartSpecError('الرسم الدائري بياخد سلسلة واحدة بس. استخدم bar لو عندك أكتر من سلسلة.');
    if (series[0].values.some((value) => value < 0)) throw new ChartSpecError('الرسم الدائري مش بيقبل قيم سالبة.');
    if (series[0].values.reduce((total, value) => total + value, 0) <= 0) {
      throw new ChartSpecError('مجموع قيم الرسم الدائري صفر، فمفيش حاجة تترسم.');
    }
  } else if (series.length > CHART_MAX_SERIES) {
    throw new ChartSpecError(`أقصى عدد سلاسل في الرسم ${CHART_MAX_SERIES}، وعندك ${series.length}.`);
  }
  const unit = typeof raw.unit === 'string' && raw.unit.trim() ? raw.unit.trim().slice(0, 12) : undefined;
  return { kind, labels, series, ...(unit ? { unit } : {}) };
}
