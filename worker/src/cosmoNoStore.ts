/**
 * Incognito (no-store) Cosmo turns, server side (2027-01-01).
 *
 * The web client already keeps an incognito chat out of the database and
 * local history, but until now it never told the server: the worker could
 * still write the deferred-explanation row into cosmo_messages, remember
 * the attached file's text on the conversation, store generated files and
 * image bytes for three days, and leave the turn sitting in the gateway
 * queue. The banner promised «not saved»; this flag makes the server keep
 * that promise.
 *
 * Contract: the client sends `noStore: true` (the app may send
 * `incognito: true`). When set, for that turn the worker:
 *   - ignores any conversationId, so nothing can be written into a thread;
 *   - never starts a deferred reply (no cosmo_messages row, no stored
 *     deferred file) — the turn answers synchronously or says why not;
 *   - does not remember or reload attachment text;
 *   - sends `no_store` to the gateway, which deletes the queue entry on
 *     first done-read;
 *   - does not store generated image bytes or edited-file bytes (tools
 *     that can only deliver through storage refuse honestly);
 *   - does not hand a quiz job to the server queue (which stores the
 *     source file); an explicitly requested quiz still runs client-side,
 *     because the quiz is the product the member asked to create, not
 *     chat history.
 * Quota counters and content-free performance logs (operation, provider,
 * latency — never prompt or reply text) still count the turn: incognito
 * is privacy from history, not a way around the daily limits.
 */
export function isNoStoreRequest(body: unknown): boolean {
  if (!body || typeof body !== 'object') return false;
  const record = body as Record<string, unknown>;
  return record.noStore === true || record.incognito === true;
}

/**
 * Strip the thread identity from a no-store body in place, so every
 * downstream reader (attachment memory, deferred, tools, gateway lane)
 * sees a turn with no conversation to write into.
 */
export function applyNoStoreToBody(body: any): boolean {
  if (!isNoStoreRequest(body)) return false;
  body.noStore = true;
  delete body.conversationId;
  return true;
}
