export interface ServiceWorkerRegistrationOptions {
  onUpdateReady?: (registration: ServiceWorkerRegistration) => void;
}

function observeWorkerUpdate(
  registration: ServiceWorkerRegistration,
  onUpdateReady?: (registration: ServiceWorkerRegistration) => void,
) {
  if (!onUpdateReady) return;

  const notifyIfWaiting = () => {
    if (registration.waiting && navigator.serviceWorker.controller) onUpdateReady(registration);
  };

  registration.addEventListener('updatefound', () => {
    const installing = registration.installing;
    if (!installing) return;
    installing.addEventListener('statechange', () => {
      if (installing.state === 'installed') notifyIfWaiting();
    });
  });
  notifyIfWaiting();
}

export async function registerQuizSpaceServiceWorker(
  options: ServiceWorkerRegistrationOptions = {},
): Promise<ServiceWorkerRegistration | null> {
  if (typeof window === 'undefined' || !('serviceWorker' in navigator)) return null;

  try {
    const baseUrl = ((import.meta as any).env?.BASE_URL || '/').replace(/\/?$/, '/');
    const registration = await navigator.serviceWorker.register(`${baseUrl}sw.js`, {
      scope: baseUrl,
      updateViaCache: 'none',
    });
    observeWorkerUpdate(registration, options.onUpdateReady);
    void registration.update();
    return registration;
  } catch (error) {
    console.warn('Service worker registration failed:', error);
    return null;
  }
}

export function activateQuizSpaceServiceWorkerUpdate(registration: ServiceWorkerRegistration): boolean {
  if (!registration.waiting) return false;
  registration.waiting.postMessage({ type: 'SKIP_WAITING' });
  return true;
}

/**
 * Read the bundle the server is serving right now. The navigation handler is network-first, but a
 * browser can still hand back a cached index.html, so this asks for the document itself and reads
 * the module script it points at. Returns null when the answer cannot be read.
 */
export async function detectDeployedBundle(baseUrl: string): Promise<string | null> {
  try {
    const response = await fetch(`${baseUrl}index.html?build-check=${Date.now()}`, { cache: 'no-store' });
    if (!response.ok) return null;
    const html = await response.text();
    const match = html.match(/<script[^>]+type="module"[^>]+src="([^"]+)"/i) || html.match(/src="([^"]*index-[^"]+\.js)"/i);
    return match ? match[1] : null;
  } catch {
    return null;
  }
}

/** The bundle this page is actually running. */
export function currentBundleUrl(): string | null {
  const script = document.querySelector<HTMLScriptElement>('script[type="module"][src]');
  return script ? script.src : null;
}

/** Drop the cached app shell so the next load fetches the deployed document instead of the old one. */
export async function clearQuizSpaceAppShellCache(): Promise<void> {
  if (typeof caches === 'undefined') return;
  try {
    const keys = await caches.keys();
    await Promise.all(keys.filter((key) => key.startsWith('quiz-space-app-')).map((key) => caches.delete(key)));
  } catch {
    /* clearing is best effort; the reload still runs */
  }
}
