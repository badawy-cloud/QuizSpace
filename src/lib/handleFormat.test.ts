import { describe, expect, it } from 'vitest';
import { handleFormatError, normalizeHandle } from './handleFormat';

// Census 31 Dec 2026: 5 handles set, 4 fit 3-24, one legacy 2-char handle,
// 'cosmo' (reserved) already in use. New/changed handles follow the rule;
// the handle already on the account is never judged.
describe('handle format', () => {
  it('accepts the shared 3-24 alphabet, including 21-24 the web used to refuse', () => {
    expect(handleFormatError('youssef_badawy')).toBeNull();
    expect(handleFormatError('a'.repeat(24))).toBeNull();
    expect(handleFormatError('@Ahmed_Dev')).toBeNull();
    expect(handleFormatError('')).toBeNull();
  });

  it('refuses short, long, spaced, Arabic and symbol handles in Arabic', () => {
    for (const bad of ['ab', 'a'.repeat(25), 'ahmed dev', 'أحمد', 'ahmed-dev', 'ahmed.dev']) {
      expect(handleFormatError(bad)).toContain('٣ لـ ٢٤');
    }
  });

  it('refuses reserved platform words for a new handle', () => {
    expect(handleFormatError('admin')).toContain('محجوز');
    expect(handleFormatError('cosmo')).toContain('محجوز');
  });

  it('never judges the handle already on the account', () => {
    expect(handleFormatError('ab', 'ab')).toBeNull();
    expect(handleFormatError('cosmo', 'cosmo')).toBeNull();
    expect(handleFormatError('admin', 'youssef_badawy')).toContain('محجوز');
  });

  it('normalizes @, case and spaces the way the server stores it', () => {
    expect(normalizeHandle(' @Ahmed_Dev ')).toBe('ahmed_dev');
  });
});
