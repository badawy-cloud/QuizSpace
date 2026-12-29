import { describe, expect, it } from 'vitest';
import { checkRateLimitWithBinding, rateLimitMap, requestBodyLimit, readBodyWithinLimit } from './security/rateLimiter';

describe('checkRateLimitWithBinding', () => {
  it('uses the binding result when a binding exists', async () => {
    const allow = { limit: async () => ({ success: true }) };
    const deny = { limit: async () => ({ success: false }) };
    expect(await checkRateLimitWithBinding(allow, 'k1', 1)).toBe(true);
    expect(await checkRateLimitWithBinding(deny, 'k2', 100)).toBe(false);
  });

  it('falls back to the in-memory limiter without a binding', async () => {
    rateLimitMap.delete('fallback-key');
    expect(await checkRateLimitWithBinding(undefined, 'fallback-key', 2)).toBe(true);
    expect(await checkRateLimitWithBinding(undefined, 'fallback-key', 2)).toBe(true);
    expect(await checkRateLimitWithBinding(undefined, 'fallback-key', 2)).toBe(false);
    rateLimitMap.delete('fallback-key');
  });

  it('falls back to the in-memory limiter when the binding throws', async () => {
    const broken = { limit: async () => { throw new Error('down'); } };
    rateLimitMap.delete('broken-key');
    expect(await checkRateLimitWithBinding(broken, 'broken-key', 1)).toBe(true);
    expect(await checkRateLimitWithBinding(broken, 'broken-key', 1)).toBe(false);
    rateLimitMap.delete('broken-key');
  });

  it('lets an OCR batch from a 0.66 MB lecture PDF through the body limit', async () => {
    // Regression 2026-12-29: rendered page images are far heavier than the PDF itself, and the
    // old 2 MB default refused generation with "Request body is too large".
    expect(requestBodyLimit('/api/ai/cosmo-ocr')).toBeGreaterThanOrEqual(6_000_000);
    const body = JSON.stringify({ pages: [{ page: 1, data: 'x'.repeat(4_500_000), mimeType: 'image/jpeg' }] });
    const request = new Request('https://example.test/api/ai/cosmo-ocr', { method: 'POST', body });
    const limited = await readBodyWithinLimit(request, requestBodyLimit('/api/ai/cosmo-ocr'));
    expect(limited.ok).toBe(true);
  });
});
