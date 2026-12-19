import {
  browserProfileImageEnv,
  fitWithin,
  prepareProfileImage,
  type DecodedImage,
  type PreparedProfileImage,
  type ProfileImageEnv,
} from './profileImage';

/**
 * The cover banner: a wide image drawn behind the profile header. It used to be
 * stored exactly as the user picked it, so a 4 MB phone photo stayed 4 MB.
 */

/** Longest edge kept, in px. A cover is drawn as a wide banner; 1600 covers 2x on a phone and a laptop. */
export const COVER_IMAGE_MAX_EDGE = 1600;
export const COVER_IMAGE_QUALITY = 0.82;
export const COVER_IMAGE_MIME = 'image/webp';

export type PreparedCoverImage = PreparedProfileImage;
export type CoverDecodedImage = DecodedImage;
export type CoverImageEnv = ProfileImageEnv;

/**
 * Scale a source image down to fit inside `maxEdge` on its longest side.
 * Never upscales: a cover that is already small keeps its own size.
 */
export function fitCoverWithin(
  width: number,
  height: number,
  maxEdge: number = COVER_IMAGE_MAX_EDGE,
): { width: number; height: number } {
  return fitWithin(width, height, maxEdge);
}

/** Shrink a cover to `COVER_IMAGE_MAX_EDGE` and encode it as webp, with jpeg and original-bytes fallbacks. */
export async function prepareCoverImage(
  file: Blob,
  env: ProfileImageEnv = browserProfileImageEnv,
): Promise<PreparedCoverImage> {
  return prepareProfileImage(file, {
    maxEdge: COVER_IMAGE_MAX_EDGE,
    quality: COVER_IMAGE_QUALITY,
    env,
  });
}
