/**
 * Audio links a Cosmo reply can carry.
 *
 * The reply is text, and a player is only worth showing when the destination really is a sound file: an
 * extension is all we can know before the browser tries to fetch it, so anything else stays a link.
 */
const AUDIO_EXTENSIONS = ['mp3', 'ogg', 'oga', 'm4a', 'wav', 'aac', 'opus', 'flac'];

export function isAudioUrl(href: string): boolean {
  let pathname = href;
  try {
    const url = new URL(href, 'https://quiz-space.live');
    if (url.protocol !== 'http:' && url.protocol !== 'https:') return false;
    pathname = url.pathname;
  } catch {
    return false;
  }
  const clean = pathname.split('?')[0].split('#')[0].toLowerCase();
  const dot = clean.lastIndexOf('.');
  if (dot < 0) return false;
  return AUDIO_EXTENSIONS.includes(clean.slice(dot + 1));
}

/** mm:ss, and an unknown length reads as 0:00 rather than NaN. */
export function formatAudioTime(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds < 0) return '0:00';
  const whole = Math.floor(seconds);
  const minutes = Math.floor(whole / 60);
  const rest = whole % 60;
  return `${minutes}:${String(rest).padStart(2, '0')}`;
}
