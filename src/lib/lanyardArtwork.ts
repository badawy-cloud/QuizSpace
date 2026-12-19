/**
 * Draws the VIP lanyard card textures (front, back, strap) for a profile.
 * Adapted from the owner's portfolio card: gold foil frame, photo window,
 * profile QR on the back. Colors are fixed hex values so the card looks the
 * same in light and dark themes.
 */
export interface LanyardArtwork {
  front: string;
  back: string;
  strap: string;
  cardColor: string;
  strapColor: string;
}

export interface LanyardCopy {
  name: string;
  role: string;
  level: string;
  scan: string;
  profileUrl: string;
  host: string;
}

const PAPER = '#0f2f33';
const DEPTH = '#08191c';
const INK = '#f6f1e6';
const MUTED = '#9db8b4';
const FOIL = '#c9a24a';
const FOIL_HI = '#f5e3ad';
const QR_PAPER = '#fbf9f3';
const QR_INK = '#08191c';
const FONT = '"Cairo", "Tajawal", system-ui, sans-serif';

function loadImage(url: string): Promise<HTMLImageElement | null> {
  return new Promise((resolve) => {
    if (!url) return resolve(null);
    const image = new Image();
    image.crossOrigin = 'anonymous';
    image.onload = () => resolve(image);
    image.onerror = () => resolve(null);
    image.src = url;
  });
}

export async function buildLanyardArtwork(photoUrl: string, copy: LanyardCopy): Promise<LanyardArtwork> {
  const [image, QR] = await Promise.all([loadImage(photoUrl), import('qrcode')]);
  try { await document.fonts?.ready; } catch { /* ignore */ }

  const create = (width: number, height: number) => {
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    const context = canvas.getContext('2d');
    if (!context) throw new Error('Canvas unavailable');
    return { canvas, context };
  };
  const { canvas: front, context: f } = create(640, 900);
  const { canvas: back, context: b } = create(640, 900);
  const { canvas: strap, context: s } = create(768, 128);

  const qr = document.createElement('canvas');
  await QR.toCanvas(qr, copy.profileUrl, {
    width: 380,
    margin: 4,
    errorCorrectionLevel: 'M',
    color: { dark: QR_INK, light: QR_PAPER },
  });

  const text = (ctx: CanvasRenderingContext2D, value: string, y: number, size: number, color = INK) => {
    ctx.textAlign = 'center';
    ctx.fillStyle = color;
    let fontSize = size;
    ctx.font = `700 ${fontSize}px ${FONT}`;
    while (ctx.measureText(value).width > 552 && fontSize > 16) {
      fontSize -= 1;
      ctx.font = `700 ${fontSize}px ${FONT}`;
    }
    ctx.fillText(value, 320, y);
  };
  const foil = (ctx: CanvasRenderingContext2D) => {
    const gradient = ctx.createLinearGradient(0, 0, 640, 900);
    gradient.addColorStop(0, FOIL);
    gradient.addColorStop(0.36, FOIL_HI);
    gradient.addColorStop(0.6, FOIL);
    gradient.addColorStop(1, FOIL_HI);
    return gradient;
  };
  const frame = (ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, radius: number, line: number) => {
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, radius);
    ctx.strokeStyle = foil(ctx);
    ctx.lineWidth = line;
    ctx.stroke();
  };

  for (const ctx of [f, b]) {
    const surface = ctx.createLinearGradient(0, 0, 640, 900);
    surface.addColorStop(0, PAPER);
    surface.addColorStop(1, DEPTH);
    ctx.fillStyle = surface;
    ctx.fillRect(0, 0, 640, 900);
    frame(ctx, 15, 15, 610, 870, 20, 4);
    ctx.globalAlpha = 0.35;
    frame(ctx, 25, 25, 590, 850, 14, 1);
    ctx.globalAlpha = 1;
    ctx.fillStyle = foil(ctx);
    ctx.font = `800 34px ${FONT}`;
    ctx.textAlign = 'left';
    ctx.fillText('QS', 56, 130);
    ctx.textAlign = 'right';
    ctx.font = `700 22px ${FONT}`;
    ctx.fillText('VIP', 584, 126);
  }

  // Photo window (or initial letter when the photo cannot be read).
  frame(f, 54, 160, 532, 392, 12, 2);
  f.save();
  f.beginPath();
  f.roundRect(60, 166, 520, 380, 8);
  f.clip();
  if (image && image.width > 0) {
    const scale = Math.max(520 / image.width, 380 / image.height);
    f.drawImage(image, 320 - (image.width * scale) / 2, 356 - (image.height * scale) / 2, image.width * scale, image.height * scale);
  } else {
    f.fillStyle = '#12474b';
    f.fillRect(60, 166, 520, 380);
    f.fillStyle = FOIL_HI;
    f.font = `800 190px ${FONT}`;
    f.textAlign = 'center';
    f.fillText((copy.name.trim()[0] || 'Q').toUpperCase(), 320, 410);
  }
  f.restore();

  text(f, copy.name, 622, 43);
  text(f, copy.role, 672, 26, MUTED);
  f.beginPath();
  f.moveTo(248, 716);
  f.lineTo(392, 716);
  f.strokeStyle = foil(f);
  f.lineWidth = 2;
  f.stroke();
  text(f, 'QUIZ SPACE', 770, 32, FOIL);
  text(f, copy.level, 822, 23, MUTED);

  text(b, copy.name, 190, 39);
  text(b, copy.role, 231, 25, MUTED);
  frame(b, 110, 269, 420, 420, 14, 2);
  b.fillStyle = QR_PAPER;
  b.beginPath();
  b.roundRect(118, 277, 404, 404, 8);
  b.fill();
  b.drawImage(qr, 130, 289, 380, 380);
  text(b, copy.scan, 729, 27, FOIL);
  text(b, copy.host, 790, 24, MUTED);

  s.fillStyle = PAPER;
  s.fillRect(0, 0, 768, 128);
  s.fillStyle = FOIL;
  s.fillRect(0, 7, 768, 2);
  s.fillRect(0, 119, 768, 2);
  s.font = `700 28px ${FONT}`;
  s.textAlign = 'center';
  s.fillText('QS  ·  QUIZ SPACE  ·  VIP', 384, 75);

  return {
    front: front.toDataURL('image/webp', 0.92),
    back: back.toDataURL('image/webp', 1),
    strap: strap.toDataURL('image/webp', 0.92),
    cardColor: PAPER,
    strapColor: PAPER,
  };
}
