/**
 * Honest failure kinds for a file job, kept apart by the door the member chose.
 *
 * Generation and extraction fail for different reasons and must never borrow
 * each other's sentence: a generation run that could not read the file, found
 * no material to write from, or was refused by the provider is NOT "the file
 * had no clear questions" — generation never needed existing questions in the
 * first place. Each kind carries the member-facing Arabic line itself, so the
 * job row stores the truth instead of a generic extraction failure.
 *
 * Every kind here ends the job in `error` status, and error jobs are refunded
 * from the daily generation cap (aiDailyCaps counts `status=neq.error`), so
 * "مفيش حاجة اتخصمت منك" is a fact, not a comfort.
 */

import { PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR, SCANNED_OCR_UNAVAILABLE_AR } from '../personalFileGate';

export type FileJobErrorKind =
  | 'scanned_ocr_unavailable'
  | 'personal_gateway_unavailable'
  | 'unreadable_file'
  | 'no_material'
  | 'provider_refusal'
  | 'generation_failed';

export type FileJobMode = 'literal' | 'generate';

const MESSAGES: Record<FileJobErrorKind, string> = {
  scanned_ocr_unavailable: SCANNED_OCR_UNAVAILABLE_AR,
  personal_gateway_unavailable: PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR,
  unreadable_file:
    'مقدرناش نقرا محتوى الملف ده أصلًا، فمفيش مادة نبني عليها أسئلة جديدة. جرّب نسخة أوضح من الملف أو صوّر صفحاته وارفعها صور. مفيش حاجة اتخصمت منك.',
  no_material:
    'الملف اتقرا، بس مفيهوش مادة أو شرح كفاية نولّد منه أسئلة جديدة. ارفع ملف فيه المحتوى نفسه. مفيش حاجة اتخصمت منك.',
  provider_refusal:
    'خدمة توليد الأسئلة رفضت الطلب، وجرّبنا مزوّدين تانيين وأجزاء أصغر من الملف وبرضو ما كملتش. جرّب تاني بعد شوية أو قلّل عدد الأسئلة. مفيش حاجة اتخصمت منك.',
  generation_failed:
    'قرينا مادة الملف، بس توليد العدد المطلوب كامل ما كملش رغم إعادة المحاولة بأجزاء أصغر. قلّل العدد أو جرّب تاني. مفيش حاجة اتخصمت منك.',
};

export class FileJobError extends Error {
  readonly kind: FileJobErrorKind;

  constructor(kind: FileJobErrorKind, detail?: string) {
    super(detail ? `${kind}: ${detail}` : kind);
    this.name = 'FileJobError';
    this.kind = kind;
  }

  /** The sentence the member reads; never the internal kind/detail. */
  get memberMessage(): string {
    return MESSAGES[this.kind];
  }
}

export function scannedOcrUnavailableFileError(detail?: string): FileJobError {
  return new FileJobError('scanned_ocr_unavailable', detail);
}

export function personalGatewayUnavailableFileError(detail?: string): FileJobError {
  return new FileJobError('personal_gateway_unavailable', detail);
}

export function unreadableFileError(detail?: string): FileJobError {
  return new FileJobError('unreadable_file', detail);
}

export function noMaterialError(detail?: string): FileJobError {
  return new FileJobError('no_material', detail);
}

export function providerRefusalError(detail?: string): FileJobError {
  return new FileJobError('provider_refusal', detail);
}

export function generationFailedError(detail?: string): FileJobError {
  return new FileJobError('generation_failed', detail);
}

/**
 * A provider saying "not this" (content policy / safety / moderation), as
 * opposed to "not now" (429/503 overload, which the chain retries elsewhere)
 * or a plain technical failure. Only the first is a refusal, and only a
 * refusal gets the refusal sentence.
 */
export function isProviderRefusal(value: unknown): boolean {
  const text = value instanceof Error ? value.message : String(value || '');
  return /content[_ ]?policy|content[_ ]?filter|safety|moderation|prohibited|refus(?:al|ed|es)?\b|blocked by|policy violation/i.test(text);
}

/**
 * The member-facing line for a failure, by kind and by door. Returns null
 * when the failure is none of the known kinds, so the caller keeps its own
 * mapping for everything else (protected file, expired source, ...).
 */
export function fileJobErrorMessage(value: unknown, mode: FileJobMode): string | null {
  if (value instanceof FileJobError) return value.memberMessage;
  const text = value instanceof Error ? value.message : String(value || '');
  // A stored chunk error may already be the Arabic line itself; it passes
  // through the caller's diagnosis check, so do not re-map it here.
  if (/[\u0600-\u06FF]/.test(text)) return null;
  if (mode === 'generate') {
    if (isProviderRefusal(text)) return MESSAGES.provider_refusal;
    // Generation producing nothing valid is a generation failure, never
    // evidence that the file lacked existing questions.
    if (/Generation got|after split retries|deadline exceeded|Generation failed after/i.test(text)) return MESSAGES.generation_failed;
    if (/no valid questions|did not contain any valid|no parseable|invalid JSON/i.test(text)) {
      return MESSAGES.generation_failed;
    }
    if (/no extractable text|no text|unreadable|empty transcription/i.test(text)) {
      return MESSAGES.unreadable_file;
    }
  }
  return null;
}
