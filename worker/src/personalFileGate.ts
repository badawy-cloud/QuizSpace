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
 *
 * Explicit tool cycles are inside the same rule (2027-01-01): edit/convert
 * a member file, make a PDF/image from it, or deliver a quiz from it must
 * never hand the prepared file text to an external tool model. Those turns
 * are routed by cosmoPersonalToolRoute.ts — deterministic server tools that
 * call no model (quiz handoff, office-to-PDF, designed question pages) run
 * directly, everything needing judgement over the file becomes a deferred
 * gateway job the personal Muse does himself and returns through the
 * assistant upload door, and non-file tool turns (image/PDF from a topic,
 * web search) run with the file text stripped out of the turn.
 *
 * Answer review is inside the same rule (2027-01-01): a post-extraction
 * solving batch carrying the member's file — attachment text, its OCR, or a
 * source excerpt in the prompt — runs as an `answer-review` gateway job for
 * the personal Muse, never on the provider chain; a questions-only review
 * keeps its existing path. The same audit closed the lesson doors: a member
 * voice recording is never sent to an external transcription service
 * (lesson-stt refuses honestly in Arabic), and the whiteboard screenshot
 * with the member's drawing is stripped from lesson follow-ups before any
 * vision provider could see it.
 */
export const SCANNED_OCR_UNAVAILABLE_AR =
  'الملف ده صفحاته مصوّرة (مسح ضوئي) ومفيهوش نص مكتوب نقدر نقراه مباشرة. قراءة الصفحات المصوّرة متوقفة حاليًا لحد ما تتفعّل قراءتها عند الايجنت نفسه، ومش هنبعت ملفك لأي خدمة خارجية. ارفع نسخة PDF فيها نص قابل للنسخ أو ملف Word وهتشتغل على طول. مفيش حاجة اتخصمت منك.';

export const PERSONAL_FILE_GATEWAY_UNAVAILABLE_AR =
  'مقدرناش نكمّل شغل الملف عند الايجنت دلوقتي، ومش هنبعت محتوى ملفك لأي خدمة خارجية بدلًا عنه. جرّب تاني بعد شوية. مفيش حاجة اتخصمت منك.';

/** File work is delivered back into the member's own conversation, so it needs an account. */
export const PERSONAL_FILE_LOGIN_AR =
  'شغل الملفات بيتم عند الايجنت وبيوصلك في محادثتك، فمحتاج حساب مسجل. سجل دخول وارفع الملف تاني، ومش هنبعت ملفك لأي خدمة خارجية. مفيش حاجة اتخصمت منك.';

/** The original bytes are not in this turn, and the asked operation cannot run on remembered text alone. */
export const PERSONAL_FILE_REUPLOAD_AR =
  'الملف نفسه مش مرفق في الرسالة دي، والعملية دي محتاجة الملف الأصلي. ارفعه تاني في نفس الرسالة وأنا أشتغل عليه عند الايجنت، ومش هنبعت ملفك لأي خدمة خارجية. مفيش حاجة اتخصمت منك.';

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

/** A member voice recording is a member file: no external transcription service hears it. */
export const PERSONAL_VOICE_STT_UNAVAILABLE_AR =
  'تفريغ التسجيل الصوتي متوقف حاليًا، ومش هنبعت تسجيلك لأي خدمة خارجية عشان تفرّغه. اكتب سؤالك نصًا وهيشتغل على طول. مفيش حاجة اتخصمت منك.';

/** Incognito file work cannot be delivered without saving, so it is refused, never rerouted. */
export const PERSONAL_FILE_NOSTORE_AR =
  'شغل الملفات عند الايجنت نتيجته بتوصلك في رسالة محفوظة في المحادثة، فمش متاح في وضع التخفي اللي وعدنا فيه إن مفيش حاجة تتسجل. اقفل التخفي وابعت الملف تاني، ومش هنبعت ملفك لأي خدمة خارجية. مفيش حاجة اتخصمت منك.';
