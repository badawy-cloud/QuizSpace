import { describe, expect, it } from 'vitest';
import { DEFAULT_TTS_PROVIDER, resolveStoredProvider, ttsProviderChain } from './munsitVoice';

describe('narration provider chain', () => {
  it('carries narration on Speechify by default', () => {
    expect(DEFAULT_TTS_PROVIDER).toBe('speechify');
    expect(resolveStoredProvider(null)).toBe('speechify');
    expect(resolveStoredProvider('speechify')).toBe('speechify');
  });

  it('honours a learner who picked Munsit', () => {
    expect(resolveStoredProvider('munsit')).toBe('munsit');
  });

  it('falls back to the other provider instead of straight to the browser voice', () => {
    expect(ttsProviderChain('speechify')).toEqual(['speechify', 'munsit']);
    expect(ttsProviderChain('munsit')).toEqual(['munsit', 'speechify']);
  });
});
