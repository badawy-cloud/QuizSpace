export const rateLimitMap = new Map<string, { count: number; resetAt: number }>();
export const RATE_LIMIT_WINDOW_MS = 60_000;
export const MAX_JSON_BODY_BYTES = 56 * 1024 * 1024;
export const MAX_RATE_LIMIT_ENTRIES = 2_000;

/**
 * One IP is often a whole school or university lab behind NAT. This ceiling is a flood guard for the
 * IP, not a per-person limit, so it is set high enough that a class working at once never sees it;
 * the per-account policies below are what bound a single person.
 */
export const SHARED_IP_REQUESTS_PER_MINUTE = 240;

export const RATE_LIMIT_POLICIES = {
  ai: { guest: 10, authenticated: 30 },
  expensive: { guest: 3, authenticated: 8 },
} as const;

export function rateLimitClass(path: string): keyof typeof RATE_LIMIT_POLICIES {
  return path.includes('generate') || path === '/api/ai/image/generate' || path === '/api/ai/cosmo-ocr' || path.includes('extraction-jobs') || path === '/api/ai/search'
    ? 'expensive'
    : 'ai';
}

export function requestBodyLimit(path: string): number {
  if (path === '/api/ai/cosmo-file') return 9 * 1024 * 1024;
  // OCR batches carry rendered page images as base64: five 1700px JPEG pages from an ordinary
  // 0.66 MB lecture PDF already pass the old 2 MB default, so generation died with
  // "Request body is too large" before reading a page. The client now also byte-budgets its
  // batches (~6 MB), and this ceiling leaves headroom for one dense page on its own.
  if (path === '/api/ai/cosmo-ocr') return 8 * 1024 * 1024;
  if (path === '/api/ai/generate-from-transcription') return 12 * 1024 * 1024;
  return path === '/api/ai/generate-file' || path === '/api/ai/generate-file/stream'
    ? MAX_JSON_BODY_BYTES
    : 2 * 1024 * 1024;
}


/**
 * Reads the body and refuses it the moment it crosses the limit.
 *
 * The old guard trusted Content-Length, which a chunked request omits entirely (it reads as 0) and
 * which any client can lie about, so an oversized body went straight into request.json() and into
 * the worker's 128 MB. This reads the stream itself and cancels as soon as the total passes the
 * limit, then hands back a Request carrying the bytes it already read so the route reads it once.
 */
export async function readBodyWithinLimit(
  request: Request,
  limit: number,
): Promise<{ ok: true; request: Request } | { ok: false }> {
  const declared = Number(request.headers.get('Content-Length') || 0);
  if (Number.isFinite(declared) && declared > limit) return { ok: false };
  if (!request.body) return { ok: true, request };
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      total += value.byteLength;
      if (total > limit) {
        try { await reader.cancel(); } catch { /* already closed */ }
        return { ok: false };
      }
      chunks.push(value);
    }
  } catch {
    try { await reader.cancel(); } catch { /* already closed */ }
    return { ok: false };
  }
  const body = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) { body.set(chunk, offset); offset += chunk.byteLength; }
  return { ok: true, request: new Request(request, { body }) };
}

export function checkRateLimit(key: string, limit: number): boolean {
  const now = Date.now();
  if (rateLimitMap.size > 2_000) {
    for (const [entryKey, entry] of rateLimitMap) {
      if (entry.resetAt <= now) rateLimitMap.delete(entryKey);
    }
    // Hard bound against memory exhaustion DoS if rapid flood of unique keys occurs
    if (rateLimitMap.size > 2_000) {
      const excess = rateLimitMap.size - 2_000;
      let removed = 0;
      for (const entryKey of rateLimitMap.keys()) {
        rateLimitMap.delete(entryKey);
        removed += 1;
        if (removed >= excess) break;
      }
    }
  }
  const current = rateLimitMap.get(key);

  if (!current || current.resetAt <= now) {
    rateLimitMap.set(key, { count: 1, resetAt: now + RATE_LIMIT_WINDOW_MS });
    return true;
  }

  if (current.count >= limit) return false;
  current.count += 1;
  return true;
}

type RateLimitBindingLike = { limit(options: { key: string }): Promise<{ success: boolean }> };

/**
 * Uses a Cloudflare Rate Limiting binding (shared across isolates) when one is configured.
 * Falls back to the in-memory limiter when the binding is missing (local dev, tests).
 * If the binding call itself throws, fall back too, so a platform hiccup never blocks users.
 */
export async function checkRateLimitWithBinding(
  binding: RateLimitBindingLike | undefined,
  key: string,
  fallbackLimit: number,
): Promise<boolean> {
  if (!binding) return checkRateLimit(key, fallbackLimit);
  try {
    const { success } = await binding.limit({ key });
    return success;
  } catch {
    return checkRateLimit(key, fallbackLimit);
  }
}
