import { GOOGLE_WEB_CLIENT_ID } from './googleIdentity';

/**
 * Google Drive, with the member's own token and the narrowest scope that works.
 *
 * `drive.file` lets this app see only the files it created itself. It cannot
 * open the rest of a member's Drive, and nothing here goes through Quiz Space:
 * no worker holds a Google credential, no member file passes through our
 * servers, and the token Google issues stays in this browser for the visit.
 *
 * The identity scopes (`openid email`) are there for one reason: the consent
 * screen and the settings page have to name the Google account that was
 * connected, so a member can see which Drive their copies land in. They grant
 * no access to anything in that account.
 */

export const DRIVE_FILE_SCOPE = 'https://www.googleapis.com/auth/drive.file';
const REQUESTED_SCOPE = `openid email ${DRIVE_FILE_SCOPE}`;
export const BACKUP_FOLDER_NAME = 'Quiz Space Backups';

const DRIVE_API = 'https://www.googleapis.com/drive/v3/files';
const DRIVE_UPLOAD = 'https://www.googleapis.com/upload/drive/v3/files';

export class DriveAuthError extends Error {
  constructor(message = 'drive_token_expired') {
    super(message);
    this.name = 'DriveAuthError';
  }
}

export class DriveError extends Error {
  status: number;
  constructor(message: string, status = 0) {
    super(message);
    this.name = 'DriveError';
    this.status = status;
  }
}

export interface DriveSession {
  accessToken: string;
  /** Epoch ms. Google's tokens last about an hour. */
  expiresAt: number;
  /** The Google account the member connected, when Google told us. */
  email: string | null;
}

export interface DriveBackupFile {
  id: string;
  name: string;
  createdTime: string;
  description?: string;
  size?: string;
}

interface GisTokenResponse {
  access_token?: string;
  expires_in?: number | string;
  error?: string;
  error_description?: string;
}

interface GisTokenClient {
  requestAccessToken: (overrides?: Record<string, unknown>) => void;
}

interface GisOauth2 {
  initTokenClient: (config: Record<string, unknown>) => GisTokenClient;
}

interface GisMoment {
  isNotDisplayed?: () => boolean;
  isSkippedMoment?: () => boolean;
  isDismissedMoment?: () => boolean;
  getDismissedReason?: () => string;
}

type GisWindow = Window & { google?: { accounts?: { oauth2?: GisOauth2 } } };

const GIS_SRC = 'https://accounts.google.com/gsi/client';

/** The OAuth client the site already uses for Google sign-in, with the env value winning. */
export function driveClientId(): string {
  const fromEnv = (import.meta.env.VITE_GOOGLE_OAUTH_CLIENT_ID || '').trim();
  return fromEnv || GOOGLE_WEB_CLIENT_ID;
}

function gisReady(): GisOauth2 | null {
  if (typeof window === 'undefined') return null;
  return (window as GisWindow).google?.accounts?.oauth2 ?? null;
}

/** index.html already loads this script; the loader is here for the tab that opens before it. */
export function loadGoogleIdentity(timeoutMs = 8000): Promise<GisOauth2 | null> {
  const ready = gisReady();
  if (ready) return Promise.resolve(ready);
  if (typeof document === 'undefined') return Promise.resolve(null);
  return new Promise((resolve) => {
    const started = Date.now();
    if (!document.querySelector(`script[src="${GIS_SRC}"]`)) {
      const script = document.createElement('script');
      script.src = GIS_SRC;
      script.async = true;
      script.onerror = () => resolve(null);
      document.head.appendChild(script);
    }
    const timer = window.setInterval(() => {
      const gis = gisReady();
      if (gis || Date.now() - started > timeoutMs) {
        window.clearInterval(timer);
        resolve(gis);
      }
    }, 100);
  });
}

function readEmail(accessToken: string): Promise<string | null> {
  return fetch('https://www.googleapis.com/oauth2/v3/userinfo', {
    headers: { Authorization: `Bearer ${accessToken}` },
  })
    .then((res) => (res.ok ? res.json() : null))
    .then((body) => (body && typeof body.email === 'string' ? body.email : null))
    .catch(() => null);
}

/**
 * Asks Google for a Drive token for the account the member picks in the consent
 * window. Resolves with the session, or rejects with a message the UI can show:
 * `popup_closed` and `access_denied` are the two the member causes themselves.
 */
export async function connectDrive(): Promise<DriveSession> {
  const oauth2 = await loadGoogleIdentity();
  if (!oauth2) throw new DriveError('google_unavailable');

  const response = await new Promise<GisTokenResponse>((resolve, reject) => {
    let settled = false;
    const finish = (value: GisTokenResponse) => {
      if (settled) return;
      settled = true;
      window.clearTimeout(timer);
      resolve(value);
    };
    const fail = (reason: string) => {
      if (settled) return;
      settled = true;
      window.clearTimeout(timer);
      reject(new DriveError(reason));
    };
    const timer = window.setTimeout(() => fail('popup_timeout'), 120_000);
    try {
      const client = oauth2.initTokenClient({
        client_id: driveClientId(),
        scope: REQUESTED_SCOPE,
        include_granted_scopes: true,
        callback: (resp: GisTokenResponse) => {
          if (resp.error) fail(resp.error);
          else if (resp.access_token) finish(resp);
          else fail('no_token');
        },
        error_callback: (err: { type?: string }) => fail(err?.type || 'access_denied'),
      });
      client.requestAccessToken();
    } catch {
      fail('google_unavailable');
    }
  });

  const token = response.access_token as string;
  const lifetimeSeconds = Number(response.expires_in) || 3600;
  const email = await readEmail(token);
  return {
    accessToken: token,
    expiresAt: Date.now() + lifetimeSeconds * 1000,
    email,
  };
}

function storageKey(userId: string): string {
  return `qs_drive_session_${userId}`;
}

export function readStoredSession(userId: string): DriveSession | null {
  if (!userId) return null;
  try {
    const raw = sessionStorage.getItem(storageKey(userId));
    if (!raw) return null;
    const parsed = JSON.parse(raw) as Partial<DriveSession>;
    if (!parsed.accessToken || typeof parsed.expiresAt !== 'number') return null;
    if (parsed.expiresAt - 60_000 <= Date.now()) return null;
    return { accessToken: parsed.accessToken, expiresAt: parsed.expiresAt, email: parsed.email ?? null };
  } catch {
    return null;
  }
}

export function storeSession(userId: string, session: DriveSession): void {
  if (!userId) return;
  try {
    sessionStorage.setItem(storageKey(userId), JSON.stringify(session));
  } catch {
    /* a private window with storage off still works for this visit */
  }
}

export function clearSession(userId: string): void {
  if (!userId) return;
  try {
    sessionStorage.removeItem(storageKey(userId));
  } catch {
    /* nothing to clear */
  }
}

export function sessionIsFresh(session: DriveSession | null): session is DriveSession {
  return Boolean(session && session.expiresAt - 60_000 > Date.now());
}

interface DriveErrorPayload {
  error?: {
    message?: string;
    status?: string;
    errors?: Array<{ reason?: string; message?: string }>;
  };
}

/**
 * Google answers a disabled API and a token without the Drive permission with
 * the same 403 the UI used to fold into one generic sentence. Both are fixed
 * outside this screen, and each needs a different sentence, so they get codes
 * of their own. Anything else keeps Google's own message.
 */
export const DRIVE_API_DISABLED = 'drive_api_disabled';
export const DRIVE_SCOPE_MISSING = 'drive_scope_missing';

export function classifyDriveFailure(status: number, payload: DriveErrorPayload | null): string {
  const message = payload?.error?.message ?? '';
  const statusText = payload?.error?.status ?? '';
  const reasons = (payload?.error?.errors ?? []).map((entry) => entry.reason ?? '');

  if (
    reasons.includes('accessNotConfigured') ||
    statusText === 'SERVICE_DISABLED' ||
    /has not been used in project/i.test(message)
  ) {
    return DRIVE_API_DISABLED;
  }

  if (
    reasons.includes('insufficientPermissions') ||
    reasons.includes('insufficientFilePermissions') ||
    statusText === 'ACCESS_TOKEN_SCOPE_INSUFFICIENT' ||
    /insufficient authentication scopes/i.test(message)
  ) {
    return DRIVE_SCOPE_MISSING;
  }

  return message || `drive_request_failed_${status}`;
}

async function driveFetch(session: DriveSession, url: string, init: RequestInit = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  headers.set('Authorization', `Bearer ${session.accessToken}`);
  const res = await fetch(url, { ...init, headers });
  if (res.status === 401) throw new DriveAuthError();
  if (!res.ok) {
    let payload: DriveErrorPayload | null = null;
    try {
      payload = (await res.json()) as DriveErrorPayload;
    } catch {
      /* the status is enough */
    }
    throw new DriveError(classifyDriveFailure(res.status, payload), res.status);
  }
  return res;
}

/** The folder every snapshot goes into, created on first use. */
export async function ensureBackupFolder(session: DriveSession): Promise<string> {
  const query = [
    `name='${BACKUP_FOLDER_NAME.replace(/'/g, "\\'")}'`,
    "mimeType='application/vnd.google-apps.folder'",
    'trashed=false',
  ].join(' and ');
  const listUrl = `${DRIVE_API}?q=${encodeURIComponent(query)}&spaces=drive&pageSize=10&fields=files(id,name)`;
  const listed = await driveFetch(session, listUrl);
  const body = (await listed.json()) as { files?: Array<{ id: string }> };
  const existing = body.files?.[0]?.id;
  if (existing) return existing;

  const created = await driveFetch(session, `${DRIVE_API}?fields=id`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ name: BACKUP_FOLDER_NAME, mimeType: 'application/vnd.google-apps.folder' }),
  });
  const folder = (await created.json()) as { id?: string };
  if (!folder.id) throw new DriveError('drive_folder_failed');
  return folder.id;
}

/** Newest first. Only files this app created are visible, which is the whole point of drive.file. */
export async function listBackups(session: DriveSession, folderId: string): Promise<DriveBackupFile[]> {
  const query = `'${folderId}' in parents and trashed=false and mimeType='application/json'`;
  const url = `${DRIVE_API}?q=${encodeURIComponent(query)}&orderBy=createdTime desc&pageSize=60&fields=files(id,name,description,createdTime,size,mimeType)`;
  const res = await driveFetch(session, url);
  const body = (await res.json()) as { files?: DriveBackupFile[] };
  return (body.files || []).map((file) => ({
    id: file.id,
    name: file.name,
    createdTime: file.createdTime,
    description: file.description,
    size: file.size,
  }));
}

/** One file, one upload: the JSON travels as the file body, readable in Drive like any other. */
export async function uploadBackup(
  session: DriveSession,
  folderId: string,
  name: string,
  description: string,
  json: string,
): Promise<DriveBackupFile> {
  const boundary = `qs-backup-${Math.random().toString(36).slice(2)}`;
  const metadata = {
    name,
    description,
    mimeType: 'application/json',
    parents: [folderId],
  };
  const body = [
    `--${boundary}\r\n`,
    'Content-Type: application/json; charset=UTF-8\r\n\r\n',
    `${JSON.stringify(metadata)}\r\n`,
    `--${boundary}\r\n`,
    'Content-Type: application/json; charset=UTF-8\r\n\r\n',
    `${json}\r\n`,
    `--${boundary}--`,
  ].join('');

  const res = await driveFetch(session, `${DRIVE_UPLOAD}?uploadType=multipart&fields=id,name,createdTime,size,description`, {
    method: 'POST',
    headers: { 'Content-Type': `multipart/related; boundary=${boundary}` },
    body,
  });
  return (await res.json()) as DriveBackupFile;
}

export async function downloadBackup(session: DriveSession, fileId: string): Promise<string> {
  const res = await driveFetch(session, `${DRIVE_API}/${encodeURIComponent(fileId)}?alt=media`);
  return res.text();
}
