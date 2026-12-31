/**
 * Personal-Muse file gate (owner design, 2026-12-30, enforced 2027-01-01).
 *
 * In personal mode a member's file goes to the owner's personal Muse
 * through the Cosmo gateway and nowhere else: no OCR/vision reader, no
 * extraction or generation fallback, and no transcription service outside
 * the gateway may receive member file content or page images. The gateway
 * carries text, so a scanned page cannot be read there yet; until gateway
 * OCR exists the scanned path is disabled with the honest Arabic sentence
 * below instead of silently sending the page to an external provider.
 * Text-native files are unaffected: their own text layer / document text
 * still travels the gateway path exactly as before. Non-personal (pool)
 * deployments and non-member/public content keep their existing rules.
 */
export const SCANNED_OCR_UNAVAILABLE_AR =
  'الملف ده صفحاته مصوّرة (مسح ضوئي) ومفيهوش نص مكتوب نقدر نقراه مباشرة. قراءة الصفحات المصوّرة متوقفة حاليًا لحد ما تتفعّل قراءتها عند الايجنت نفسه، ومش هنبعت ملفك لأي خدمة خارجية. ارفع نسخة PDF فيها نص قابل للنسخ أو ملف Word وهتشتغل على طول. مفيش حاجة اتخصمت منك.';

export const PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR =
  'مقدرناش نكمّل شغل الملف عند الايجنت دلوقتي، ومش هنبعت محتوى ملفك لأي خدمة خارجية بدلًا عنه. جرّب تاني بعد شوية. مفيش حاجة اتخصمت منك.';

export function personalMuseFileMode(env: unknown): boolean {
  const value = (env as { PERSONAL_MUSE_GATEWAY_MODE?: unknown } | null)?.PERSONAL_MUSE_GATEWAY_MODE;
  return value === '1' || value === 'true';
}

export class PersonalFileGateError extends Error {
  readonly code: 'scanned_ocr_unavailable' | 'personal_gateway_unavailable';
  constructor(code: 'scanned_ocr_unavailable' | 'personal_gateway_unavailable', message: string) {
    super(message);
    this.name = 'PersonalFileGateError';
    this.code = code;
  }
}

export function scannedOcrUnavailableError(): PersonalFileGateError {
  return new PersonalFileGateError('scanned_ocr_unavailable', SCANNED_OCR_UNAVAILABLE_AR);
}

export function personalFileGatewayUnavailableError(): PersonalFileGateError {
  return new PersonalFileGateError('personal_gateway_unavailable', PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR);
}
