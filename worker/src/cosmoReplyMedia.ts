/**
 * Audio and PDF replies in a Cosmo chat.
 *
 * The member never sees a raw signed URL: the client renders a markdown
 * link whose destination ends in an audio extension as an in-chat player,
 * and one ending in .pdf as a PDF card with open/download (CosmoMarkdown).
 * An agent reply that carries a bare URL would print the link as text, so
 * every bare audio/PDF link is rewritten to a labelled markdown link here,
 * after re-hosting (deferredLinks) has moved the bytes behind our own
 * signed file door.
 *
 * When the member asked for a voice reply and the agent answered in text
 * only, the worker speaks the answer itself: TTS (Munsit, then Speechify)
 * -> stored behind the same signed door (three-day Cosmo retention) ->
 * appended as a player link. If synthesis fails, the reply says so plainly
 * instead of promising audio that is not there.
 *
 * A PDF is the agent's to produce (it arrives as a link and is re-hosted);
 * the worker does not fake one server-side, because Arabic PDF drawing is
 * the browser tool path's job and a broken-Arabic PDF is worse than none.
 * If a PDF was asked for and none arrived, the reply says that too.
 */
import type { Env } from './platform';
import { DEFERRED_FILE_LIFETIME_MS, deferredFilePath, signFileToken, storeDeferredFile } from './deferredFile';
import { synthesizeMunsit, TTS_TEXT_MAX } from './munsitTts';
import { synthesizeSpeechify } from './speechifyTts';

const AUDIO_LINK = /\.(?:mp3|m4a|ogg|oga|wav|aac|opus|flac)(?:[?#]|$)/i;
const PDF_LINK = /\.pdf(?:[?#]|$)/i;
const URL_PATTERN = /https?:\/\/[^\s<>"')\]]+/g;

// A request to hear the reply, in the forms members actually type. Bare «صوت» is never
// enough on its own: «اشرح صوت القلب» and «إيه سبب صوت الصفير» discuss a sound in the
// content, and «ابعت الملف» asks for a file. So صوت only counts next to a send/request
// verb (ابعتلي الصوت، ابعت الرد صوت، عايز صوت، رد عليا بصوت) or as صوتي/بصوتك.
const AUDIO_INTENT = /(رد(?:\s+(?:عليا|عليّ|علي))?\s*(?:صوتي|بالصوت|بصوت)|بصوتك|اسمع(?:ني|ها|ه)?\s*(?:الشرح|الرد|الإجابة|الاجابة)?|سمعني|اقرأ(?:ها|ه|لي)?\s*بصوت|(?:ابعت|ابعث|إبعت|إبعث|ارسل|أرسل|هات|جيب)(?:لي|لنا|ي)?\s+(?:(?:الرد|الشرح|الإجابة|الاجابة)\s+)?(?:ملف\s+)?(?:ب)?(?:ال)?صوت|(?:عايز|عاوز|عايزه|عاوزه|محتاج|محتاجه)\s+(?:ال)?صوت(?:\s+(?:الشرح|الرد|الإجابة|الاجابة)(?:\s+(?:ده|دا))?|\s+بس|\s+من\s+فضلك|\s+لو\s+سمحت)?(?=\s*(?:$|[.!؟?،,؛:]))|(?:عايز|عاوز|محتاج)\s+(?:الرد|الشرح|الإجابة|الاجابة)\s+(?:ب)?(?:ال)?صوت|(?:كلمني|اتكلم|تكلم)\s+بصوت|send\s+(?:me\s+)?(?:a\s+|the\s+)?(?:voice|audio)\b(?:\s+(?:reply|answer|note|message))?|(?:want|need)\s+(?:a\s+|the\s+)?(?:voice|audio)(?:\s+(?:reply|answer|note|message|explanation))?\b|voice\s*(?:reply|answer|note)|audio\s*(?:reply|answer)|read\s+it\s+(?:out\s+)?loud|listen\s+to\s+(?:the\s+)?(?:explanation|answer))/i;
const PDF_INTENT = /(?:اعمل|أعمل|اعملي|جهز|جهّز|طلع|طلّع|حوّل|حول|صدّر|صدر|make|create|export|convert)[^\n]{0,40}(?:\bpdf\b|بي\s?دي\s?اف)|(?:\bpdf\b|بي\s?دي\s?اف)[^\n]{0,20}(?:للشرح|للملخص|جاهز)/i;

/** The member asked to hear the reply, not only read it. */
export function wantsAudioReply(prompt: string): boolean {
  return AUDIO_INTENT.test(String(prompt || ''));
}

/** The member asked for the reply as a PDF file. */
export function wantsPdfReply(prompt: string): boolean {
  return PDF_INTENT.test(String(prompt || ''));
}

export function replyHasAudioLink(text: string): boolean {
  return (String(text || '').match(URL_PATTERN) || []).some(link => AUDIO_LINK.test(link));
}

export function replyHasPdfLink(text: string): boolean {
  return (String(text || '').match(URL_PATTERN) || []).some(link => PDF_LINK.test(link));
}

/**
 * Bare audio/PDF URLs become labelled markdown links, so the client shows
 * a player / a PDF card and the signed link itself stays hidden. Links the
 * agent already labelled are left exactly as they are.
 */
export function normalizeReplyMediaLinks(text: string): string {
  const source = String(text || '');
  // Protect existing markdown links from the bare-URL rewrite.
  const labelled: string[] = [];
  const protectedText = source.replace(/\[[^\]]*\]\([^)]+\)/g, match => {
    labelled.push(match);
    return `\u0000${labelled.length - 1}\u0000`;
  });
  const rewritten = protectedText.replace(URL_PATTERN, raw => {
    const link = raw.replace(/[.,;:!?؟،؛]+$/, '');
    const trailing = raw.slice(link.length);
    if (AUDIO_LINK.test(link)) return `[اسمع الشرح](${link})${trailing}`;
    if (PDF_LINK.test(link)) return `[ملف PDF](${link})${trailing}`;
    return raw;
  });
  return rewritten.replace(/\u0000(\d+)\u0000/g, (_all, index) => labelled[Number(index)] || '');
}

/** The words worth speaking: no links, no markdown furniture, TTS-sized. */
export function speakableText(text: string): string {
  return String(text || '')
    .replace(/\[[^\]]*\]\([^)]+\)/g, ' ')
    .replace(URL_PATTERN, ' ')
    .replace(/[#>*_`~|]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, TTS_TEXT_MAX);
}

export interface ReplyMediaDeps {
  /** Test seam / alternative synthesiser. Returns audio bytes or null. */
  synthesize?: (text: string) => Promise<{ bytes: ArrayBuffer; contentType: string } | null>;
  storeFile?: (bytes: ArrayBuffer, contentType: string) => Promise<string | null>;
  now?: number;
}

async function defaultSynthesize(env: Env, text: string): Promise<{ bytes: ArrayBuffer; contentType: string } | null> {
  const request = { voice: 'girl' as const, text, speed: 1, provider: 'munsit' as const };
  const munsit = await synthesizeMunsit(env, request).catch(() => null);
  if (munsit?.ok && munsit.body?.byteLength) return { bytes: munsit.body, contentType: 'audio/wav' };
  const speechify = await synthesizeSpeechify(env, { ...request, provider: 'speechify' }).catch(() => null);
  if (speechify?.ok && speechify.body?.byteLength) return { bytes: speechify.body, contentType: 'audio/wav' };
  return null;
}

/**
 * Appends a spoken version of the reply as a player link when the member
 * asked for audio and the agent sent none. Never throws: a TTS failure
 * becomes one honest sentence at the end of the reply.
 */
export async function enrichReplyWithAudio(
  env: Env,
  input: { userId: string; text: string; origin: string },
  deps: ReplyMediaDeps = {},
): Promise<string> {
  const text = normalizeReplyMediaLinks(input.text);
  if (replyHasAudioLink(text)) return text;
  const spoken = speakableText(text);
  if (spoken.length < 2) return text;
  try {
    const audio = deps.synthesize
      ? await deps.synthesize(spoken)
      : await defaultSynthesize(env, spoken);
    if (!audio?.bytes?.byteLength) {
      return `${text}\n\nمقدرتش أعمل نسخة صوتية من الشرح المرة دي، الشرح المكتوب فوق كامل.`;
    }
    const stored = deps.storeFile
      ? await deps.storeFile(audio.bytes, audio.contentType)
      : await storeDeferredFile(env, input.userId, audio.bytes, audio.contentType);
    if (!stored) {
      return `${text}\n\nمقدرتش أعمل نسخة صوتية من الشرح المرة دي، الشرح المكتوب فوق كامل.`;
    }
    const expiresAt = (deps.now ?? Date.now()) + DEFERRED_FILE_LIFETIME_MS;
    const signature = await signFileToken(env, stored, expiresAt);
    if (!signature) {
      return `${text}\n\nمقدرتش أعمل نسخة صوتية من الشرح المرة دي، الشرح المكتوب فوق كامل.`;
    }
    const url = `${input.origin.replace(/\/$/, '')}${deferredFilePath(env, stored, expiresAt, signature)}`;
    return `${text}\n\n[اسمع الشرح](${url})`;
  } catch (error) {
    console.warn('Cosmo audio reply could not be made', error);
    return `${text}\n\nمقدرتش أعمل نسخة صوتية من الشرح المرة دي، الشرح المكتوب فوق كامل.`;
  }
}

/** One honest sentence when a PDF was asked for and the agent sent none. */
export function noteMissingPdf(text: string): string {
  const normalized = normalizeReplyMediaLinks(text);
  if (replyHasPdfLink(normalized)) return normalized;
  return `${normalized}\n\nملف الـPDF ما اتجهزش المرة دي، الشرح المكتوب فوق كامل. لو عايزه ملف، قولي «اعمله PDF» وأجهزه لك.`;
}
