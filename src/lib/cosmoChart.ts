/**
 * A chart as real PDF drawing, not a picture of a chart. Bars are filled rectangles, a line chart is a stroked path
 * with points, a pie is a filled polygon path, and every label is text in the Cairo font the rest of the app draws
 * Arabic with. A chart that ends up with nothing drawn on it fails its own review instead of being handed over empty.
 */
import type { jsPDF } from 'jspdf';

export interface CosmoChartSeries { name: string; values: number[] }
export interface CosmoChartSpec { kind: 'bar' | 'line' | 'pie'; labels: string[]; series: CosmoChartSeries[]; unit?: string }

/** Thrown when the drawing pass produced nothing: the caller shows an honest warning instead of an empty chart. */
export class ChartReviewError extends Error {
  constructor(public drawn: number) {
    super(`chart review failed: ${drawn} marks drawn`);
    this.name = 'ChartReviewError';
  }
}

const MARGIN = 44;
const PALETTE: Array<[number, number, number]> = [[15, 118, 110], [249, 115, 22], [59, 130, 246], [168, 85, 247]];
const INK: [number, number, number] = [30, 41, 59];
const MUTED: [number, number, number] = [100, 116, 139];
const GRID: [number, number, number] = [226, 232, 240];

/** A round step for the value axis: 1, 2, 2.5 or 5 times a power of ten, so ticks read as numbers a human picked. */
export function niceStep(max: number, ticks = 5): number {
  if (!Number.isFinite(max) || max <= 0) return 1;
  const rough = max / ticks;
  const power = Math.pow(10, Math.floor(Math.log10(rough)));
  const scaled = rough / power;
  const step = scaled <= 1 ? 1 : scaled <= 2 ? 2 : scaled <= 2.5 ? 2.5 : scaled <= 5 ? 5 : 10;
  return step * power;
}

export function axisTicks(max: number, ticks = 5): { step: number; top: number; values: number[] } {
  const step = niceStep(max, ticks);
  const top = Math.max(step, Math.ceil(max / step) * step);
  const values: number[] = [];
  for (let value = 0; value <= top + step / 1000; value += step) values.push(Number(value.toFixed(6)));
  return { step, top, values };
}

const numberText = (value: number) => {
  if (Math.abs(value) >= 1000) return `${Math.round(value / 100) / 10}k`;
  return Number.isInteger(value) ? String(value) : String(Number(value.toFixed(2)));
};

export async function buildChartPdf(spec: CosmoChartSpec, title: string): Promise<Blob> {
  // Loaded on demand so jsPDF and the 243KB Cairo font stay out of the main bundles.
  const [{ jsPDF }, { cairoArabicFonts }] = await Promise.all([
    import('jspdf'),
    import('./pdfFonts/cairoArabicFonts'),
  ]);
  const pdf = new jsPDF({ orientation: 'portrait', unit: 'pt', format: 'a4', compress: true });
  pdf.addFileToVFS('Cairo-Regular.ttf', cairoArabicFonts.regular);
  pdf.addFont('Cairo-Regular.ttf', 'Cairo', 'normal');
  pdf.addFileToVFS('Cairo-Bold.ttf', cairoArabicFonts.bold);
  pdf.addFont('Cairo-Bold.ttf', 'Cairo', 'bold');
  // Keep logical order: jsPDF's own Arabic preprocessing shapes the glyphs, marking output as visual reverses it.
  pdf.setR2L(false);
  pdf.setProperties({ title, creator: 'Cosmo · Quiz Space' });

  const pageW = pdf.internal.pageSize.getWidth();
  const pageH = pdf.internal.pageSize.getHeight();
  let drawn = 0;

  pdf.setFont('Cairo', 'bold');
  pdf.setFontSize(20);
  pdf.setTextColor(...INK);
  const titleLines = pdf.splitTextToSize(title, pageW - MARGIN * 2).slice(0, 2) as string[];
  titleLines.forEach((line, i) => pdf.text(line, pageW / 2, MARGIN + 18 + i * 24, { align: 'center' }));
  const headerBottom = MARGIN + 18 + (titleLines.length - 1) * 24;

  pdf.setFont('Cairo', 'normal');
  pdf.setFontSize(9);
  pdf.setTextColor(...MUTED);
  const stamp = new Date().toLocaleDateString('ar-EG-u-nu-latn', { year: 'numeric', month: 'long', day: 'numeric' });
  pdf.text(`Quiz Space · ${stamp}`, pageW / 2, headerBottom + 20, { align: 'center' });
  if (spec.unit) pdf.text(`الوحدة: ${spec.unit}`, pageW / 2, headerBottom + 34, { align: 'center' });

  const legendTop = headerBottom + (spec.unit ? 48 : 36);
  if (spec.kind !== 'pie' && spec.series.length > 1) {
    pdf.setFontSize(9);
    let x = MARGIN;
    spec.series.forEach((series, i) => {
      const color = PALETTE[i % PALETTE.length];
      pdf.setFillColor(...color);
      pdf.rect(x, legendTop - 7, 9, 9, 'F');
      pdf.setTextColor(...INK);
      pdf.text(series.name, x + 14, legendTop + 1);
      x += 14 + pdf.getTextWidth(series.name) + 18;
    });
  }

  if (spec.kind === 'pie') {
    const values = spec.series[0].values;
    const total = values.reduce((sum, value) => sum + value, 0);
    const cx = pageW / 2;
    const cy = legendTop + 200;
    const radius = Math.min(170, (pageW - MARGIN * 2) / 2 - 40);
    let angle = -Math.PI / 2;
    values.forEach((value, i) => {
      const sweep = (value / total) * Math.PI * 2;
      const color = PALETTE[i % PALETTE.length];
      const steps = Math.max(10, Math.ceil(sweep / 0.08));
      const points: Array<[number, number]> = [];
      for (let step = 0; step <= steps; step += 1) {
        const a = angle + (sweep * step) / steps;
        points.push([cx + radius * Math.cos(a), cy + radius * Math.sin(a)]);
      }
      // A filled polygon: the centre, then the arc, then back to the centre.
      const path: number[][] = [[points[0][0] - cx, points[0][1] - cy]];
      for (let p = 1; p < points.length; p += 1) {
        path.push([points[p][0] - points[p - 1][0], points[p][1] - points[p - 1][1]]);
      }
      pdf.setFillColor(...color);
      pdf.lines(path, cx, cy, [1, 1], 'F', true);
      if (value > 0) drawn += 1;
      // The slice's share, printed outside the circle.
      const mid = angle + sweep / 2;
      const share = `${Math.round((value / total) * 100)}%`;
      pdf.setFontSize(9);
      pdf.setTextColor(...MUTED);
      pdf.text(share, cx + (radius + 18) * Math.cos(mid), cy + (radius + 18) * Math.sin(mid) + 3, { align: 'center' });
      angle += sweep;
    });
    // A legend in reading order: down each column, left column first, so the slice order stays the reader's order.
    const columns = spec.labels.length > 10 ? 2 : 1;
    const perColumn = Math.ceil(spec.labels.length / columns);
    spec.labels.forEach((label, i) => {
      const column = Math.floor(i / perColumn);
      const x = MARGIN + 10 + column * ((pageW - MARGIN * 2) / 2);
      const y = cy + radius + 40 + (i % perColumn) * 18;
      pdf.setFillColor(...PALETTE[i % PALETTE.length]);
      pdf.rect(x, y - 8, 9, 9, 'F');
      pdf.setTextColor(...INK);
      pdf.setFontSize(9);
      pdf.text(`${label} — ${numberText(spec.series[0].values[i])}`, x + 14, y);
    });
  } else {
    const plotLeft = MARGIN + 40;
    const plotRight = pageW - MARGIN;
    const plotTop = legendTop + 26;
    const plotBottom = pageH - 96;
    const max = Math.max(...spec.series.flatMap((series) => series.values), 0);
    const { top, values: ticks } = axisTicks(max);
    const yOf = (value: number) => plotBottom - (value / top) * (plotBottom - plotTop);

    pdf.setLineWidth(0.6);
    ticks.forEach((tick) => {
      const y = yOf(tick);
      pdf.setDrawColor(...GRID);
      pdf.line(plotLeft, y, plotRight, y);
      pdf.setFontSize(8);
      pdf.setTextColor(...MUTED);
      pdf.text(numberText(tick), plotLeft - 8, y + 3, { align: 'right' });
      drawn += 1;
    });
    pdf.setDrawColor(...MUTED);
    pdf.setLineWidth(1);
    pdf.line(plotLeft, plotTop, plotLeft, plotBottom);
    pdf.line(plotLeft, plotBottom, plotRight, plotBottom);

    const count = spec.labels.length;
    const slot = (plotRight - plotLeft) / count;
    // Arabic reads right to left, so the first category sits at the right edge: category i takes slot count-1-i.
    // Every mark that belongs to a category uses this same slot, so a bar never leaves its own label.
    const slotOf = (i: number) => count - 1 - i;
    const labelSize = count > 10 ? 7 : 9;
    pdf.setFontSize(labelSize);
    spec.labels.forEach((label, i) => {
      const text = label.length > 14 ? `${label.slice(0, 13)}…` : label;
      pdf.setTextColor(...INK);
      pdf.text(text, plotLeft + slot * (slotOf(i) + 0.5), plotBottom + 14, { align: 'center' });
      drawn += 1;
    });

    if (spec.kind === 'bar') {
      const barWidth = Math.max(2, (slot * 0.7) / spec.series.length);
      spec.series.forEach((series, s) => {
        series.values.forEach((value, i) => {
          const height = Math.max(0, plotBottom - yOf(value));
          const x = plotLeft + slot * slotOf(i) + slot * 0.15 + barWidth * s;
          pdf.setFillColor(...PALETTE[s % PALETTE.length]);
          if (height > 0) { pdf.rect(x, yOf(value), barWidth, height, 'F'); drawn += 1; }
          if (value !== 0 && spec.series.length === 1) {
            pdf.setFontSize(7);
            pdf.setTextColor(...MUTED);
            pdf.text(numberText(value), x + barWidth / 2, yOf(value) - 4, { align: 'center' });
          }
        });
      });
    } else {
      spec.series.forEach((series, s) => {
        const color = PALETTE[s % PALETTE.length];
        pdf.setDrawColor(...color);
        pdf.setFillColor(...color);
        pdf.setLineWidth(1.8);
        const points = series.values.map((value, i) => [plotLeft + slot * (slotOf(i) + 0.5), yOf(value)] as [number, number]);
        for (let p = 1; p < points.length; p += 1) {
          pdf.line(points[p - 1][0], points[p - 1][1], points[p][0], points[p][1]);
          drawn += 1;
        }
        points.forEach(([x, y]) => { pdf.circle(x, y, 2.4, 'F'); drawn += 1; });
      });
    }
  }

  // Self-review: a chart with no marks drawn is not a chart, whatever the title says.
  if (drawn < 2) throw new ChartReviewError(drawn);
  if (pdf.getNumberOfPages() < 1) throw new ChartReviewError(drawn);
  return pdf.output('blob');
}
