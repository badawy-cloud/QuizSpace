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

/**
 * Told to the answering agent only on a voice-intent turn. The worker speaks
 * the reply text itself and attaches the player, so an agent that opens with
 * «مش قادر أرفق صوت» contradicts the player sitting under its own words
 * (live 2026-12-31). It only has to write the words worth hearing.
 */
export const AUDIO_REPLY_INSTRUCTION = 'المستخدم طلب الرد صوتي: المنصة هتحوّل نص ردك لصوت وترفق مشغّل الصوت تلقائيًا تحت الرد، فممنوع تمامًا تقول إنك مش قادر ترفق أو تبعت صوت أو إنك نموذج نصي. اكتب بس النص اللي المفروض يتقال ويتسمع، من غير أي اعتذار أو كلام عن إرفاق الصوت.';

// A first-person claim of being unable to attach/send/make voice, in the
// forms agents actually produce. The verb is first person (أرفق، أبعت…) and
// the object is the voice reply itself, so subject matter about a voice
// («المريض مش قادر يطلع صوت») never matches.
const VOICE_INABILITY = /(?:مش|مو|ما|مبقاش|مابقاش)?\s*(?:قادر|هقدر|أقدر|اقدر|بقدر|بعرف|أعرف|اعرف|مقدرش|ماقدرش|لا\s+(?:أستطيع|استطيع|يمكنني|أقدر|اقدر)|لن\s+(?:أستطيع|استطيع)|غير\s+قادر|عاجز)\s+(?:إني\s+|اني\s+|أن\s+)?(?:أرفق|ارفق|أبعت|ابعت|أبعث|ابعث|أرسل|ارسل|أعمل|اعمل|أنتج|انتج|أوفر|اوفر|أضيف|اضيف|أرد|ارد|أتكلم|اتكلم|أتحدث|اتحدث|أوصل|اوصل)[^.!؟?\n،,؛;]{0,30}?(?:صوت|صوتي|صوتية|تسجيل)|(?:ما\s+عنديش|ماعنديش|ليس\s+لدي|لا\s+أملك|لا\s+تتوفر\s+لدي|مش\s+متاح(?:ة)?\s+(?:لي|عندي)?)\s+[^.!؟?\n،,؛;]{0,30}?(?:صوت|صوتي|صوتية|إرفاق)|(?:الإرفاق\s+الصوتي|الرد\s+الصوتي|إرفاق\s+الصوت|إرسال\s+الصوت)\s+(?:غير\s+متاح|مش\s+متاح|غير\s+ممكن|مش\s+ممكن)|أنا\s+نموذج\s+نصي[^.!؟?\n،,؛;]{0,40}?(?:صوت|صوتي)|(?:i\s*(?:'m|am)\s+)?(?:can(?:not|'t)|unable\s+to|not\s+able\s+to)\s+(?:attach|send|produce|create|generate|provide|record)[^.!?\n,;]{0,30}?\b(?:audio|voice)\b|(?:as\s+)?a\s+text(?:-only|\s+only)?\s+(?:model|ai)[^.!?\n,;]{0,40}?\b(?:audio|voice)\b/i;

/**
 * Removes a «مش قادر أرفق صوت» claim from a reply that is about to carry a
 * real player. Clause-level, not sentence-level: the live reply was one
 * sentence («مش قادر أرفق صوت في الرد ده، بس أهلاً بيك…») and only the
 * claim clause goes; the greeting and everything after it stays. A claim
 * that is the whole sentence takes the sentence with it.
 */
export function stripVoiceInabilityClaim(text: string): string {
  const source = String(text || '');
  if (!VOICE_INABILITY.test(source)) return source;
  const paragraphs = source.split(/\n{2,}/).map(paragraph => {
    const sentences = paragraph.split(/(?<=[.!؟?])\s+/);
    const keptSentences: string[] = [];
    for (const sentence of sentences) {
      if (!VOICE_INABILITY.test(sentence)) {
        keptSentences.push(sentence);
        continue;
      }
      // Split the sentence into clauses on Arabic/Latin commas and on the
      // contrast conjunctions that usually join the claim to the real reply.
      const clauses = sentence
        .split(/\s*(?:،|,|؛|;)\s*|\s+(?=(?:بس|لكن|وإنما)\s)/)
        .map(clause => clause.replace(/^(?:بس|لكن|وإنما|للأسف|للاسف|but|however)\s+/i, '').trim())
        .filter(Boolean);
      const kept = clauses.filter(clause => !VOICE_INABILITY.test(clause));
      if (kept.length) keptSentences.push(kept.join('، '));
    }
    return keptSentences.join(' ');
  }).filter(paragraph => paragraph.trim().length > 0);
  return paragraphs
    .join('\n\n')
    .replace(/[ \t]{2,}/g, ' ')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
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
  // The agent attached its own audio: a «مش قادر أرفق صوت» claim next to a
  // working player is a contradiction, so the claim goes, the player stays.
  if (replyHasAudioLink(text)) return stripVoiceInabilityClaim(text);
  // Speak the claim-free text: the player must not read out «مش قادر أرفق
  // صوت» either. The claim is only stripped from the printed reply once
  // synthesis actually succeeds; on failure the original text plus the
  // honest failure sentence below is what the member reads.
  const claimFree = stripVoiceInabilityClaim(text);
  const spoken = speakableText(claimFree);
  if (spoken.length < 2) {
    // Nothing worth hearing once the claim is gone (or nothing at all): say
    // so instead of attaching a player that reads an apology.
    return speakableText(text).length < 2
      ? text
      : `${text}\n\nمقدرتش أعمل نسخة صوتية من الشرح المرة دي، الشرح المكتوب فوق كامل.`;
  }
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
    return `${claimFree}\n\n[اسمع الشرح](${url})`;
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
