/**
 * Questions as designed page images + one PDF (owner order 2026-12-28).
 * Deterministic template rendering on canvas: the question text is drawn
 * exactly as supplied (never AI-image text), Arabic RTL / English LTR by
 * content, with a coloured header, light shapes/icons and numbering.
 */
export interface DesignedQuestion { text: string; options?: string[]; answer?: string }
export interface QuestionPagesSpec { title: string; questions: DesignedQuestion[]; includeAnswers: boolean }

export const QUESTIONS_PER_PAGE = 4;

export function paginateQuestions(questions: DesignedQuestion[], perPage = QUESTIONS_PER_PAGE): DesignedQuestion[][] {
  const pages: DesignedQuestion[][] = [];
  for (let i = 0; i < questions.length; i += perPage) pages.push(questions.slice(i, i + perPage));
  return pages.length ? pages : [[]];
}

export const isArabicText = (text: string) => /[\u0600-\u06FF]/.test(text || '');

/** Wrap by words to a max character budget (canvas measuring refines at draw time). */
export function wrapLines(text: string, maxChars = 52): string[] {
  const words = String(text || '').split(/\s+/).filter(Boolean);
  const lines: string[] = [];
  let line = '';
  for (const word of words) {
    if (line && (line + ' ' + word).length > maxChars) { lines.push(line); line = word; }
    else line = line ? `${line} ${word}` : word;
  }
  if (line) lines.push(line);
  return lines.length ? lines : [''];
}

const W = 1080;
const H = 1350;

function drawPage(spec: QuestionPagesSpec, pageQuestions: DesignedQuestion[], pageIndex: number, pageCount: number, startNumber: number): HTMLCanvasElement {
  const canvas = document.createElement('canvas');
  canvas.width = W; canvas.height = H;
  const ctx = canvas.getContext('2d')!;
  const rtl = isArabicText(spec.title + pageQuestions.map(q => q.text).join(' '));
  // Background + light drawings
  ctx.fillStyle = '#FFF9F0'; ctx.fillRect(0, 0, W, H);
  ctx.fillStyle = '#0F766E'; ctx.fillRect(0, 0, W, 190);
  ctx.fillStyle = '#F97316'; ctx.fillRect(0, 190, W, 14);
  ctx.globalAlpha = 0.16; ctx.fillStyle = '#2AC3BB';
  for (const [x, y, r] of [[90, 1180, 130], [990, 300, 90], [950, 1220, 60]] as const) {
    ctx.beginPath(); ctx.arc(x, y, r, 0, Math.PI * 2); ctx.fill();
  }
  ctx.globalAlpha = 1;
  // Header: title + page
  ctx.fillStyle = '#FFFFFF';
  ctx.font = 'bold 54px system-ui, sans-serif';
  ctx.direction = rtl ? 'rtl' : 'ltr';
  ctx.textAlign = rtl ? 'right' : 'left';
  ctx.fillText(spec.title.slice(0, 60), rtl ? W - 64 : 64, 112, W - 220);
  ctx.font = '600 34px system-ui, sans-serif';
  ctx.fillText(rtl ? `صفحة ${pageIndex + 1} من ${pageCount}` : `Page ${pageIndex + 1} of ${pageCount}`, rtl ? W - 64 : 64, 162);
  ctx.font = '72px system-ui, sans-serif'; ctx.textAlign = rtl ? 'left' : 'right';
  ctx.fillText('✏️', rtl ? 64 : W - 64, 118);

  let y = 290;
  pageQuestions.forEach((q, i) => {
    const num = startNumber + i + 1;
    // Card
    ctx.fillStyle = '#FFFFFF';
    ctx.strokeStyle = '#0F766E33'; ctx.lineWidth = 3;
    const cardH = 230;
    ctx.beginPath(); ctx.roundRect(56, y - 56, W - 112, cardH, 28); ctx.fill(); ctx.stroke();
    // Number badge
    ctx.fillStyle = '#F97316';
    ctx.beginPath(); ctx.arc(rtl ? W - 116 : 116, y - 8, 34, 0, Math.PI * 2); ctx.fill();
    ctx.fillStyle = '#FFFFFF'; ctx.font = 'bold 36px system-ui, sans-serif'; ctx.textAlign = 'center'; ctx.direction = 'ltr';
    ctx.fillText(String(num), rtl ? W - 116 : 116, y + 5);
    // Question text exact
    ctx.fillStyle = '#134E4A'; ctx.font = 'bold 40px system-ui, sans-serif';
    ctx.direction = isArabicText(q.text) ? 'rtl' : 'ltr';
    ctx.textAlign = ctx.direction === 'rtl' ? 'right' : 'left';
    const qx = ctx.direction === 'rtl' ? W - 176 : 176;
    wrapLines(q.text, 44).slice(0, 3).forEach((line, li) => ctx.fillText(line, qx, y + li * 50, W - 260));
    // Options
    ctx.font = '36px system-ui, sans-serif'; ctx.fillStyle = '#334155';
    (q.options || []).slice(0, 6).forEach((opt, oi) => {
      const oy = y + 118 + oi * 0; // options in two columns below when present
      void oy;
    });
    const opts = (q.options || []).slice(0, 4);
    opts.forEach((opt, oi) => {
      const col = oi % 2; const row = Math.floor(oi / 2);
      const ox = rtl ? W - 176 - col * 430 : 176 + col * 430;
      ctx.direction = isArabicText(opt) ? 'rtl' : 'ltr';
      ctx.textAlign = ctx.direction === 'rtl' ? 'right' : 'left';
      ctx.fillText(`${'ABCD'[oi]}) ${opt}`.slice(0, 34), ox, y + 122 + row * 48, 410);
    });
    y += cardH + 36;
  });
  ctx.fillStyle = '#0F766E'; ctx.font = '600 30px system-ui, sans-serif'; ctx.textAlign = 'center'; ctx.direction = rtl ? 'rtl' : 'ltr';
  ctx.fillText('Quiz Space · Cosmo', W / 2, H - 44);
  return canvas;
}

function drawAnswersPage(spec: QuestionPagesSpec): HTMLCanvasElement {
  const canvas = document.createElement('canvas');
  canvas.width = W; canvas.height = H;
  const ctx = canvas.getContext('2d')!;
  const rtl = isArabicText(spec.title);
  ctx.fillStyle = '#F0FDF9'; ctx.fillRect(0, 0, W, H);
  ctx.fillStyle = '#0F766E'; ctx.fillRect(0, 0, W, 190);
  ctx.fillStyle = '#F97316'; ctx.fillRect(0, 190, W, 14);
  ctx.fillStyle = '#FFFFFF'; ctx.font = 'bold 56px system-ui, sans-serif';
  ctx.direction = rtl ? 'rtl' : 'ltr'; ctx.textAlign = rtl ? 'right' : 'left';
  ctx.fillText(rtl ? 'الإجابات' : 'Answers', rtl ? W - 64 : 64, 118);
  ctx.font = '40px system-ui, sans-serif'; ctx.fillStyle = '#134E4A';
  spec.questions.slice(0, 24).forEach((q, i) => {
    const col = Math.floor(i / 12); const row = i % 12;
    const x = rtl ? W - 90 - col * 480 : 90 + col * 480;
    ctx.direction = isArabicText(q.answer || '') ? 'rtl' : 'ltr';
    ctx.textAlign = ctx.direction === 'rtl' ? 'right' : 'left';
    ctx.fillText(`${i + 1}. ${q.answer || '—'}`.slice(0, 36), x, 300 + row * 82, 440);
  });
  return canvas;
}

/** Render every page (questions, plus answers page when requested) as PNG data URLs. */
export function renderQuestionPageImages(spec: QuestionPagesSpec): string[] {
  const pages = paginateQuestions(spec.questions);
  const images = pages.map((page, i) => drawPage(spec, page, i, pages.length + (spec.includeAnswers ? 1 : 0), i * QUESTIONS_PER_PAGE).toDataURL('image/png'));
  if (spec.includeAnswers) images.push(drawAnswersPage(spec).toDataURL('image/png'));
  return images;
}

/** One PDF containing all designed pages. */
export async function buildQuestionPagesPdf(spec: QuestionPagesSpec): Promise<Blob> {
  const { jsPDF } = await import('jspdf');
  const images = renderQuestionPageImages(spec);
  const pdf = new jsPDF({ unit: 'px', format: [W, H], orientation: 'portrait' });
  images.forEach((img, i) => {
    if (i > 0) pdf.addPage([W, H], 'portrait');
    pdf.addImage(img, 'PNG', 0, 0, W, H);
  });
  return pdf.output('blob');
}
