/**
 * Story card renderer.
 *
 * The achievement card is drawn directly on a 1080x1920 canvas so that what the
 * user sees in the modal is exactly the PNG that gets exported. Nothing here
 * rasterises the DOM, so it does not depend on how a browser resolves modern
 * CSS colour functions (oklch / color-mix) and it behaves the same in Chrome
 * and Firefox.
 */

import { SITE_URL } from './siteUrl';

export const STORY_CARD_WIDTH = 1080;
export const STORY_CARD_HEIGHT = 1920;

const assetBase = (import.meta.env.BASE_URL || '/').replace(/\/?$/, '/');

export const STORY_CARD_LOGO_URL = `${assetBase}brand/marks/qs-trace-dark-512.png`;

/** The address printed on the card: the host the site actually answers on. */
export const STORY_CARD_SITE_LABEL = (() => {
  try {
    return new URL(SITE_URL).host;
  } catch {
    return 'www.quiz-space.live';
  }
})();

export interface StoryCardBackground {
  id: string;
  labelAr: string;
  labelEn: string;
  url: string;
}

export const STORY_CARD_BACKGROUNDS: StoryCardBackground[] = [
  {
    id: 'lattice',
    labelAr: 'زخرفة النجوم',
    labelEn: 'Star lattice',
    url: `${assetBase}cards/story-bg-lattice.webp`,
  },
  {
    id: 'crescent',
    labelAr: 'ليلة الهلال',
    labelEn: 'Crescent night',
    url: `${assetBase}cards/story-bg-crescent.webp`,
  },
  {
    id: 'silk',
    labelAr: 'أمواج',
    labelEn: 'Silk waves',
    url: `${assetBase}cards/story-bg-silk.webp`,
  },
  {
    id: 'grid',
    labelAr: 'شبكة هندسية',
    labelEn: 'Geometry grid',
    url: `${assetBase}cards/story-bg-starfield.webp`,
  },
];

const INK = '#FCF6EE';
const TEAL = '#2AC3BB';
const TEAL_DEEP = '#007472';
const AMBER = '#EE8361';
const MUTED = '#8BAEAD';
const PAD = 84;
const BODY_FONT = '"Cairo", "Inter", system-ui, sans-serif';
const DISPLAY_FONT = '"Space Grotesk", "Cairo", "Inter", sans-serif';
const MONO_FONT = '"JetBrains Mono", ui-monospace, monospace';


export interface StoryCardRenderOptions {
  userName: string;
  quizTitle: string;
  score: number;
  /** While an essay waits for grading, the card states the result is pending instead of a total. */
  pending?: boolean;
  /** Questions with a final verdict, so the pending card can report against them. */
  objectiveTotal?: number;
  totalQuestions: number;
  lang?: 'ar' | 'en';
  background?: HTMLImageElement | null;
  photo?: HTMLImageElement | null;
  logo?: HTMLImageElement | null;
  frame?: HTMLImageElement | null;
}

/** Load an image for canvas drawing. Returns null instead of rejecting. */
export function loadCardImage(url: string, crossOrigin = true): Promise<HTMLImageElement | null> {
  if (!url) return Promise.resolve(null);
  return new Promise((resolve) => {
    const img = new Image();
    if (crossOrigin) img.crossOrigin = 'anonymous';
    img.onload = () => resolve(img);
    img.onerror = () => resolve(null);
    img.src = url;
  });
}

/** Canvas text needs the faces in memory before the first draw, or it falls back. */
export async function prepareStoryCardFonts(): Promise<void> {
  if (typeof document === 'undefined' || !document.fonts) return;
  const wanted = [
    '900 62px Cairo',
    '700 38px Cairo',
    '600 36px Cairo',
    '900 46px "Space Grotesk"',
    '500 32px "JetBrains Mono"',
  ];
  try {
    await Promise.all(wanted.map((font) => document.fonts.load(font)));
    await document.fonts.ready;
  } catch {
    /* drawing still works with the fallback stack */
  }
}

function roundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  width: number,
  height: number,
  radius: number,
) {
  const r = Math.min(radius, width / 2, height / 2);
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.lineTo(x + width - r, y);
  ctx.quadraticCurveTo(x + width, y, x + width, y + r);
  ctx.lineTo(x + width, y + height - r);
  ctx.quadraticCurveTo(x + width, y + height, x + width - r, y + height);
  ctx.lineTo(x + r, y + height);
  ctx.quadraticCurveTo(x, y + height, x, y + height - r);
  ctx.lineTo(x, y + r);
  ctx.quadraticCurveTo(x, y, x + r, y);
  ctx.closePath();
}

function drawCoverImage(
  ctx: CanvasRenderingContext2D,
  img: HTMLImageElement,
  x: number,
  y: number,
  width: number,
  height: number,
) {
  const iw = img.naturalWidth || img.width;
  const ih = img.naturalHeight || img.height;
  if (!iw || !ih) return;
  const scale = Math.max(width / iw, height / ih);
  const dw = iw * scale;
  const dh = ih * scale;
  ctx.drawImage(img, x + (width - dw) / 2, y + (height - dh) / 2, dw, dh);
}

function fitText(ctx: CanvasRenderingContext2D, text: string, maxWidth: number): string {
  const value = String(text || '');
  if (ctx.measureText(value).width <= maxWidth) return value;
  let cut = value;
  while (cut.length > 1 && ctx.measureText(`${cut}…`).width > maxWidth) {
    cut = cut.slice(0, -1);
  }
  return `${cut}…`;
}

function drawStar(
  ctx: CanvasRenderingContext2D,
  cx: number,
  cy: number,
  outer: number,
  inner: number,
) {
  ctx.beginPath();
  for (let i = 0; i < 10; i += 1) {
    const radius = i % 2 === 0 ? outer : inner;
    const angle = (Math.PI / 5) * i - Math.PI / 2;
    const px = cx + Math.cos(angle) * radius;
    const py = cy + Math.sin(angle) * radius;
    if (i === 0) ctx.moveTo(px, py);
    else ctx.lineTo(px, py);
  }
  ctx.closePath();
}

export function drawStoryCard(canvas: HTMLCanvasElement, options: StoryCardRenderOptions): void {
  const isAr = (options.lang || 'ar') === 'ar';
  if (canvas.width !== STORY_CARD_WIDTH) canvas.width = STORY_CARD_WIDTH;
  if (canvas.height !== STORY_CARD_HEIGHT) canvas.height = STORY_CARD_HEIGHT;

  const ctx = canvas.getContext('2d');
  if (!ctx) return;

  const W = STORY_CARD_WIDTH;
  const H = STORY_CARD_HEIGHT;
  const total = Math.max(0, Math.round(options.totalQuestions || 0));
  const score = Math.max(0, Math.round(options.score || 0));
  const pending = Boolean(options.pending);
  const percentage = total > 0 ? Math.round((score / total) * 100) : 0;
  const name = (options.userName || '').trim() || (isAr ? 'طالب' : 'Student');
  const quizTitle = (options.quizTitle || '').trim();

  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, W, H);
  ctx.direction = isAr ? 'rtl' : 'ltr';
  ctx.textBaseline = 'alphabetic';

  // 1. Background: the chosen artwork, or the brand gradient when it has not loaded.
  if (options.background) {
    drawCoverImage(ctx, options.background, 0, 0, W, H);
  } else {
    const fallback = ctx.createLinearGradient(0, 0, 0, H);
    fallback.addColorStop(0, '#031717');
    fallback.addColorStop(0.55, '#072424');
    fallback.addColorStop(1, '#010b0b');
    ctx.fillStyle = fallback;
    ctx.fillRect(0, 0, W, H);
  }

  // 2. Scrim so the text stays readable on every background.
  const scrim = ctx.createLinearGradient(0, 0, 0, H);
  scrim.addColorStop(0, 'rgba(3,23,23,0.84)');
  scrim.addColorStop(0.26, 'rgba(3,23,23,0.32)');
  scrim.addColorStop(0.5, 'rgba(2,16,16,0.36)');
  scrim.addColorStop(0.74, 'rgba(2,14,14,0.64)');
  scrim.addColorStop(1, 'rgba(1,10,10,0.92)');
  ctx.fillStyle = scrim;
  ctx.fillRect(0, 0, W, H);

  // Warm and teal ambient glows, the same pair the rest of the site uses.
  const glowTop = ctx.createRadialGradient(W - 60, 40, 0, W - 60, 40, 620);
  glowTop.addColorStop(0, 'rgba(0,116,114,0.45)');
  glowTop.addColorStop(1, 'rgba(0,116,114,0)');
  ctx.fillStyle = glowTop;
  ctx.fillRect(0, 0, W, H);

  const glowBottom = ctx.createRadialGradient(80, H - 60, 0, 80, H - 60, 640);
  glowBottom.addColorStop(0, 'rgba(238,131,97,0.22)');
  glowBottom.addColorStop(1, 'rgba(238,131,97,0)');
  ctx.fillStyle = glowBottom;
  ctx.fillRect(0, 0, W, H);

  // 3. Brand bar: mark + wordmark on the reading-start side, achievement pill opposite.
  const logoSize = 100;
  const logoX = isAr ? W - PAD - logoSize : PAD;
  if (options.logo) {
    ctx.drawImage(options.logo, logoX, 108, logoSize, logoSize);
  }
  const wordmarkRight = isAr ? logoX - 24 : logoX + logoSize + 24;
  const wordmarkAlign: CanvasTextAlign = isAr ? 'right' : 'left';
  ctx.textAlign = wordmarkAlign;
  ctx.font = `900 46px ${DISPLAY_FONT}`;
  const spaceWord = 'Space';
  const quizWord = 'Quiz';
  const spaceWidth = ctx.measureText(spaceWord).width;
  const gapWidth = ctx.measureText(' ').width;
  ctx.fillStyle = TEAL;
  ctx.fillText(spaceWord, wordmarkRight, 174);
  ctx.fillStyle = INK;
  ctx.fillText(
    quizWord,
    isAr ? wordmarkRight - spaceWidth - gapWidth : wordmarkRight + spaceWidth + gapWidth,
    174,
  );

  const pillText = isAr ? 'إنجاز جديد' : 'NEW ACHIEVEMENT';
  ctx.font = `900 34px ${BODY_FONT}`;
  const pillTextWidth = ctx.measureText(pillText).width;
  const pillW = pillTextWidth + 64;
  const pillH = 70;
  const pillX = isAr ? PAD : W - PAD - pillW;
  roundedRect(ctx, pillX, 123, pillW, pillH, pillH / 2);
  ctx.fillStyle = 'rgba(238,131,97,0.16)';
  ctx.fill();
  ctx.strokeStyle = 'rgba(238,131,97,0.42)';
  ctx.lineWidth = 2;
  ctx.stroke();
  ctx.fillStyle = AMBER;
  ctx.textAlign = 'center';
  ctx.fillText(pillText, pillX + pillW / 2, 171);

  ctx.beginPath();
  ctx.moveTo(PAD, 250);
  ctx.lineTo(W - PAD, 250);
  ctx.strokeStyle = 'rgba(42,195,187,0.2)';
  ctx.lineWidth = 2;
  ctx.stroke();

  // 4. Identity: the user's own photo (letter avatar when there is none).
  const cx = W / 2;
  const cy = 800;
  const radius = 148;

  const halo = ctx.createRadialGradient(cx, cy, radius * 0.6, cx, cy, radius * 2.1);
  halo.addColorStop(0, 'rgba(42,195,187,0.28)');
  halo.addColorStop(1, 'rgba(42,195,187,0)');
  ctx.fillStyle = halo;
  ctx.beginPath();
  ctx.arc(cx, cy, radius * 2.1, 0, Math.PI * 2);
  ctx.fill();

  ctx.beginPath();
  ctx.arc(cx, cy, radius + 14, 0, Math.PI * 2);
  ctx.strokeStyle = 'rgba(42,195,187,0.28)';
  ctx.lineWidth = 4;
  ctx.stroke();

  ctx.beginPath();
  ctx.arc(cx, cy, radius, 0, Math.PI * 2);
  ctx.fillStyle = TEAL_DEEP;
  ctx.fill();

  ctx.save();
  ctx.beginPath();
  ctx.arc(cx, cy, radius, 0, Math.PI * 2);
  ctx.clip();
  if (options.photo) {
    drawCoverImage(ctx, options.photo, cx - radius, cy - radius, radius * 2, radius * 2);
  } else {
    const initial = (name[0] || (isAr ? 'ط' : 'U')).toUpperCase();
    ctx.fillStyle = INK;
    ctx.font = `900 132px ${BODY_FONT}`;
    ctx.textAlign = 'center';
    ctx.fillText(initial, cx, cy + 48);
  }
  ctx.restore();

  ctx.beginPath();
  ctx.arc(cx, cy, radius, 0, Math.PI * 2);
  ctx.strokeStyle = 'rgba(42,195,187,0.75)';
  ctx.lineWidth = 6;
  ctx.stroke();

  if (options.frame) {
    const frameSize = radius * 2 * 1.35;
    ctx.drawImage(options.frame, cx - frameSize / 2, cy - frameSize / 2, frameSize, frameSize);
  }

  // 5. Name and the quiz it was earned on.
  ctx.textAlign = 'center';
  ctx.fillStyle = INK;
  ctx.font = `900 62px ${BODY_FONT}`;
  ctx.fillText(fitText(ctx, name, 880), cx, 1052);

  if (quizTitle) {
    ctx.fillStyle = MUTED;
    ctx.font = `600 38px ${BODY_FONT}`;
    ctx.fillText(fitText(ctx, quizTitle, 860), cx, 1122);
  }

  // 6. Score block.
  const blockW = 660;
  const blockH = 300;
  const blockX = (W - blockW) / 2;
  const blockY = 1200;
  roundedRect(ctx, blockX, blockY, blockW, blockH, 52);
  ctx.fillStyle = 'rgba(0,116,114,0.34)';
  ctx.fill();
  ctx.strokeStyle = 'rgba(42,195,187,0.5)';
  ctx.lineWidth = 3;
  ctx.stroke();

  const scoreGradient = ctx.createLinearGradient(blockX + 120, blockY + 40, blockX + blockW - 120, blockY + 190);
  scoreGradient.addColorStop(0, TEAL);
  scoreGradient.addColorStop(0.5, INK);
  scoreGradient.addColorStop(1, AMBER);
  ctx.fillStyle = scoreGradient;
  // A pending result prints words, not a number: a share card claiming a percentage on a quiz nobody
  // has graded yet is the same lie as the printed report. The words are fitted to the block so they
  // cannot run off the card the way a fixed 168px line would.
  if (pending) {
    const headline = isAr ? 'النتيجة قيد التصحيح' : 'Result pending grading';
    let size = 96;
    do {
      ctx.font = `900 ${size}px ${DISPLAY_FONT}`;
      size -= 6;
    } while (ctx.measureText(headline).width > blockW - 90 && size > 36);
    ctx.fillText(headline, cx, blockY + 170);
  } else {
    ctx.font = `900 168px ${DISPLAY_FONT}`;
    // Isolated too, so the percent sign cannot be pushed to the front of the number.
    ctx.fillText(`\u2066${percentage}%\u2069`, cx, blockY + 182);
  }

  ctx.fillStyle = MUTED;
  ctx.font = `700 36px ${BODY_FONT}`;
  // The numbers are isolated so RTL order cannot flip "0 / 3" into "3 / 0".
  const scoreLine = pending
    ? (isAr
        ? `\u2066${score} / ${Math.max(0, Math.round(options.objectiveTotal ?? total))}\u2069 في الجزء الموضوعي`
        : `\u2066${score} / ${Math.max(0, Math.round(options.objectiveTotal ?? total))}\u2069 in the objective part`)
    : (isAr
        ? `\u2066${score} / ${total}\u2069 إجابات صحيحة`
        : `${score} / ${total} correct answers`);
  ctx.fillText(scoreLine, cx, blockY + 252);

  // 7. Footer: the site link and the verification message.
  ctx.beginPath();
  ctx.moveTo(PAD, 1660);
  ctx.lineTo(W - PAD, 1660);
  ctx.strokeStyle = 'rgba(42,195,187,0.18)';
  ctx.lineWidth = 2;
  ctx.stroke();

  const footerMessage = isAr ? 'تم الاختبار عبر كوزمو الذكي' : 'Verified with Cosmo AI';
  ctx.font = `700 34px ${BODY_FONT}`;
  const starRadius = 17;
  const starGap = 14;
  if (isAr) {
    ctx.fillStyle = TEAL;
    drawStar(ctx, W - PAD - starRadius, 1736, starRadius, starRadius * 0.45);
    ctx.fill();
    ctx.fillStyle = MUTED;
    ctx.textAlign = 'right';
    ctx.fillText(footerMessage, W - PAD - starRadius * 2 - starGap, 1748);
  } else {
    ctx.fillStyle = TEAL;
    drawStar(ctx, PAD + starRadius, 1736, starRadius, starRadius * 0.45);
    ctx.fill();
    ctx.fillStyle = MUTED;
    ctx.textAlign = 'left';
    ctx.fillText(footerMessage, PAD + starRadius * 2 + starGap, 1748);
  }

  ctx.fillStyle = 'rgba(252,246,238,0.72)';
  ctx.font = `500 32px ${MONO_FONT}`;
  ctx.textAlign = isAr ? 'left' : 'right';
  ctx.fillText(STORY_CARD_SITE_LABEL, isAr ? PAD : W - PAD, 1748);
}
