import JSZip from 'jszip';
import { describe, expect, it } from 'vitest';
import { badgeImageMime, badgeNameFromFile, isDuplicateBadgeName, readBadgePacks } from './badgePack';

describe('badge pack helpers', () => {
  it('turns filenames into readable names', () => {
    expect(badgeNameFromFile('blue-check_3d.PNG')).toBe('blue check 3d');
    expect(badgeNameFromFile('folder/Gold  Star.webp')).toBe('Gold Star');
  });
  it('maps image extensions only', () => {
    expect(badgeImageMime('a.gif')).toBe('image/gif');
    expect(badgeImageMime('a.txt')).toBeNull();
  });
  it('detects duplicates case-insensitively', () => {
    expect(isDuplicateBadgeName(' Gold Star ', ['gold star'])).toBe(true);
    expect(isDuplicateBadgeName('new', ['gold star'])).toBe(false);
  });
  it('reads images from zips and skips junk', async () => {
    const zip = new JSZip();
    zip.file('pack/one.png', new Uint8Array([1, 2, 3]));
    zip.file('pack/two.gif', new Uint8Array([4]));
    zip.file('pack/notes.txt', 'hi');
    zip.file('__MACOSX/pack/._one.png', new Uint8Array([9]));
    zip.file('.hidden.png', new Uint8Array([9]));
    const file = new File([await zip.generateAsync({ type: 'blob' })], 'pack.zip');
    const result = await readBadgePacks([file, new File(['nope'], 'broken.zip')]);
    expect(result.items.map(i => i.name).sort()).toEqual(['one', 'two']);
    expect(result.items[0].file.type).toMatch(/^image\//);
    expect(result.skipped).toEqual(expect.arrayContaining([{ name: 'pack/notes.txt', reason: 'unsupported' }, { name: 'broken.zip', reason: 'bad-zip' }]));
    expect(result.skipped).toHaveLength(2);
  });
});
