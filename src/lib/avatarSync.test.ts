import { describe, expect, it } from 'vitest';
import { resolveAvatarSync } from './avatarSync';

// A failed read must never write a default over a real photo. The live case: the users row did
// not come back inside the read window, the auth sync decided the member had no avatar, and it
// wrote a preset path over the photo_url of someone whose upload had just succeeded.

describe('the auth sync never replaces a real avatar with a default', () => {
  it('writes nothing when the row could not be read, and still shows something', () => {
    const decision = resolveAvatarSync({
      rowRead: false,
      rowPhoto: null,
      metaPhoto: '',
      fallback: '/presets/boy.webp',
    });
    expect(decision.write).toBeNull();
    expect(decision.photoURL).toBe('/presets/boy.webp');
  });

  it('leaves a photo the member already has untouched', () => {
    const decision = resolveAvatarSync({
      rowRead: true,
      rowPhoto: 'https://storage.example/upload-13498.webp',
      metaPhoto: '',
      fallback: '/presets/boy.webp',
    });
    expect(decision.write).toBeNull();
    expect(decision.photoURL).toBe('https://storage.example/upload-13498.webp');
  });

  it('gives a default only to a row that was read and has no photo at all', () => {
    const decision = resolveAvatarSync({
      rowRead: true,
      rowPhoto: '',
      metaPhoto: '',
      fallback: '/presets/boy.webp',
    });
    expect(decision.write).toBe('/presets/boy.webp');
    expect(decision.photoURL).toBe('/presets/boy.webp');
  });

  it('uses the provider avatar without rewriting the row', () => {
    const decision = resolveAvatarSync({
      rowRead: true,
      rowPhoto: null,
      metaPhoto: 'https://lh3.googleusercontent.com/a/abc',
      fallback: '/presets/boy.webp',
    });
    expect(decision.write).toBeNull();
    expect(decision.photoURL).toBe('https://lh3.googleusercontent.com/a/abc');
  });

  it('treats a whitespace photo as no photo, not as a value', () => {
    const decision = resolveAvatarSync({
      rowRead: true,
      rowPhoto: '   ',
      metaPhoto: '',
      fallback: '/presets/boy.webp',
    });
    expect(decision.write).toBe('/presets/boy.webp');
  });
});
