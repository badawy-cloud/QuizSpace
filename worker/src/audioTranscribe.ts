/**
 * A voice note, as words.
 *
 * The gateway carries text, so a recording has to be transcribed before it travels. The paid
 * transcription provider ran out of credits and the reply became "I cannot hear recordings", which is
 * true and useless. Gemini already has a key here and takes audio inline, so it is the first reader,
 * Workers AI is the second, and the paid provider stays as the last resort rather than the only way.
 *
 * The instruction is deliberately narrow: transcribe, do not translate, do not comment, and mark what
 * cannot be heard. The language is whatever the recording is in - most are Egyptian Arabic, and forcing
 * that would corrupt the ones that are not.
 */

export interface AudioInput {
  bytes: ArrayBuffer;
  type: string;
  filename: string;
}

export interface TranscriptionResult {
  text: string;
  provider: 'gemini' | 'workers-ai' | 'whisper' | 'none';
  ms: number;
}

export const TRANSCRIBE_INSTRUCTION =
  'فرّغ التسجيل الصوتي ده حرفيًا بلغته الأصلية. من غير ترجمة ومن غير تعليق ومن غير تلخيص. ' +
  'لو فيه كلام مش مفهوم اكتب [غير واضح] مكانه. المخرج نص التفريغ بس.';

const MAX_INLINE_BYTES = 20 * 1024 * 1024;

function toBase64(bytes: ArrayBuffer): string {
  const view = new Uint8Array(bytes);
  let binary = '';
  const chunk = 0x8000;
  for (let index = 0; index < view.length; index += chunk) {
    binary += String.fromCharCode(...view.subarray(index, index + chunk));
  }
  return btoa(binary);
}

/** Gemini reads the recording inline, in the language it was spoken. */
export async function transcribeWithGemini(
  env: { GEMINI_API_KEY?: string },
  audio: AudioInput,
  complete: (content: unknown[]) => Promise<string>,
): Promise<string> {
  if (!env.GEMINI_API_KEY) return '';
  if (!audio.bytes.byteLength || audio.bytes.byteLength > MAX_INLINE_BYTES) return '';
  const dataUrl = `data:${audio.type || 'audio/mpeg'};base64,${toBase64(audio.bytes)}`;
  const text = await complete([
    { type: 'file', file: { file_data: dataUrl, filename: audio.filename } },
    { type: 'text', text: TRANSCRIBE_INSTRUCTION },
  ]);
  return String(text || '').trim();
}

/**
 * The three readers in order. Every step is optional: a step that throws or returns nothing passes the
 * recording to the next, and the last answer says plainly that nothing could read it.
 */
export async function transcribeAudio(
  audio: AudioInput,
  readers: {
    gemini?: () => Promise<string>;
    workersAi?: () => Promise<string>;
    whisper?: () => Promise<string>;
    now?: () => number;
  },
): Promise<TranscriptionResult> {
  const now = readers.now ?? Date.now;
  const started = now();
  const order: Array<[TranscriptionResult['provider'], (() => Promise<string>) | undefined]> = [
    ['gemini', readers.gemini],
    ['workers-ai', readers.workersAi],
    ['whisper', readers.whisper],
  ];
  for (const [provider, read] of order) {
    if (!read) continue;
    try {
      const text = String((await read()) || '').trim();
      if (text) return { text, provider, ms: now() - started };
    } catch {
      // The next reader gets its turn; a provider that is down is not a recording that is unreadable.
    }
  }
  return { text: '', provider: 'none', ms: now() - started };
}
