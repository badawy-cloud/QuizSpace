/**
 * The current file run's key, shared by every call one member action makes.
 *
 * One press of "process this file" can fan out into an extraction job, a
 * generate-file stream, OCR batches and per-page transcription composes.
 * The server counts that as one file use (Free: 3 a day) only if every call
 * presents the same key, so the creator sets it at the start of a run and
 * the worker clients attach it as X-QS-File-Use-Key.
 */
let currentFileUseKey: string | null = null;

export function setCurrentFileUseKey(key: string | null): void {
  currentFileUseKey = key;
}

export function getCurrentFileUseKey(): string | null {
  return currentFileUseKey;
}

/** Starts a run and returns its key. */
export function beginFileUseRun(): string {
  const key = crypto.randomUUID();
  currentFileUseKey = key;
  return key;
}
