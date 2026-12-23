import { PDFDocument, StandardFonts } from 'pdf-lib';
import { describe, expect, it } from 'vitest';
import {
  attachPdfFigures,
  encodePng,
  extractPdfFigures,
  figureOwner,
  questionStartNumber,
  sequenceStarts,
} from './pdfFigures';

async function paperWithFigure(): Promise<Uint8Array> {
  const pdf = await PDFDocument.create();
  const font = await pdf.embedFont(StandardFonts.Helvetica);
  const red = await encodePng(4, 4, new Uint8Array(4 * 4 * 3).fill(200), 2);
  const image = await pdf.embedPng(red!.png);
  const page = pdf.addPage([595, 842]);
  const line = (text: string, y: number) => page.drawText(text, { x: 60, y, size: 12, font });
  line('1. What is the capital of France?', 780);
  line('A. Paris', 760);
  line('B. Rome', 742);
  line('2. What is the name of the apparatus shown in the figure?', 700);
  page.drawImage(image, { x: 150, y: 520, width: 300, height: 150 });
  line('A. Kymograph', 500);
  line('B. Glucometer', 482);
  line('3. Which hormone lowers blood glucose?', 430);
  line('A. Insulin', 410);
  line('B. Adrenaline', 392);
  return pdf.save();
}

describe('questionStartNumber', () => {
  it('reads numbered stems and refuses key rows', () => {
    expect(questionStartNumber('22. What is the name of the apparatus shown?')).toBe(22);
    expect(questionStartNumber('١٢) ما اسم الجهاز في الشكل؟')).toBe(12);
    expect(questionStartNumber('1 D 12 C 23 B')).toBeNull();
    expect(questionStartNumber('Answer: B.')).toBeNull();
  });
});

describe('sequenceStarts and figureOwner', () => {
  it('numbered options do not steal the figure from their question', () => {
    const starts = sequenceStarts([
      { page: 1, y: 780, paperNumber: 1 },
      { page: 1, y: 760, paperNumber: 1 },
      { page: 1, y: 742, paperNumber: 2 },
      { page: 1, y: 700, paperNumber: 2 },
      { page: 1, y: 430, paperNumber: 3 },
    ]);
    expect(starts.map(start => start.paperNumber)).toEqual([1, 2, 3]);
    expect(figureOwner(starts, { page: 1, centreY: 595 })).toBe(2);
    expect(figureOwner(starts, { page: 1, centreY: 800 })).toBeNull();
  });
});

describe('extractPdfFigures', () => {
  it('gives the figure to the question it is printed inside', async () => {
    const figures = await extractPdfFigures(await paperWithFigure());
    expect(figures).toHaveLength(1);
    expect(figures[0].paperNumber).toBe(2);
    expect(figures[0].png.subarray(0, 4)).toEqual(new Uint8Array([137, 80, 78, 71]));
  });

  it('attaches the figure to the extracted row and leaves bare rows bare', async () => {
    const questions: any[] = [
      { number: 1, text: 'What is the capital of France?', options: ['Paris', 'Rome'] },
      { number: 2, text: 'What is the name of the apparatus shown in the figure?', options: ['Kymograph', 'Glucometer'] },
      { number: 3, text: 'Which hormone lowers blood glucose?', options: ['Insulin', 'Adrenaline'] },
    ];
    const { attached } = await attachPdfFigures(
      questions, await paperWithFigure(),
      { SUPABASE_URL: 'https://example.supabase.co' }, 'user-1', 'job-1',
    );
    expect(attached).toBe(1);
    expect(questions[0].imageUrl).toBeUndefined();
    expect(questions[1].imageUrl).toMatch(/^data:image\/png;base64,/);
    expect(questions[2].imageUrl).toBeUndefined();
  });
});

describe('encodePng', () => {
  it('encodes RGB pixels as a PNG', async () => {
    const encoded = await encodePng(2, 1, new Uint8Array([255, 0, 0, 0, 255, 0]), 2);
    expect(encoded?.width).toBe(2);
    expect(encoded?.png.subarray(1, 4)).toEqual(new Uint8Array([80, 78, 71]));
  });
});
