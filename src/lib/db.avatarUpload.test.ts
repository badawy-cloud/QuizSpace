import { beforeEach, describe, expect, it, vi } from 'vitest';
import { uploadAvatar } from './db';

/**
 * The avatar object used to be the user's original file uploaded under the fixed
 * name profile.webp with a hardcoded `image/webp` content type, whatever the file
 * really was. These tests pin what reaches storage: the prepared small image, a
 * name and a content type that match its bytes, and no stale sibling left behind.
 */

const mocks = vi.hoisted(() => ({
  upload: vi.fn(),
  list: vi.fn(),
  remove: vi.fn(),
  getPublicUrl: vi.fn(),
  storageFrom: vi.fn(),
  usersFrom: vi.fn(),
  update: vi.fn(),
  eq: vi.fn(),
}));

vi.mock('./supabaseClient', () => ({
  isSupabaseConfigured: true,
  supabase: {
    storage: { from: mocks.storageFrom },
    from: mocks.usersFrom,
  },
}));

const webpAvatar = () => ({
  blob: new Blob(['webp-bytes'], { type: 'image/webp' }),
  contentType: 'image/webp',
  extension: 'webp',
  width: 512,
  height: 384,
  converted: true,
});

const jpegAvatar = () => ({
  blob: new Blob(['jpeg-bytes'], { type: 'image/jpeg' }),
  contentType: 'image/jpeg',
  extension: 'jpg',
  width: 512,
  height: 384,
  converted: true,
});

const phonePhoto = () => new File([new Uint8Array(9_000_000)], 'IMG_0421.JPG', { type: 'image/jpeg' });

beforeEach(() => {
  mocks.storageFrom.mockReturnValue({
    upload: mocks.upload,
    list: mocks.list,
    remove: mocks.remove,
    getPublicUrl: mocks.getPublicUrl,
  });
  mocks.upload.mockResolvedValue({ error: null });
  mocks.list.mockResolvedValue({ data: [] });
  mocks.remove.mockResolvedValue({ data: null });
  mocks.getPublicUrl.mockReturnValue({ data: { publicUrl: 'https://cdn.test/avatars/user-1/profile.webp' } });
  mocks.update.mockReturnValue({ eq: mocks.eq });
  mocks.eq.mockResolvedValue({ error: null });
  mocks.usersFrom.mockReturnValue({ update: mocks.update });
});

describe('uploadAvatar', () => {
  it('uploads the prepared avatar instead of the original file', async () => {
    const prepared = webpAvatar();
    const prepare = vi.fn(async () => prepared);
    const file = phonePhoto();

    const url = await uploadAvatar('user-1', file, prepare);

    expect(prepare).toHaveBeenCalledWith(file);
    expect(mocks.upload).toHaveBeenCalledTimes(1);
    const [path, body, options] = mocks.upload.mock.calls[0];
    expect(path).toBe('avatars/user-1/profile.webp');
    expect(body).toBe(prepared.blob);
    expect(options).toMatchObject({ contentType: 'image/webp', cacheControl: '31536000', upsert: true });
    expect(url).toBe('https://cdn.test/avatars/user-1/profile.webp?v=' + url.split('?v=')[1]);
    expect(Number(url.split('?v=')[1])).toBeGreaterThan(0);
  });

  it('labels the stored object with the type it really is when the browser fell back to jpeg', async () => {
    const prepare = async () => jpegAvatar();

    await uploadAvatar('user-1', phonePhoto(), prepare);

    const [path, body, options] = mocks.upload.mock.calls[0];
    expect(path).toBe('avatars/user-1/profile.jpg');
    expect((body as Blob).type).toBe('image/jpeg');
    expect(options).toMatchObject({ contentType: 'image/jpeg' });
  });

  it('removes stale files from the folder but keeps the avatar just written', async () => {
    mocks.list.mockResolvedValue({ data: [{ name: 'profile.webp' }, { name: '1699999999.png' }] });

    await uploadAvatar('user-1', phonePhoto(), async () => webpAvatar());

    expect(mocks.remove).toHaveBeenCalledWith(['avatars/user-1/1699999999.png']);
  });

  it('replaces an older webp when the new avatar is stored as jpeg', async () => {
    mocks.list.mockResolvedValue({ data: [{ name: 'profile.webp' }] });

    await uploadAvatar('user-1', phonePhoto(), async () => jpegAvatar());

    expect(mocks.remove).toHaveBeenCalledWith(['avatars/user-1/profile.webp']);
  });

  it('does not touch storage when nothing stale is listed', async () => {
    await uploadAvatar('user-1', phonePhoto(), async () => webpAvatar());

    expect(mocks.remove).not.toHaveBeenCalled();
  });

  it('returns null when the upload fails', async () => {
    mocks.upload.mockResolvedValue({ error: { message: 'boom' } });

    const url = await uploadAvatar('user-1', phonePhoto(), async () => webpAvatar());

    expect(url).toBeNull();
    expect(mocks.list).not.toHaveBeenCalled();
  });
});
