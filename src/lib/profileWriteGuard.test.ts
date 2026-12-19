import { describe, expect, it } from 'vitest';
import { changedProfileFields, shouldSyncProfileRow } from './profileWriteGuard';

// Measured live: eight saveUserProfile calls in one idle minute on a page nobody touched, each one
// a users read plus an update. A save that carries what the row already holds must send nothing.

describe('a profile save sends only what changed', () => {
  it('sends nothing when every field already matches the row', () => {
    const row = {
      name: 'Youssef Badawy',
      photo_url: 'https://cdn/photo.webp',
      bio: 'مطور المنصه بس',
      location: 'كفرالشيخ',
      cover_url: null,
      custom_id: 'youssef_badawy',
      is_premium: true,
      plan_name: 'Pro',
      email: 'youssef@example.com',
    };
    const intended = {
      uid: 'u1',
      id: 'u1',
      name: 'Youssef Badawy',
      photo_url: 'https://cdn/photo.webp',
      bio: 'مطور المنصه بس',
      location: 'كفرالشيخ',
      cover_url: undefined,
      custom_id: 'youssef_badawy',
      is_premium: true,
      plan_name: 'Pro',
      email: 'youssef@example.com',
      updated_at: '2026-12-10T18:00:00.000Z',
    };
    expect(changedProfileFields(intended, row)).toEqual({});
  });

  it('treats null, undefined and empty string as the same absence', () => {
    expect(changedProfileFields({ bio: '' }, { bio: null })).toEqual({});
    expect(changedProfileFields({ cover_url: undefined }, { cover_url: null })).toEqual({});
  });

  it('sends exactly the field that changed', () => {
    const row = { name: 'Old', bio: 'same', photo_url: 'https://cdn/photo.webp' };
    const intended = { name: 'New', bio: 'same', photo_url: 'https://cdn/photo.webp', updated_at: 'x' };
    expect(changedProfileFields(intended, row)).toEqual({ name: 'New' });
  });

  it('never sends the identifiers as a change', () => {
    expect(changedProfileFields({ uid: 'u1', id: 'u1' }, { uid: 'u1' })).toEqual({});
  });

  it('with no row to compare against, everything intended is sent', () => {
    expect(changedProfileFields({ name: 'A', bio: '' }, null)).toEqual({ name: 'A', bio: '' });
  });
});

describe('one profile sync per account per page load', () => {
  it('writes once, then never again for the same account', () => {
    expect(shouldSyncProfileRow(null, 'u1')).toBe(true);
    expect(shouldSyncProfileRow('u1', 'u1')).toBe(false);
  });

  it('writes for a different account', () => {
    expect(shouldSyncProfileRow('u1', 'u2')).toBe(true);
  });

  it('never writes without an account', () => {
    expect(shouldSyncProfileRow(null, null)).toBe(false);
    expect(shouldSyncProfileRow('u1', undefined)).toBe(false);
  });
});
