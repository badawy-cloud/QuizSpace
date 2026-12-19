import JSZip from 'jszip';

export const BADGE_PACK_MAX_IMAGES = 200;
export const BADGE_PACK_MAX_BYTES = 10 * 1024 * 1024;

const MIME_BY_EXT: Record<string, string> = { png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', webp: 'image/webp', gif: 'image/gif' };

export type BadgePackItem = { id: string; pack: string; fileName: string; name: string; file: File };
export type BadgePackSkip = { name: string; reason: 'unsupported' | 'too-large' | 'over-limit' | 'bad-zip' };

/** "blue-check_3d.PNG" becomes "blue check 3d". */
export function badgeNameFromFile(fileName: string): string {
  const base = fileName.split('/').pop() || fileName;
  const stem = base.replace(/\.[^.]+$/, '');
  return stem.replace(/[_-]+/g, ' ').replace(/\s+/g, ' ').trim() || 'badge';
}

export function badgeImageMime(fileName: string): string | null {
  const ext = fileName.split('.').pop()?.toLowerCase() || '';
  return MIME_BY_EXT[ext] || null;
}

function isIgnoredEntry(path: string): boolean {
  return path.split('/').some(part => part.startsWith('.') || part === '__MACOSX' || part === 'Thumbs.db');
}

/** Opens each zip in the browser and returns its images plus everything it skipped. */
export async function readBadgePacks(zips: File[]): Promise<{ items: BadgePackItem[]; skipped: BadgePackSkip[] }> {
  const items: BadgePackItem[] = [];
  const skipped: BadgePackSkip[] = [];
  for (const zipFile of zips) {
    let zip: JSZip;
    try { zip = await JSZip.loadAsync(zipFile); } catch { skipped.push({ name: zipFile.name, reason: 'bad-zip' }); continue; }
    const entries = Object.values(zip.files).filter(entry => !entry.dir && !isIgnoredEntry(entry.name));
    for (const entry of entries) {
      const mime = badgeImageMime(entry.name);
      if (!mime) { skipped.push({ name: entry.name, reason: 'unsupported' }); continue; }
      if (items.length >= BADGE_PACK_MAX_IMAGES) { skipped.push({ name: entry.name, reason: 'over-limit' }); continue; }
      const blob = await entry.async('blob');
      if (blob.size > BADGE_PACK_MAX_BYTES) { skipped.push({ name: entry.name, reason: 'too-large' }); continue; }
      const fileName = entry.name.split('/').pop() || entry.name;
      items.push({
        id: `${zipFile.name}:${entry.name}:${items.length}`,
        pack: zipFile.name,
        fileName,
        name: badgeNameFromFile(fileName),
        file: new File([blob], fileName, { type: mime }),
      });
    }
  }
  return { items, skipped };
}

export function isDuplicateBadgeName(name: string, existing: string[]): boolean {
  const key = name.trim().toLowerCase();
  return existing.some(value => value.trim().toLowerCase() === key);
}
