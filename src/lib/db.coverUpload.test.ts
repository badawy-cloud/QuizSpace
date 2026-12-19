import { beforeEach, describe, expect, it, vi } from 'vitest';
import { uploadCoverImage } from './db';

/**
 * A cover is stored in the `avatars` bucket under `covers/<uid>_<timestamp>.<ext>`
 * and the users row keeps only the public URL (not the image bytes). What used to
 * go into that object was the user's original file; now it is the prepared webp.
 * These tests pin what actually reaches storage and what the row keeps.
 */

const mocks = vi.hoisted(() => ({
  upload: vi.fn(),
  getPublicUrl: vi.fn(),
  storageFrom: vi.fn(),
  remove: vi.fn(),
  update: vi.fn(),
  eq: vi.fn(),
  usersFrom: vi.fn(),
}));

vi.mock('./supabaseClient', () => ({
  isSupabaseConfigured: true,
  supabase: {
    storage: { from: mocks.storageFrom },
    from: mocks.usersFrom,
  },
}));

const preparedCover = () => ({
  blob: new Blob(['webp-bytes'], { type: 'image/webp' }),
  contentType: 'image/webp',
  extension: 'webp',
  width: 1600,
  height: 1200,
  converted: true,
});

beforeEach(() => {
  mocks.storageFrom.mockReturnValue({
    upload: mocks.upload,
    getPublicUrl: mocks.getPublicUrl,
    remove: mocks.remove,
  });
  mocks.upload.mockResolvedValue({ error: null });
  mocks.getPublicUrl.mockReturnValue({ data: { publicUrl: 'https://cdn.test/covers/user-1_1700000000000.webp' } });
  mocks.update.mockReturnValue({ eq: mocks.eq });
  mocks.eq.mockResolvedValue({ error: null });
  mocks.usersFrom.mockReturnValue({ update: mocks.update });
});

describe('uploadCoverImage', () => {
  it('uploads the prepared webp instead of the original file', async () => {
    const prepared = preparedCover();
    const prepare = vi.fn(async () => prepared);
    const file = new File([new Uint8Array(4_000_000)], 'IMG_0421.JPG', { type: 'image/jpeg' });

    const url = await uploadCoverImage('user-1', file, prepare);

    expect(prepare).toHaveBeenCalledWith(file);
    expect(mocks.upload).toHaveBeenCalledTimes(1);
    const [path, body, options] = mocks.upload.mock.calls[0];
    expect(path).toMatch(/^covers\/user-1_\d+\.webp$/);
    expect(body).toBe(prepared.blob);
    expect(options).toMatchObject({ contentType: 'image/webp', cacheControl: '31536000', upsert: true });
    expect(url).toBe('https://cdn.test/covers/user-1_1700000000000.webp');
  });

  it('stores the public URL on the users row, not the image bytes', async () => {
    await uploadCoverImage('user-1', new File([new Uint8Array(16)], 'cover.jpg', { type: 'image/jpeg' }), async () =>
      preparedCover(),
    );

    expect(mocks.update).toHaveBeenCalledWith(
      expect.objectContaining({ cover_url: 'https://cdn.test/covers/user-1_1700000000000.webp' }),
    );
    expect(mocks.eq).toHaveBeenCalledWith('uid', 'user-1');
    expect(JSON.stringify(mocks.update.mock.calls[0][0])).not.toContain('data:image');
  });

  it('keeps the jpeg extension when the browser fell back to jpeg', async () => {
    const prepare = async () => ({
      blob: new Blob(['jpeg-bytes'], { type: 'image/jpeg' }),
      contentType: 'image/jpeg',
      extension: 'jpg',
      width: 1600,
      height: 1200,
      converted: true,
    });

    await uploadCoverImage('user-1', new File([new Uint8Array(16)], 'cover.jpg', { type: 'image/jpeg' }), prepare);

    const [path, , options] = mocks.upload.mock.calls[0];
    expect(path).toMatch(/^covers\/user-1_\d+\.jpg$/);
    expect(options).toMatchObject({ contentType: 'image/jpeg' });
  });

  it('never deletes or overwrites an existing cover object', async () => {
    await uploadCoverImage('user-1', new File([new Uint8Array(16)], 'cover.jpg', { type: 'image/jpeg' }), async () =>
      preparedCover(),
    );

    expect(mocks.remove).not.toHaveBeenCalled();
    expect(mocks.upload.mock.calls[0][2]).toMatchObject({ upsert: true });
    expect(mocks.upload.mock.calls[0][0]).not.toMatch(/cover\.jpg$/);
  });

  it('returns null when the upload fails', async () => {
    mocks.upload.mockResolvedValue({ error: { message: 'boom' } });

    const url = await uploadCoverImage(
      'user-1',
      new File([new Uint8Array(16)], 'cover.jpg', { type: 'image/jpeg' }),
      async () => preparedCover(),
    );

    expect(url).toBeNull();
    expect(mocks.update).not.toHaveBeenCalled();
  });
});
