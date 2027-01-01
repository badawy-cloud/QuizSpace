import { describe, expect, it } from 'vitest';
import { applyNoStoreToBody, isNoStoreRequest } from './cosmoNoStore';

describe('cosmo no-store flag', () => {
  it('accepts noStore and incognito, nothing else', () => {
    expect(isNoStoreRequest({ noStore: true })).toBe(true);
    expect(isNoStoreRequest({ incognito: true })).toBe(true);
    expect(isNoStoreRequest({ noStore: 'true' })).toBe(false);
    expect(isNoStoreRequest({ noStore: 1 })).toBe(false);
    expect(isNoStoreRequest({})).toBe(false);
    expect(isNoStoreRequest(null)).toBe(false);
    expect(isNoStoreRequest('noStore')).toBe(false);
  });

  it('strips the conversation identity so nothing can write into a thread', () => {
    const body: any = { prompt: 'hi', noStore: true, conversationId: 'conv-1', clientMessageId: 'm1' };
    expect(applyNoStoreToBody(body)).toBe(true);
    expect(body.conversationId).toBeUndefined();
    expect(body.noStore).toBe(true);
  });

  it('leaves ordinary turns untouched', () => {
    const body: any = { prompt: 'hi', conversationId: 'conv-1' };
    expect(applyNoStoreToBody(body)).toBe(false);
    expect(body.conversationId).toBe('conv-1');
  });
});
