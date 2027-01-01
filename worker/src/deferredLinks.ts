/**
 * Our own domain for whatever the explanation points at.
 *
 * The assistant answers with a link to the audio it made or the PDF it built, and that link is usually
 * somewhere else. The member's browser will not play or open it from there, and the gateway's own rule
 * is that only our links are opened. So every link in a delivered explanation is fetched once and
 * re-hosted behind the file door, and the text is rewritten to point at us.
 *
 * A link that cannot be fetched is left exactly as it was: a reply with one unreachable link is better
 * than a reply that lost its words.
 */
import type { Env } from './platform';
import { DEFERRED_FILE_LIFETIME_MS, deferredFilePath, signFileToken, storeDeferredFile } from './deferredFile';

const URL_PATTERN = /https?:\/\/[^\s<>"')]+/g;
const MAX_LINK_BYTES = 10 * 1024 * 1024;
/** A reply carries a file or two, never a list: each re-host is a server-side
 * fetch plus a stored object, so the count is bounded like the size. */
export const MAX_REHOSTED_LINKS = 5;

/**
 * The only types a re-hosted link may land as. The header used to be trusted
 * as-is, so a reply pointing at an HTML page stored that page and the file
 * door served it back as text/html from our own origin. Anything outside
 * this list stays an external link in the text, exactly as it arrived.
 */
const ALLOWED_TYPES = new Set([
  'audio/mpeg', 'audio/mp4', 'audio/x-m4a', 'audio/ogg', 'audio/wav',
  'audio/x-wav', 'audio/webm', 'audio/aac', 'audio/opus',
  'application/pdf', 'image/png', 'image/jpeg', 'image/webp', 'image/gif',
]);

const TYPE_BY_EXTENSION: Record<string, string> = {
  mp3: 'audio/mpeg',
  m4a: 'audio/mp4',
  ogg: 'audio/ogg',
  wav: 'audio/wav',
  webm: 'audio/webm',
  pdf: 'application/pdf',
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  webp: 'image/webp',
};

/** The links in a reply, in the order they appear, without duplicates. */
export function linksIn(text: string): string[] {
  const found = String(text || '').match(URL_PATTERN) || [];
  return [...new Set(found.map(link => link.replace(/[.,;:]+$/, '')))];
}

/** A file's type from its own name, or the response's own header. */
export function typeForLink(link: string, headerType?: string | null): string {
  const clean = String(headerType || '').split(';')[0].trim().toLowerCase();
  if (clean && clean !== 'application/octet-stream' && clean !== 'binary/octet-stream') {
    return ALLOWED_TYPES.has(clean) ? clean : '';
  }
  const extension = String(link).split('?')[0].split('.').pop()?.toLowerCase() || '';
  return TYPE_BY_EXTENSION[extension] || '';
}

/** Loopback/private hosts are never a member's file; the worker must not fetch them. */
export function isFetchableLink(link: string): boolean {
  let url: URL;
  try { url = new URL(link); } catch { return false; }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') return false;
  const host = url.hostname.toLowerCase();
  if (host === 'localhost' || host.endsWith('.local') || host.endsWith('.internal')) return false;
  if (/^(127\.|10\.|192\.168\.|169\.254\.|0\.)/.test(host)) return false;
  if (/^172\.(1[6-9]|2\d|3[01])\./.test(host)) return false;
  if (host === '::1' || host.startsWith('fc') || host.startsWith('fd') || host.startsWith('fe80')) return false;
  return true;
}

/**
 * Re-hosts every link in the text that is not already ours. Returns the rewritten text and how many
 * links moved; a link that fails stays as it was and is counted as kept.
 */
export async function rehostLinks(
  env: Env,
  userId: string,
  text: string,
  origin: string,
  deps: { fetchFn?: typeof fetch; now?: number } = {},
): Promise<{ text: string; moved: number; kept: number }> {
  const fetchFn = deps.fetchFn ?? fetch;
  const now = deps.now ?? Date.now();
  const links = linksIn(text);
  if (!links.length) return { text, moved: 0, kept: 0 };
  let rewritten = text;
  let moved = 0;
  let kept = 0;
  for (const link of links) {
    // Already ours: the member can open it as it is.
    if (link.startsWith(origin)) continue;
    if (moved + kept >= MAX_REHOSTED_LINKS || !isFetchableLink(link)) { kept += 1; continue; }
    let stored: string | null = null;
    try {
      const response = await fetchFn(link, { redirect: 'follow', signal: AbortSignal.timeout(15_000) });
      const type = typeForLink(link, response.headers.get('content-type'));
      const declared = Number(response.headers.get('content-length') || 0);
      if (!response.ok || !type || (declared && declared > MAX_LINK_BYTES)) {
        kept += 1;
        continue;
      }
      const bytes = await response.arrayBuffer();
      if (!bytes.byteLength || bytes.byteLength > MAX_LINK_BYTES) {
        kept += 1;
        continue;
      }
      stored = await storeDeferredFile(env, userId, bytes, type);
      if (!stored) {
        kept += 1;
        continue;
      }
      const expiresAt = now + DEFERRED_FILE_LIFETIME_MS;
      const signature = await signFileToken(env, stored, expiresAt);
      if (!signature) {
        kept += 1;
        continue;
      }
      rewritten = rewritten.split(link).join(`${origin}${deferredFilePath(env, stored, expiresAt, signature)}`);
      moved += 1;
    } catch {
      kept += 1;
    }
  }
  return { text: rewritten, moved, kept };
}
