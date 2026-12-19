import { describe, expect, it, vi } from 'vitest';
import {
  COVER_IMAGE_MAX_EDGE,
  COVER_IMAGE_QUALITY,
  fitCoverWithin,
  prepareCoverImage,
  type CoverImageEnv,
} from './coverImage';

/**
 * Cover uploads used to store whatever the user picked, at its original size and
 * format. These tests pin the two halves of the fix: the geometry (shrunk to the
 * maximum edge, never upscaled) and the format (webp, with jpeg only when the
 * browser cannot encode webp).
 */

const decoded = (width: number, height: number) => ({ width, height }) as unknown as ImageBitmap;

const makeEnv = (overrides: Partial<CoverImageEnv> = {}): CoverImageEnv => ({
  decode: vi.fn(async () => decoded(4000, 3000)),
  encode: vi.fn(async (_image, _width, _height, mime) => new Blob(['encoded'], { type: mime })),
  ...overrides,
});

const fileOf = (bytes: number, name: string, type: string) =>
  new File([new Uint8Array(bytes)], name, { type });

describe('fitCoverWithin', () => {
  it('scales a landscape photo down so its long edge is the maximum', () => {
    expect(fitCoverWithin(4000, 3000)).toEqual({ width: 1600, height: 1200 });
  });

  it('scales a portrait photo by its long edge', () => {
    expect(fitCoverWithin(1200, 3000)).toEqual({ width: 640, height: 1600 });
  });

  it('leaves an already small cover at its own size', () => {
    expect(fitCoverWithin(800, 600)).toEqual({ width: 800, height: 600 });
  });

  it('never upscales', () => {
    const fitted = fitCoverWithin(320, 200);
    expect(fitted).toEqual({ width: 320, height: 200 });
  });

  it('keeps the edge cap configurable and off by size', () => {
    expect(COVER_IMAGE_MAX_EDGE).toBe(1600);
    expect(fitCoverWithin(3200, 1000, 800)).toEqual({ width: 800, height: 250 });
  });
});

describe('prepareCoverImage', () => {
  it('shrinks a large camera photo and stores it as webp', async () => {
    const env = makeEnv();
    const prepared = await prepareCoverImage(fileOf(4_000_000, 'IMG_0421.JPG', 'image/jpeg'), env);

    expect(env.encode).toHaveBeenCalledTimes(1);
    expect(env.encode).toHaveBeenCalledWith(expect.anything(), 1600, 1200, 'image/webp', COVER_IMAGE_QUALITY);
    expect(prepared).toMatchObject({
      contentType: 'image/webp',
      extension: 'webp',
      width: 1600,
      height: 1200,
      converted: true,
    });
    expect(prepared.blob.type).toBe('image/webp');
  });

  it('still stores webp for a cover that needs no resizing', async () => {
    const env = makeEnv({ decode: vi.fn(async () => decoded(800, 600)) });
    const prepared = await prepareCoverImage(fileOf(300_000, 'small.png', 'image/png'), env);

    expect(env.encode).toHaveBeenCalledWith(expect.anything(), 800, 600, 'image/webp', COVER_IMAGE_QUALITY);
    expect(prepared.extension).toBe('webp');
  });

  it('stores jpeg when the browser cannot encode webp', async () => {
    const encode = vi.fn(async (_image, _width, _height, mime: string) =>
      mime === 'image/webp' ? null : new Blob(['jpeg'], { type: 'image/jpeg' }),
    );
    const prepared = await prepareCoverImage(
      fileOf(4_000_000, 'IMG_0421.JPG', 'image/jpeg'),
      makeEnv({ encode }),
    );

    expect(encode).toHaveBeenCalledTimes(2);
    expect(prepared).toMatchObject({ contentType: 'image/jpeg', extension: 'jpg', width: 1600, height: 1200 });
  });

  it('keeps the original file when the image cannot be decoded', async () => {
    const file = fileOf(500_000, 'cover.PNG', 'image/png');
    const env = makeEnv({ decode: vi.fn(async () => null) });
    const prepared = await prepareCoverImage(file, env);

    expect(prepared.blob).toBe(file);
    expect(prepared).toMatchObject({ contentType: 'image/png', extension: 'png', converted: false });
  });

  it('keeps the original file when decoding throws', async () => {
    const file = fileOf(500_000, 'cover.jpg', 'image/jpeg');
    const env = makeEnv({
      decode: vi.fn(async () => {
        throw new Error('decode failed');
      }),
    });
    const prepared = await prepareCoverImage(file, env);

    expect(prepared.blob).toBe(file);
    expect(prepared.converted).toBe(false);
  });

  it('leaves an animated gif alone instead of flattening it', async () => {
    const file = fileOf(900_000, 'cover.gif', 'image/gif');
    const env = makeEnv();
    const prepared = await prepareCoverImage(file, env);

    expect(env.decode).not.toHaveBeenCalled();
    expect(prepared.blob).toBe(file);
  });
});
