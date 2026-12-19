/**
 * Discourages saving the site's images and videos the easy ways:
 * long-press "Save image", right-click "Save as", drag-to-desktop, the video
 * player's download button / picture-in-picture, and the Android "download
 * video" overlay.
 *
 * This is deterrence only. Screenshots, screen recording and browser dev
 * tools cannot be blocked by any web page.
 *
 * Opt out per element with `data-allow-download` on the media element or any
 * ancestor. Text selection, copy, buttons, links and file uploads are never
 * touched: only events whose target is an img/video/canvas/picture are
 * cancelled.
 */
const MEDIA_SELECTOR = 'img, video, picture, canvas';
const ALLOW_SELECTOR = '[data-allow-download]';

export function isProtectedMediaTarget(target: EventTarget | null): boolean {
  if (!(target instanceof Element)) return false;
  const media = target.closest(MEDIA_SELECTOR);
  if (!media) return false;
  return !media.closest(ALLOW_SELECTOR);
}

export function hardenVideo(video: HTMLVideoElement): void {
  if (video.closest(ALLOW_SELECTOR)) return;
  video.setAttribute('controlsList', 'nodownload noremoteplayback');
  video.setAttribute('disablePictureInPicture', '');
  video.setAttribute('disableRemotePlayback', '');
  video.disablePictureInPicture = true;
}

export function installMediaProtection(doc: Document = document): () => void {
  const block = (event: Event) => {
    if (isProtectedMediaTarget(event.target)) event.preventDefault();
  };
  doc.addEventListener('contextmenu', block, true);
  doc.addEventListener('dragstart', block, true);

  const hardenAll = (root: ParentNode) => {
    root.querySelectorAll?.('video').forEach((v) => hardenVideo(v as HTMLVideoElement));
  };
  hardenAll(doc);
  const observer = new MutationObserver((mutations) => {
    for (const mutation of mutations) {
      mutation.addedNodes.forEach((node) => {
        if (!(node instanceof Element)) return;
        if (node instanceof HTMLVideoElement) hardenVideo(node);
        hardenAll(node);
      });
    }
  });
  observer.observe(doc.documentElement, { childList: true, subtree: true });

  return () => {
    doc.removeEventListener('contextmenu', block, true);
    doc.removeEventListener('dragstart', block, true);
    observer.disconnect();
  };
}
