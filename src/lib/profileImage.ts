/**
 * Shared browser-side preparation for the profile images a user uploads: the
 * cover banner and the avatar. Both used to be stored exactly as picked, at the
 * original pixel size and weight, and then downloaded on every profile, list,
 * leaderboard and comment render.
 *
 * Everything here runs before the upload, so storage and every later read only
 * ever see the small encoded image.
 */

export const PROFILE_IMAGE_QUALITY = 0.82;

const EXTENSION_BY_MIME: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/jpg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'image/gif': 'gif',
  'image/avif': 'avif',
  'image/heic': 'heic',
  'image/heif': 'heif',
};

export type PreparedProfileImage = {
  blob: Blob;
  contentType: string;
  extension: string;
  /** Encoded size, or 0 when the original bytes were kept. */
  width: number;
  height: number;
  /** True when the bytes were decoded and re-encoded; false when the original file was passed through. */
  converted: boolean;
};

export type DecodedImage = ImageBitmap | HTMLImageElement | HTMLCanvasElement;

export type ProfileImageEnv = {
  decode: (file: Blob) => Promise<DecodedImage | null>;
  encode: (
    image: DecodedImage,
    width: number,
    height: number,
    mime: string,
    quality: number,
  ) => Promise<Blob | null>;
};

export type ProfileImageOptions = {
  /** Longest edge kept, in px. */
  maxEdge: number;
  quality?: number;
  env?: ProfileImageEnv;
};

/**
 * Scale a source image down to fit inside `maxEdge` on its longest side.
 * Never upscales: an image that is already small keeps its own size.
 */
export function fitWithin(
  width: number,
  height: number,
  maxEdge: number,
): { width: number; height: number } {
  const sourceWidth = Number.isFinite(width) && width > 0 ? Math.round(width) : 0;
  const sourceHeight = Number.isFinite(height) && height > 0 ? Math.round(height) : 0;
  if (!sourceWidth || !sourceHeight) return { width: 1, height: 1 };
  const longest = Math.max(sourceWidth, sourceHeight);
  if (longest <= maxEdge) return { width: sourceWidth, height: sourceHeight };
  const scale = maxEdge / longest;
  return {
    width: Math.max(1, Math.round(sourceWidth * scale)),
    height: Math.max(1, Math.round(sourceHeight * scale)),
  };
}

function fileNameOf(file: Blob): string {
  const name = (file as File).name;
  return typeof name === 'string' ? name : '';
}

function extensionOf(file: Blob): string {
  const byMime = EXTENSION_BY_MIME[(file.type || '').toLowerCase()];
  if (byMime) return byMime;
  const byName = fileNameOf(file).split('.').pop()?.toLowerCase().replace(/[^a-z0-9]/g, '');
  return byName && byName.length <= 5 ? byName : 'jpg';
}

function keepOriginal(file: Blob): PreparedProfileImage {
  return {
    blob: file,
    contentType: file.type || 'image/jpeg',
    extension: extensionOf(file),
    width: 0,
    height: 0,
    converted: false,
  };
}

export const browserProfileImageEnv: ProfileImageEnv = {
  async decode(file) {
    if (typeof createImageBitmap === 'function') {
      try {
        return await createImageBitmap(file);
      } catch {
        /* fall through to the <img> path */
      }
    }
    if (typeof document === 'undefined' || typeof Image === 'undefined') return null;
    return await new Promise<DecodedImage | null>((resolve) => {
      const objectUrl = URL.createObjectURL(file);
      const image = new Image();
      image.onload = () => {
        URL.revokeObjectURL(objectUrl);
        resolve(image);
      };
      image.onerror = () => {
        URL.revokeObjectURL(objectUrl);
        resolve(null);
      };
      image.src = objectUrl;
    });
  },

  async encode(image, width, height, mime, quality) {
    const hasOffscreen = typeof OffscreenCanvas === 'function';
    if (!hasOffscreen && typeof document === 'undefined') return null;
    const canvas: any = hasOffscreen
      ? new OffscreenCanvas(width, height)
      : Object.assign(document.createElement('canvas'), { width, height });
    const context = canvas.getContext('2d');
    if (!context) return null;
    if ('imageSmoothingQuality' in context) context.imageSmoothingQuality = 'high';
    context.drawImage(image as any, 0, 0, width, height);
    if (typeof canvas.convertToBlob === 'function') {
      try {
        const blob: Blob = await canvas.convertToBlob({ type: mime, quality });
        return blob.type === mime ? blob : null;
      } catch {
        return null;
      }
    }
    if (typeof canvas.toBlob !== 'function') return null;
    return await new Promise<Blob | null>((resolve) => {
      canvas.toBlob((blob: Blob | null) => {
        resolve(blob && blob.type === mime ? blob : null);
      }, mime, quality);
    });
  },
};

/**
 * Shrink an image to `maxEdge` on its longest side and encode it as webp.
 *
 * Falls back, in order: jpeg at the same size when the browser cannot produce
 * webp, then the untouched original when the image cannot be decoded at all, so
 * an upload never fails because of the conversion.
 */
export async function prepareProfileImage(
  file: Blob,
  options: ProfileImageOptions,
): Promise<PreparedProfileImage> {
  const { maxEdge, quality = PROFILE_IMAGE_QUALITY, env = browserProfileImageEnv } = options;
  if (file.type && !file.type.toLowerCase().startsWith('image/')) return keepOriginal(file);
  // An animated gif is the one image where re-encoding would delete something the
  // user chose (the animation), so it is stored as it came in.
  if (file.type?.toLowerCase() === 'image/gif') return keepOriginal(file);

  let decoded: DecodedImage | null = null;
  try {
    decoded = await env.decode(file);
  } catch {
    decoded = null;
  }
  if (!decoded) return keepOriginal(file);

  const target = fitWithin(decoded.width, decoded.height, maxEdge);

  try {
    const webp = await env.encode(decoded, target.width, target.height, 'image/webp', quality);
    if (webp) {
      return {
        blob: webp,
        contentType: 'image/webp',
        extension: 'webp',
        width: target.width,
        height: target.height,
        converted: true,
      };
    }
    const jpeg = await env.encode(decoded, target.width, target.height, 'image/jpeg', quality);
    if (jpeg) {
      return {
        blob: jpeg,
        contentType: 'image/jpeg',
        extension: 'jpg',
        width: target.width,
        height: target.height,
        converted: true,
      };
    }
  } catch {
    /* fall through to the original */
  }
  return keepOriginal(file);
}
