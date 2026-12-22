import { describe, expect, it } from 'vitest';
import { OCR_REFUSAL_MESSAGE, outcomeIsRefusal, refusalRecord } from './ocrRefusal';

const QUOTA = { page: 1, provider: '', model: '', message: '4006: you have used up your daily free allocation of 10,000 neurons, please upgrade to Cloudflare Workers Paid plan' };

describe('a refusal is not an empty file', () => {
  it('recognises a quota refusal on every page', () => {
    expect(outcomeIsRefusal({ failed: [1, 2, 3], pages: 3, failures: [QUOTA] })).toBe(true);
  });

  it('does not call a blank file a refusal', () => {
    expect(outcomeIsRefusal({ failed: [1, 2], pages: 2, failures: [] })).toBe(false);
    expect(outcomeIsRefusal({ failed: [1, 2], pages: 2, failures: undefined })).toBe(false);
  });

  it('does not call a partial failure a refusal', () => {
    expect(outcomeIsRefusal({ failed: [2], pages: 7, failures: [QUOTA] })).toBe(false);
  });

  it('says what a member should read', () => {
    expect(OCR_REFUSAL_MESSAGE).toContain('خدمة القراءة');
    expect(OCR_REFUSAL_MESSAGE).toContain('لم يتم إنشاء أي أسئلة');
  });

  it('keeps the provider words in the record', () => {
    expect(refusalRecord({ failed: [1], pages: 1, failures: [QUOTA] })).toContain('4006');
    expect(refusalRecord({ failed: [1], pages: 1, failures: [QUOTA] })).toContain('1/1');
  });
});
