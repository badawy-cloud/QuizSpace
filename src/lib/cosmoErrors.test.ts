import { describe, expect, it } from 'vitest';
import { COSMO_BUSY_TEXT, COSMO_BUSY_TEXT_EN, COSMO_GENERIC_TEXT, COSMO_IMAGE_UNREADABLE_TEXT, cosmoErrorMessage, isProviderDiagnostic } from './cosmoErrors';

describe('cosmoErrorMessage', () => {
  it('replaces a provider diagnostic with a clean Arabic line', () => {
    expect(cosmoErrorMessage(new Error('xkiro cohere/command-a-plus failed (429)'), true)).toBe(COSMO_BUSY_TEXT);
    expect(cosmoErrorMessage(new Error('inception mercury-3 failed (502)'), true)).toBe(COSMO_BUSY_TEXT);
    expect(cosmoErrorMessage(new Error('xkiro cohere/command-a-plus failed (429)'), false)).not.toContain('xkiro');
  });

  it('never shows a provider name, a model name or a status code', () => {
    const shown = cosmoErrorMessage(new Error('xkiro cohere/command-a-plus failed (429)'), true);
    expect(shown).not.toMatch(/xkiro|cohere|429|failed/i);
  });

  it('keeps a real message the app wrote itself, such as the daily limit', () => {
    const limit = 'وصلت للحد اليومي لطلبات كوزمو (120 طلب في اليوم).';
    expect(cosmoErrorMessage(new Error(limit), true)).toBe(limit);
  });

  it('says it could not read the picture when the pages could not be transcribed', () => {
    const chain = new Error('xkiro cohere/command-a-plus failed (429) | then | 5016: Prior to using this model, you must submit the prompt agree');
    expect(cosmoErrorMessage(chain, true, { imageUnreadable: true })).toBe(COSMO_IMAGE_UNREADABLE_TEXT);
    expect(cosmoErrorMessage(new Error('empty'), true, { imageUnreadable: true })).toBe(COSMO_IMAGE_UNREADABLE_TEXT);
    expect(cosmoErrorMessage(chain, false, { imageUnreadable: true })).not.toMatch(/xkiro|cohere|429|5016/i);
    // Without an unreadable picture the same failure is still the busy line.
    expect(cosmoErrorMessage(chain, true)).toBe(COSMO_BUSY_TEXT);
    // A message the app wrote itself still wins: the daily cap is not an unreadable picture.
    const limit = 'وصلت للحد اليومي لطلبات كوزمو (120 طلب في اليوم).';
    expect(cosmoErrorMessage(new Error(limit), true, { imageUnreadable: true })).toBe(limit);
  });

  it('shows the busy line when our own deadline aborted the request', () => {
    // What fetch rejects with when the client's own timer fires: never a line for a student to read.
    const aborted = new DOMException('signal is aborted without reason', 'AbortError');
    expect(cosmoErrorMessage(aborted, true)).toBe(COSMO_BUSY_TEXT);
    expect(cosmoErrorMessage(aborted, false)).toBe(COSMO_BUSY_TEXT_EN);
    // The name decides it, because the message text differs between browsers and some are re-wrapped.
    expect(cosmoErrorMessage(Object.assign(new Error('The operation was aborted.'), { name: 'AbortError' }), true)).toBe(COSMO_BUSY_TEXT);
  });

  it('falls back to the generic line for an empty failure', () => {
    expect(cosmoErrorMessage(new Error('empty'), true)).toBe(COSMO_GENERIC_TEXT);
    expect(cosmoErrorMessage(null, true)).toBe(COSMO_GENERIC_TEXT);
  });

  it('recognises a diagnostic', () => {
    expect(isProviderDiagnostic('xkiro cohere/command-a-plus failed (429)')).toBe(true);
    expect(isProviderDiagnostic('وصلت للحد اليومي')).toBe(false);
  });
});
