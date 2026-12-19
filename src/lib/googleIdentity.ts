/**
 * Web Google sign-in through Google Identity Services (accounts.google.com/gsi/client).
 * The consent/account chooser then shows the app's own name instead of the Supabase project host.
 * Returns null whenever GSI is unavailable, dismissed or fails, so the caller can fall back to the OAuth redirect flow.
 */
export const GOOGLE_WEB_CLIENT_ID = '477977939453-r97ukj1rh0meukc8hdngv1u0sn8htbn2.apps.googleusercontent.com';

interface GsiCredentialResponse { credential?: string }
interface GsiMoment {
  isNotDisplayed?: () => boolean;
  isSkippedMoment?: () => boolean;
  isDismissedMoment?: () => boolean;
  getDismissedReason?: () => string;
}
interface GsiId {
  initialize: (config: Record<string, unknown>) => void;
  prompt: (listener?: (moment: GsiMoment) => void) => void;
  cancel: () => void;
}
type GsiWindow = Window & { google?: { accounts?: { id?: GsiId } } };

const GSI_SRC = 'https://accounts.google.com/gsi/client';

function randomNonce(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return btoa(String.fromCharCode(...bytes));
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(digest)).map(b => b.toString(16).padStart(2, '0')).join('');
}

function loadGsi(timeoutMs = 4000): Promise<GsiId | null> {
  const win = window as GsiWindow;
  const ready = () => win.google?.accounts?.id ?? null;
  if (ready()) return Promise.resolve(ready());
  return new Promise(resolve => {
    const started = Date.now();
    if (!document.querySelector(`script[src="${GSI_SRC}"]`)) {
      const script = document.createElement('script');
      script.src = GSI_SRC;
      script.async = true;
      script.onerror = () => resolve(null);
      document.head.appendChild(script);
    }
    const timer = window.setInterval(() => {
      const gsi = ready();
      if (gsi || Date.now() - started > timeoutMs) {
        window.clearInterval(timer);
        resolve(gsi);
      }
    }, 100);
  });
}

export async function requestGoogleIdToken(clientId: string = GOOGLE_WEB_CLIENT_ID): Promise<{ idToken: string; nonce: string } | null> {
  if (typeof window === 'undefined' || !window.crypto?.subtle) return null;
  const gsi = await loadGsi();
  if (!gsi) return null;
  const nonce = randomNonce();
  const hashedNonce = await sha256Hex(nonce);
  return new Promise(resolve => {
    let settled = false;
    const finish = (value: { idToken: string; nonce: string } | null) => {
      if (settled) return;
      settled = true;
      window.clearTimeout(timer);
      resolve(value);
    };
    const timer = window.setTimeout(() => { gsi.cancel(); finish(null); }, 60_000);
    try {
      gsi.initialize({
        client_id: clientId,
        nonce: hashedNonce,
        use_fedcm_for_prompt: true,
        auto_select: false,
        cancel_on_tap_outside: true,
        callback: (response: GsiCredentialResponse) => {
          finish(response.credential ? { idToken: response.credential, nonce } : null);
        },
      });
      gsi.prompt(moment => {
        if (moment.isNotDisplayed?.() || moment.isSkippedMoment?.()) finish(null);
        else if (moment.isDismissedMoment?.() && moment.getDismissedReason?.() !== 'credential_returned') finish(null);
      });
    } catch {
      finish(null);
    }
  });
}
