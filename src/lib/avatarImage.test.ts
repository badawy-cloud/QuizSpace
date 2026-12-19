import { describe, expect, it, vi } from 'vitest';
import {
  AVATAR_IMAGE_MAX_EDGE,
  AVATAR_IMAGE_QUALITY,
  prepareAvatarImage,
} from './avatarImage';
import type { ProfileImageEnv } from './profileImage';

/**
 * An avatar is drawn at 176 px at the very largest, but it used to be stored at
 * whatever size the user picked. These tests pin the size cap and the format, so
 * a 12 MP phone photo cannot go back into the bucket at 12 MP.
 */

const decoded = (width: number, height: number) => ({ width, height }) as unknown as ImageBitmap;

const makeEnv = (overrides: Partial<ProfileImageEnv> = {}): ProfileImageEnv => ({
  decode: vi.fn(async () => decoded(4032, 3024)),
  encode: vi.fn(async (_image, _width, _height, mime) => new Blob(['encoded'], { type: mime })),
  ...overrides,
});

const fileOf = (bytes: number, name: string, type: string) => new File([new Uint8Array(bytes)], name, { type });

describe('prepareAvatarImage', () => {
  it('shrinks a phone photo to the avatar edge and stores it as webp', async () => {
    const env = makeEnv();
    const prepared = await prepareAvatarImage(fileOf(9_000_000, 'IMG_0421.JPG', 'image/jpeg'), env);

    expect(AVATAR_IMAGE_MAX_EDGE).toBe(512);
    expect(env.encode).toHaveBeenCalledTimes(1);
    expect(env.encode).toHaveBeenCalledWith(expect.anything(), 512, 384, 'image/webp', AVATAR_IMAGE_QUALITY);
    expect(prepared).toMatchObject({
      contentType: 'image/webp',
      extension: 'webp',
      width: 512,
      height: 384,
      converted: true,
    });
  });

  it('caps the long edge of a portrait photo', async () => {
    const env = makeEnv({ decode: vi.fn(async () => decoded(600, 900)) });
    const prepared = await prepareAvatarImage(fileOf(2_000_000, 'portrait.jpg', 'image/jpeg'), env);

    expect(prepared).toMatchObject({ width: 341, height: 512 });
  });

  it('leaves a small avatar at its own size but still stores webp', async () => {
    const env = makeEnv({ decode: vi.fn(async () => decoded(200, 200)) });
    const prepared = await prepareAvatarImage(fileOf(40_000, 'me.png', 'image/png'), env);

    expect(env.encode).toHaveBeenCalledWith(expect.anything(), 200, 200, 'image/webp', AVATAR_IMAGE_QUALITY);
    expect(prepared).toMatchObject({ width: 200, height: 200, extension: 'webp' });
  });

  it('stores jpeg when the browser cannot encode webp', async () => {
    const encode = vi.fn(async (_image, _width, _height, mime: string) =>
      mime === 'image/webp' ? null : new Blob(['jpeg'], { type: 'image/jpeg' }),
    );
    const prepared = await prepareAvatarImage(fileOf(9_000_000, 'IMG_0421.JPG', 'image/jpeg'), makeEnv({ encode }));

    expect(prepared).toMatchObject({ contentType: 'image/jpeg', extension: 'jpg', width: 512, height: 384 });
  });

  it('keeps the original file when the image cannot be decoded', async () => {
    const file = fileOf(400_000, 'avatar.HEIC', 'image/heic');
    const prepared = await prepareAvatarImage(file, makeEnv({ decode: vi.fn(async () => null) }));

    expect(prepared.blob).toBe(file);
    expect(prepared).toMatchObject({ contentType: 'image/heic', extension: 'heic', converted: false });
  });

  it('leaves an animated gif alone', async () => {
    const file = fileOf(300_000, 'avatar.gif', 'image/gif');
    const env = makeEnv();
    const prepared = await prepareAvatarImage(file, env);

    expect(env.decode).not.toHaveBeenCalled();
    expect(prepared.blob).toBe(file);
  });
});
