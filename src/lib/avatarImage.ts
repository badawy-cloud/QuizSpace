import {
  browserProfileImageEnv,
  prepareProfileImage,
  type PreparedProfileImage,
  type ProfileImageEnv,
} from './profileImage';

/**
 * The avatar: drawn at 176 px at the very largest (the profile header), and at
 * 24-48 px in lists, comments and the leaderboard. It used to be uploaded whole,
 * so a 12 MP photo was stored at 12 MP and every one of those renders paid for it.
 */

/** Longest edge kept, in px: the 176 px header at ~3x. */
export const AVATAR_IMAGE_MAX_EDGE = 512;
export const AVATAR_IMAGE_QUALITY = 0.85;

export type PreparedAvatarImage = PreparedProfileImage;

/** Shrink an avatar to `AVATAR_IMAGE_MAX_EDGE` and encode it as webp, with jpeg and original-bytes fallbacks. */
export async function prepareAvatarImage(
  file: Blob,
  env: ProfileImageEnv = browserProfileImageEnv,
): Promise<PreparedAvatarImage> {
  return prepareProfileImage(file, {
    maxEdge: AVATAR_IMAGE_MAX_EDGE,
    quality: AVATAR_IMAGE_QUALITY,
    env,
  });
}
