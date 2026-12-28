/**
 * How long a file that lives in a Cosmo chat may stay stored.
 *
 * Owner's order (2026-12-28): «الملفات أخرها ٣ أيام ف الشات بتاع كوزمو علشان
 * يقدر يوصلها الايجنت» — a Cosmo chat file (an upload the member sent for
 * explanation, a file Cosmo generated, an audio/PDF reply, and the extracted
 * attachment text kept with the message) is kept at most three days so the
 * agent can still reach it in a follow-up, then it is deleted completely.
 *
 * This is deliberately NOT the create-flow window: a quiz-creation upload is
 * kept at most three HOURS (extraction/storage.ts,
 * EXTRACTION_UPLOAD_RETENTION_HOURS). The two numbers live in two places
 * because they are two different promises; the extraction sweep must never
 * reach into the Cosmo `deferred/` prefix, and the Cosmo sweeps must never
 * touch a creation upload.
 *
 * Access while a file lives is signed/private only: a private bucket, an
 * unguessable path, and a signature that dies at the same three-day mark.
 * The quarter-hour cron deletes the bytes, so the guarantee is: the signed
 * link dies at exactly three days, the stored bytes are gone within
 * fifteen minutes after.
 */
export const COSMO_CHAT_FILE_RETENTION_DAYS = 3;
export const COSMO_CHAT_FILE_RETENTION_MS = COSMO_CHAT_FILE_RETENTION_DAYS * 24 * 60 * 60 * 1000;
export const COSMO_CHAT_FILE_RETENTION_SECONDS = COSMO_CHAT_FILE_RETENTION_MS / 1000;
