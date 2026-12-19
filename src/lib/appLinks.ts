/**
 * Follows an internal app link stored on a notification (for example '/#/offer/<slug>').
 * Only same-app hash routes are followed; anything else returns false so callers can
 * safely ignore links they do not recognise (no open redirects).
 */
export function openAppLink(link: string | null | undefined): boolean {
  if (!link) return false;
  const trimmed = link.trim();
  const hash = trimmed.startsWith('/#') ? trimmed.slice(1) : trimmed;
  if (!hash.startsWith('#/')) return false;
  window.history.pushState(null, '', `${window.location.pathname}${hash}`);
  return true;
}

/** True when a notification link points at a single offer page. */
export function isOfferLink(link: string | null | undefined): boolean {
  if (!link) return false;
  const trimmed = link.trim();
  const hash = trimmed.startsWith('/#') ? trimmed.slice(1) : trimmed;
  return /^#\/?offer\/[a-z0-9-]+/i.test(hash);
}
