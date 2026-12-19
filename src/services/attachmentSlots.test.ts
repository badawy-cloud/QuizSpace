import { describe, expect, it } from 'vitest';
import { claimAttachmentSlot } from './attachmentSlots';

const MAX = 10 * 1024 * 1024;

describe('claimAttachmentSlot', () => {
  it('gives the first file the primary slot', () => {
    expect(claimAttachmentSlot(null, null, 2000, MAX)).toBe('primary');
  });

  it('gives a second file the extra slot while the first is still saving', () => {
    // The real sequence: choose A, then choose B before A's save resolves. The primary ref holds a reservation for A,
    // so B must land in the extra slot instead of replacing A.
    const reservation = { sizeBytes: 2000 };
    expect(claimAttachmentSlot(reservation, null, 1500, MAX)).toBe('extra');
  });

  it('replaces nothing and refuses a third file', () => {
    expect(claimAttachmentSlot({ sizeBytes: 2000 }, { sizeBytes: 1500 }, 900, MAX)).toBe('full');
  });

  it('refuses a pair that would go over the shared ceiling', () => {
    expect(claimAttachmentSlot({ sizeBytes: 9 * 1024 * 1024 }, null, 2 * 1024 * 1024, MAX)).toBe('too_big');
  });

  it('keeps the old behaviour of one file up to the ceiling', () => {
    expect(claimAttachmentSlot(null, null, 10 * 1024 * 1024, MAX)).toBe('primary');
  });
});
