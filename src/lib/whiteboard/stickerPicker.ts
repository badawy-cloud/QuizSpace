import { stickerFileForName } from './stickers';
import type { LessonStep, WhiteboardLesson, WhiteboardNode } from './lessonSchema';

/** [file, english name, arabic keywords] rows of public/whiteboard/stickers/library.json (OpenMoji, CC BY-SA 4.0). */
export type LibraryRow = [string, string, string];

export const normalizeArabic = (s: string) =>
  s.toLowerCase()
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[إأآٱ]/g, 'ا').replace(/ى/g, 'ي').replace(/ة/g, 'ه')
    .replace(/[^\u0621-\u064Aa-z0-9\s]/g, ' ');

const STOP = new Set(['في', 'من', 'على', 'الى', 'عن', 'هذا', 'هذه', 'ذلك', 'التي', 'الذي', 'هو', 'هي', 'ان', 'او', 'ثم', 'مع', 'كل', 'كان', 'يكون', 'لا', 'ما', 'هل', 'قد', 'بين', 'عند', 'اذا', 'لان', 'حتي', 'بعد', 'قبل', 'the', 'and', 'of', 'to', 'in', 'is', 'a']);

/** Token plus its stem without the Arabic definite article and common one-letter prefixes. */
export function tokenForms(token: string): string[] {
  const forms = new Set([token]);
  const strip = (t: string) => (t.startsWith('ال') && t.length > 4 ? t.slice(2) : t);
  const t1 = strip(token); forms.add(t1);
  if (/^[وبلفك]/.test(token) && token.length > 4) { forms.add(strip(token.slice(1))); }
  for (const f of [...forms]) if (f.endsWith('ات') && f.length > 4) forms.add(f.slice(0, -2));
  return [...forms].filter(f => f.length >= 2);
}

export function tokens(text: string): string[] {
  return normalizeArabic(text).split(/\s+/).filter(t => t.length >= 2 && !STOP.has(t));
}

interface Indexed { file: string; en: string; kw: Set<string>; flag: boolean }

const FLAG_FILE = /^(1F1[E-F][0-9A-F]-1F1[E-F][0-9A-F]|1F3F4|1F3F3|1F3C1|1F6A9|1F38C)/;
const FLAG_INTENT = new Set(['علم', 'اعلام', 'دوله', 'دول', 'لغه', 'لغات', 'بلد', 'بلاد', 'وطن', 'عواصم', 'عاصمه']);

export function buildIndex(rows: LibraryRow[]) {
  const items: Indexed[] = rows.map(([file, en, ar]) => ({ file, en, flag: FLAG_FILE.test(file), kw: new Set(tokens(ar).flatMap(tokenForms)) }));
  const df = new Map<string, number>();
  for (const it of items) for (const k of it.kw) df.set(k, (df.get(k) ?? 0) + 1);
  return { items, df, n: items.length };
}
export type StickerIndex = ReturnType<typeof buildIndex>;

export function scoreSticker(idx: StickerIndex, it: Indexed, queryTokens: string[]): number {
  let score = 0;
  for (const q of queryTokens) {
    let best = 0;
    for (const f of tokenForms(q)) {
      if (it.kw.has(f)) { best = Math.max(best, Math.log(1 + idx.n / (idx.df.get(f) ?? 1))); }
    }
    score += best;
  }
  // Specific pictures (few keywords) beat catch-all ones that list dozens of words.
  return score / Math.sqrt(1 + it.kw.size / 12);
}

const MIN_SCORE = 4.0;
// Neutral concept pictures (idea, gear, laptop, books, puzzle, magnifier, star) for a sentence with no good match.
const FALLBACK_FILES = ['1F4A1.svg', '2699.svg', '1F4BB.svg', '1F4DA.svg', '1F9E9.svg', '1F50D.svg', '2B50.svg'];
const AI_PICK_BONUS = 1.8; // the lesson author chose this picture for this sentence // roughly one specific keyword or two common ones

/**
 * For every sticker node, pick the library picture that best matches the sentence next to it
 * (the closest text on the board, then the step narration). Each picture is used once per lesson.
 * Returns `${stepId}:${nodeId}` -> sticker file. Nodes with no good match keep the model's own pick.
 */
export function pickStickers(lesson: WhiteboardLesson, idx: StickerIndex): Map<string, string> {
  const used = new Set<string>();
  const out = new Map<string, string>();
  for (const step of lesson.steps) {
    const stickers = step.nodes.filter(n => n.type === 'sticker');
    if (!stickers.length) continue;
    const texts = step.nodes.filter(n => n.type === 'text' && n.text);
    for (const st of stickers) {
      const near = nearestText(st, texts);
      const primary = tokens(near?.text ?? '');
      const secondary = tokens(step.narration ?? '').filter(t => !primary.includes(t));
      const kwWords = (st.keyword ?? '').split(/[^a-z]+/).filter(w => w.length > 2);
      const enWords = [...(st.unresolved ? (st.name ?? '').toLowerCase().split(/[^a-z]+/).filter(Boolean) : []), ...kwWords];
      const aiFile = stickerFileForName(st.name);
      let best: { file: string; score: number } | null = null;
      const flagOk = [...primary, ...secondary].some(t => FLAG_INTENT.has(t));
      for (const it of idx.items) {
        if (used.has(it.file)) continue;
        const score = scoreSticker(idx, it, primary) * 1.6 + scoreSticker(idx, it, secondary) * 0.5 + (it.file === aiFile ? AI_PICK_BONUS : 0);
        const nameHit = enWords.length > 0 && enWords.some(w => w.length > 2 && new RegExp(`\\b${w}`).test(it.en.toLowerCase())) ? 5 : 0; // the model's English keyword names the picture
        const total = score + nameHit;
        if (it.flag && !flagOk && total < 7) continue; // flags only when the sentence is about a country or language
        if (total >= (st.unresolved ? 0.8 : MIN_SCORE) && (!best || total > best.score)) best = { file: it.file, score: total };
      }
      if (!best && st.unresolved) { const f = FALLBACK_FILES.find(x => !used.has(x)); if (f) best = { file: f, score: 0 }; }
      if (best) { used.add(best.file); out.set(`${step.id}:${st.id}`, best.file); }
    }
  }
  return out;
}

function nearestText(st: WhiteboardNode, texts: WhiteboardNode[]): WhiteboardNode | undefined {
  const cx = st.x + (st.w ?? 0) / 2; const cy = st.y + (st.h ?? 0) / 2;
  let best: WhiteboardNode | undefined; let bd = Infinity;
  for (const t of texts) { const d = Math.hypot(t.x - cx, t.y - cy); if (d < bd) { bd = d; best = t; } }
  return best;
}

let libraryPromise: Promise<StickerIndex | null> | null = null;
export function loadStickerLibrary(): Promise<StickerIndex | null> {
  libraryPromise ??= fetch('/whiteboard/stickers/library.json')
    .then(r => (r.ok ? r.json() : null))
    .then((rows: LibraryRow[] | null) => (Array.isArray(rows) ? buildIndex(rows) : null))
    .catch(() => null);
  return libraryPromise;
}
export type { LessonStep };
