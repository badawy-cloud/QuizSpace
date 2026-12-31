import type { Env } from '../platform';
import { rankSearchResults } from '../cosmoSearchSources';
import { fetchWithTimeout } from './fetchTimeout';

export function isWebSearchEnabled(env: Env): boolean {
  return typeof env.TAVILY_API_KEY === 'string' && env.TAVILY_API_KEY.trim().length > 0;
}

/**
 * A result URL the chat markdown can actually carry: parsed, http(s) only, and
 * with parentheses percent-encoded, because the renderer's link pattern ends
 * the href at the first ')'. An over-long URL is dropped whole rather than
 * truncated into a link that goes nowhere.
 */
function cleanResultUrl(raw: unknown): string {
  if (typeof raw !== 'string' || raw.length > 2_000) return '';
  try {
    const url = new URL(raw.trim());
    if (url.protocol !== 'http:' && url.protocol !== 'https:') return '';
    return url.toString().replace(/\(/g, '%28').replace(/\)/g, '%29');
  } catch {
    return '';
  }
}

export async function searchWebWithTavily(env: Env, query: string): Promise<Array<{ title: string; url: string; snippet: string }>> {
  if (!isWebSearchEnabled(env)) throw new Error('Web search is not configured on the server.');
  // Awaited inside the Cosmo tool loop (and the search route): a hung provider
  // must fail the search, not hang the whole turn behind keepalives.
  const response = await fetchWithTimeout('https://api.tavily.com/search', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    // Ask for ten, keep five: ranking official/reputable sources first (and
    // dropping social media when anything else exists) needs candidates
    // beyond the provider's first five, which put a Facebook page on top of
    // a dollar-price search live (2026-12-31).
    body: JSON.stringify({ api_key: env.TAVILY_API_KEY, query, search_depth: 'advanced', topic: 'general', max_results: 10, include_answer: false, include_raw_content: false }),
  }, 15_000);
  if (!response.ok) {
    await response.body?.cancel().catch(() => undefined);
    throw new Error(`Web search provider failed (${response.status}).`);
  }
  const payload = await response.json() as { results?: Array<{ title?: string; url?: string; content?: string }> };
  const results = Array.isArray(payload?.results) ? payload.results : [];
  const cleaned = results.slice(0, 10).map(result => ({
    // One line, no brackets: the title becomes markdown link text downstream,
    // where a newline or a ']' breaks the link.
    title: String(result.title || 'Untitled source').replace(/[\[\]\r\n]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 240) || 'Untitled source',
    url: cleanResultUrl(result.url),
    snippet: String(result.content || '').replace(/\s+/g, ' ').trim().slice(0, 900),
  })).filter(result => result.url.length > 0);
  return rankSearchResults(cleaned, 5);
}
