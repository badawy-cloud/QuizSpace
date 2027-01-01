import type { Env } from './platform';
import { isAuthenticated, json, routePath, type RouteContext, type RouteResult } from './routes';

/**
 * «مذاكرتي» direct file upload (2027-01-01).
 *
 * The member never touches the bucket directly and never names a path:
 *   POST /api/ai/study-file/reserve      -> RPC reserves quota + a server
 *      path, Worker returns a signed upload URL; the client PUTs the bytes
 *      straight to Supabase Storage (bucket enforces 10 MiB + mime list).
 *   POST /api/ai/study-file/finalize     -> Worker verifies the object
 *      exists and measures it, RPC swaps pending -> ready, the replaced
 *      old object is deleted.
 *   POST /api/ai/study-file/download-url -> RPC re-checks owner + ready +
 *      current-plan retention, Worker signs a 120s download URL.
 *   POST /api/ai/study-file/cancel       -> RPC releases the pending slot,
 *      Worker deletes the pending object.
 *
 * Identity comes only from getUserId in index.ts (web Supabase JWT or the
 * Firebase mobile bootstrap); a uid in the body is ignored. All DB work is
 * the service key calling service_role-only *_for RPCs with that actor.
 * These paths are deliberately NOT in PAID_AI_PATHS: file storage is a
 * per-plan quota (free included), not a paid assistant feature. The generic
 * /api/ai/* rate limit in index.ts (ai class, 30/min authenticated) applies.
 */

export const STUDY_FILES_BUCKET = 'study-material-files';
export const STUDY_FILE_MAX_BYTES = 10485760;
export const STUDY_FILE_DOWNLOAD_TTL_SECONDS = 120;

/** Canonical mime allow-list, mirrored by the bucket + study_file_mime_ext. */
export const STUDY_FILE_MIMES: ReadonlySet<string> = new Set([
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-powerpoint',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'text/plain',
  'text/markdown',
  'image/jpeg',
  'image/png',
  'image/webp',
]);

/** Aliases some clients send; normalized before the strict RPC/bucket check. */
const MIME_ALIASES: Record<string, string> = {
  'image/jpg': 'image/jpeg',
  'text/x-markdown': 'text/markdown',
  'application/x-pdf': 'application/pdf',
};

export function normalizeStudyFileMime(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const mime = value.split(';')[0].trim().toLowerCase();
  const canonical = MIME_ALIASES[mime] || mime;
  return STUDY_FILE_MIMES.has(canonical) ? canonical : null;
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(value: unknown): value is string {
  return typeof value === 'string' && UUID_RE.test(value);
}

/** RPC exception code -> HTTP status + the Arabic sentence the member reads. */
export const STUDY_FILE_ERRORS: Record<string, { status: number; error: string }> = {
  not_authenticated: { status: 401, error: 'محتاجين نتأكد إنك مسجل دخول الأول. سجّل دخول وحاول تاني.' },
  not_found: { status: 404, error: 'الملف ده مش موجود أو مش بتاعك.' },
  invalid_material: { status: 400, error: 'بيانات العنصر مش مظبوطة، راجع العنوان وحاول تاني.' },
  invalid_file: { status: 400, error: 'بيانات الملف مش مظبوطة، اختار الملف من جديد وحاول تاني.' },
  study_material_limit: { status: 403, error: 'وصلت لحد العناصر المسموح في المادة دي على باقتك.' },
  study_subject_over_plan: { status: 403, error: 'المادة دي برّه حد باقتك الحالي، فهي للقراءة بس لحد ما ترقّي أو تحذف مواد.' },
  study_file_type_not_allowed: { status: 415, error: 'نوع الملف ده مش مدعوم. الأنواع المسموحة: PDF وWord وExcel وPowerPoint وtxt وmd وصور jpg وpng وwebp.' },
  study_file_too_large: { status: 413, error: 'الملف أكبر من 10 ميجابايت، وهو الحد الأقصى للملف الواحد.' },
  study_file_quota_exceeded: { status: 403, error: 'مساحة تخزين ملفات مذاكرتي على باقتك خلصت. احذف ملفات قديمة أو رقّي باقتك.' },
  study_file_expired: { status: 410, error: 'مدة الاحتفاظ بالملف ده خلصت على باقتك الحالية.' },
  study_file_no_pending: { status: 409, error: 'مفيش رفع مستني التأكيد للملف ده. ارفع الملف من جديد.' },
  study_file_upload_missing: { status: 409, error: 'الملف لسه ما وصلش كامل. كمّل الرفع وحاول تأكد تاني، أو الغي وارفع من جديد.' },
};

function errorResponse(headers: HeadersInit, code: string): Response {
  const mapped = STUDY_FILE_ERRORS[code] || {
    status: 502,
    error: 'حصلت مشكلة مؤقتة عندنا في معالجة الملف. حاول تاني بعد دقيقة.',
  };
  return json({ error: mapped.error, code }, mapped.status, headers);
}

function configured(env: Env): boolean {
  return Boolean(env.SUPABASE_SERVICE_ROLE_KEY)
    && Boolean(env.SUPABASE_URL)
    && !env.SUPABASE_URL.includes('placeholder');
}

function base(env: Env): string {
  return env.SUPABASE_URL.replace(/\/+$/, '');
}

function serviceHeaders(env: Env, extra: Record<string, string> = {}): Record<string, string> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY as string;
  return { apikey: key, Authorization: `Bearer ${key}`, ...extra };
}

interface RpcResult {
  ok: boolean;
  data: any;
  /** RPC exception code (e.g. study_file_expired) when the DB refused. */
  code?: string;
}

async function callRpc(env: Env, fn: string, body: Record<string, unknown>): Promise<RpcResult> {
  let response: Response;
  try {
    response = await fetch(`${base(env)}/rest/v1/rpc/${fn}`, {
      method: 'POST',
      headers: serviceHeaders(env, { 'Content-Type': 'application/json' }),
      body: JSON.stringify(body),
    });
  } catch (error) {
    console.error('study file RPC threw', { fn, error });
    return { ok: false, data: null, code: 'study_file_unavailable' };
  }
  const data = await response.json().catch(() => null) as { message?: unknown } | null;
  if (response.ok) return { ok: true, data };
  // PostgREST surfaces RAISE EXCEPTION 'code' as {message: 'code'}.
  const message = typeof data?.message === 'string' ? data.message.trim() : '';
  const code = STUDY_FILE_ERRORS[message] ? message : 'study_file_unavailable';
  if (code === 'study_file_unavailable') {
    console.error('study file RPC refused', { fn, status: response.status, message: message.slice(0, 200) });
  }
  return { ok: false, data: null, code };
}

function encodePath(path: string): string {
  return path.split('/').map(segment => encodeURIComponent(segment)).join('/');
}

/** Best-effort object delete; the orphan sweep is the backstop. */
export async function deleteStudyObjects(env: Env, paths: string[]): Promise<number> {
  const unique = [...new Set(paths.filter(p => typeof p === 'string' && p.length > 0))];
  let deleted = 0;
  for (let i = 0; i < unique.length; i += 100) {
    const batch = unique.slice(i, i + 100);
    try {
      const response = await fetch(`${base(env)}/storage/v1/object/${STUDY_FILES_BUCKET}`, {
        method: 'DELETE',
        headers: serviceHeaders(env, { 'Content-Type': 'application/json' }),
        body: JSON.stringify({ prefixes: batch }),
      });
      if (response.ok) deleted += batch.length;
      else console.error('study file object delete failed', { status: response.status, count: batch.length });
    } catch (error) {
      console.error('study file object delete threw', { error, count: batch.length });
    }
  }
  return deleted;
}

/** Signed upload URL for one reserved path (createSignedUploadUrl equivalent). */
async function createSignedUploadUrl(env: Env, path: string): Promise<string | null> {
  try {
    const response = await fetch(
      `${base(env)}/storage/v1/object/upload/sign/${STUDY_FILES_BUCKET}/${encodePath(path)}`,
      { method: 'POST', headers: serviceHeaders(env, { 'Content-Type': 'application/json' }), body: '{}' },
    );
    if (!response.ok) {
      console.error('study file upload sign failed', { status: response.status });
      return null;
    }
    const data = await response.json().catch(() => null) as { url?: string } | null;
    if (!data?.url) return null;
    const rel = data.url.startsWith('/') ? data.url : `/${data.url}`;
    // Storage returns a path relative to /storage/v1.
    return rel.startsWith('/storage/v1/') ? `${base(env)}${rel}` : `${base(env)}/storage/v1${rel}`;
  } catch (error) {
    console.error('study file upload sign threw', { error });
    return null;
  }
}

/** Signed download URL (createSignedUrl equivalent) with a download filename. */
async function createSignedDownloadUrl(
  env: Env, path: string, fileName: string,
): Promise<string | null> {
  try {
    const response = await fetch(
      `${base(env)}/storage/v1/object/sign/${STUDY_FILES_BUCKET}/${encodePath(path)}`,
      {
        method: 'POST',
        headers: serviceHeaders(env, { 'Content-Type': 'application/json' }),
        body: JSON.stringify({ expiresIn: STUDY_FILE_DOWNLOAD_TTL_SECONDS }),
      },
    );
    if (!response.ok) {
      console.error('study file download sign failed', { status: response.status });
      return null;
    }
    const data = await response.json().catch(() => null) as { signedURL?: string } | null;
    if (!data?.signedURL) return null;
    const rel = data.signedURL.startsWith('/') ? data.signedURL : `/${data.signedURL}`;
    const url = rel.startsWith('/storage/v1/') ? `${base(env)}${rel}` : `${base(env)}/storage/v1${rel}`;
    const separator = url.includes('?') ? '&' : '?';
    return `${url}${separator}download=${encodeURIComponent(fileName)}`;
  } catch (error) {
    console.error('study file download sign threw', { error });
    return null;
  }
}

interface StorageEntry {
  name: string;
  id: string | null;
  created_at?: string | null;
  metadata?: { size?: number; mimetype?: string } | null;
}

async function listPrefix(env: Env, prefix: string, offset: number): Promise<StorageEntry[] | null> {
  try {
    const response = await fetch(`${base(env)}/storage/v1/object/list/${STUDY_FILES_BUCKET}`, {
      method: 'POST',
      headers: serviceHeaders(env, { 'Content-Type': 'application/json' }),
      body: JSON.stringify({ prefix, limit: 1000, offset }),
    });
    if (!response.ok) {
      console.error('study file list failed', { prefix, status: response.status });
      return null;
    }
    const data = await response.json().catch(() => null);
    return Array.isArray(data) ? data as StorageEntry[] : null;
  } catch (error) {
    console.error('study file list threw', { prefix, error });
    return null;
  }
}

/** Actual stored size of one object, or null when it is not there. */
async function objectSize(env: Env, path: string): Promise<number | null> {
  const slash = path.lastIndexOf('/');
  const prefix = slash >= 0 ? path.slice(0, slash) : '';
  const name = slash >= 0 ? path.slice(slash + 1) : path;
  for (let offset = 0; ; offset += 1000) {
    const entries = await listPrefix(env, prefix, offset);
    if (!entries) return null;
    const found = entries.find(entry => entry.id && entry.name === name);
    if (found) {
      const size = found.metadata?.size;
      return typeof size === 'number' && Number.isFinite(size) ? size : null;
    }
    if (entries.length < 1000) return null;
  }
}

async function readJsonBody(request: Request): Promise<Record<string, unknown> | null> {
  try {
    const body = await request.json();
    if (!body || typeof body !== 'object' || Array.isArray(body)) return null;
    return body as Record<string, unknown>;
  } catch {
    return null;
  }
}

function optionalText(value: unknown, max: number): string | null | undefined {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string' || value.length > max) return undefined;
  return value;
}

async function handleReserve(context: RouteContext, body: Record<string, unknown>): Promise<Response> {
  const { env, headers, userId } = context;
  const materialId = body.material_id ?? null;
  if (materialId !== null && !isUuid(materialId)) return errorResponse(headers, 'invalid_material');
  const subjectId = body.subject_id ?? null;
  if (subjectId !== null && !isUuid(subjectId)) return errorResponse(headers, 'invalid_material');
  if (!materialId && !subjectId) return errorResponse(headers, 'invalid_material');

  const materialType = body.material_type ?? 'lecture';
  if (materialType !== 'lecture' && materialType !== 'section') {
    return errorResponse(headers, 'invalid_material');
  }
  const title = optionalText(body.title, 200);
  if (title === undefined || (!materialId && !title?.trim())) {
    return errorResponse(headers, 'invalid_material');
  }
  const note = optionalText(body.note, 2000);
  if (note === undefined) return errorResponse(headers, 'invalid_material');

  const fileName = typeof body.file_name === 'string' ? body.file_name.trim() : '';
  if (!fileName || fileName.length > 255 || /[/\\]/.test(fileName)) {
    return errorResponse(headers, 'invalid_file');
  }
  const mime = normalizeStudyFileMime(body.mime_type);
  if (!mime) return errorResponse(headers, 'study_file_type_not_allowed');
  const size = body.size_bytes;
  if (typeof size !== 'number' || !Number.isInteger(size) || size < 1) {
    return errorResponse(headers, 'invalid_file');
  }
  if (size > STUDY_FILE_MAX_BYTES) return errorResponse(headers, 'study_file_too_large');

  const reserved = await callRpc(env, 'study_material_file_reserve_for', {
    p_actor_uid: userId,
    p_subject_id: subjectId,
    p_material_type: materialType,
    p_title: title,
    p_note: note,
    p_file_name: fileName,
    p_mime_type: mime,
    p_size_bytes: size,
    p_material_id: materialId,
  });
  if (!reserved.ok) return errorResponse(headers, reserved.code || 'study_file_unavailable');
  const { material_id: reservedId, path, replaced_pending_path: replacedPending } = reserved.data || {};
  if (!isUuid(reservedId) || typeof path !== 'string' || !path) {
    console.error('study file reserve returned an unexpected shape');
    return errorResponse(headers, 'study_file_unavailable');
  }
  if (typeof replacedPending === 'string' && replacedPending && replacedPending !== path) {
    await deleteStudyObjects(env, [replacedPending]);
  }
  const uploadUrl = await createSignedUploadUrl(env, path);
  if (!uploadUrl) {
    // Release the reservation so quota/cap are not held by a dead upload.
    const cancelled = await callRpc(env, 'study_material_file_cancel_for', {
      p_actor_uid: userId, p_material_id: reservedId,
    });
    if (cancelled.ok && typeof cancelled.data?.path === 'string') {
      await deleteStudyObjects(env, [cancelled.data.path]);
    }
    return errorResponse(headers, 'study_file_unavailable');
  }
  return json({ material_id: reservedId, upload_url: uploadUrl, path }, 200, headers);
}

async function handleFinalize(context: RouteContext, body: Record<string, unknown>): Promise<Response> {
  const { env, headers, userId } = context;
  if (!isUuid(body.material_id)) return errorResponse(headers, 'invalid_material');
  const materialId = body.material_id;

  const pending = await callRpc(env, 'study_material_file_pending_for', {
    p_actor_uid: userId, p_material_id: materialId,
  });
  if (!pending.ok) return errorResponse(headers, pending.code || 'study_file_unavailable');
  const path = pending.data?.path;
  const declared = pending.data?.size_bytes;
  if (typeof path !== 'string' || !path || typeof declared !== 'number') {
    return errorResponse(headers, 'study_file_unavailable');
  }

  const actual = await objectSize(env, path);
  if (actual === null) return errorResponse(headers, 'study_file_upload_missing');
  if (actual < 1 || actual > declared || actual > STUDY_FILE_MAX_BYTES) {
    // The bytes do not match the reservation: remove them and release the
    // pending slot instead of finalizing something quota never counted.
    await deleteStudyObjects(env, [path]);
    await callRpc(env, 'study_material_file_cancel_for', {
      p_actor_uid: userId, p_material_id: materialId,
    });
    return errorResponse(headers, 'study_file_too_large');
  }

  const finalized = await callRpc(env, 'study_material_file_finalize_for', {
    p_actor_uid: userId, p_material_id: materialId, p_actual_size_bytes: actual,
  });
  if (!finalized.ok) return errorResponse(headers, finalized.code || 'study_file_unavailable');
  const oldPath = finalized.data?.old_path;
  if (typeof oldPath === 'string' && oldPath && oldPath !== path) {
    await deleteStudyObjects(env, [oldPath]);
  }
  return json({
    ok: true,
    material_id: materialId,
    file: finalized.data?.file ?? null,
    visible_until: finalized.data?.visible_until ?? null,
  }, 200, headers);
}

async function handleDownloadUrl(context: RouteContext, body: Record<string, unknown>): Promise<Response> {
  const { env, headers, userId } = context;
  if (!isUuid(body.material_id)) return errorResponse(headers, 'invalid_material');
  const checked = await callRpc(env, 'study_material_file_download_for', {
    p_actor_uid: userId, p_material_id: body.material_id,
  });
  if (!checked.ok) return errorResponse(headers, checked.code || 'study_file_unavailable');
  const { path, file_name: fileName, mime_type: mimeType, size_bytes: sizeBytes, visible_until: visibleUntil } = checked.data || {};
  if (typeof path !== 'string' || !path || typeof fileName !== 'string') {
    return errorResponse(headers, 'study_file_unavailable');
  }
  const url = await createSignedDownloadUrl(env, path, fileName);
  if (!url) return errorResponse(headers, 'study_file_unavailable');
  return json({
    url,
    file_name: fileName,
    mime_type: mimeType ?? null,
    size_bytes: sizeBytes ?? null,
    visible_until: visibleUntil ?? null,
  }, 200, headers);
}

async function handleCancel(context: RouteContext, body: Record<string, unknown>): Promise<Response> {
  const { env, headers, userId } = context;
  if (!isUuid(body.material_id)) return errorResponse(headers, 'invalid_material');
  const cancelled = await callRpc(env, 'study_material_file_cancel_for', {
    p_actor_uid: userId, p_material_id: body.material_id,
  });
  if (!cancelled.ok) return errorResponse(headers, cancelled.code || 'study_file_unavailable');
  const path = cancelled.data?.path;
  if (typeof path === 'string' && path) await deleteStudyObjects(env, [path]);
  return json({ ok: true }, 200, headers);
}

const STUDY_FILE_PATHS: Record<string, (context: RouteContext, body: Record<string, unknown>) => Promise<Response>> = {
  '/api/ai/study-file/reserve': handleReserve,
  '/api/ai/study-file/finalize': handleFinalize,
  '/api/ai/study-file/download-url': handleDownloadUrl,
  '/api/ai/study-file/cancel': handleCancel,
};

export async function handleStudyFileRoutes(context: RouteContext): Promise<RouteResult> {
  const handler = STUDY_FILE_PATHS[routePath(context.request)];
  if (!handler) return null;
  if (context.request.method !== 'POST') {
    return json({ error: 'Method not allowed' }, 405, context.headers);
  }
  if (!isAuthenticated(context.userId)) return errorResponse(context.headers, 'not_authenticated');
  if (!configured(context.env)) {
    return json(
      { error: 'تخزين ملفات مذاكرتي مش جاهز دلوقتي. حاول تاني بعد شوية.', code: 'storage_not_ready' },
      503,
      context.headers,
    );
  }
  const body = await readJsonBody(context.request);
  if (!body) return errorResponse(context.headers, 'invalid_file');
  return handler(context, body);
}

export interface StudyFileSweepResult {
  pruned: unknown;
  candidates: number;
  expired: number;
  pendingCleared: number;
  objectsDeleted: number;
  orphansDeleted: number;
  orphanScanTruncated: boolean;
}

/** Objects younger than this are never orphan-deleted (reserve race grace). */
export const STUDY_FILE_ORPHAN_GRACE_MS = 60 * 60 * 1000;
/** Folder-listing budget per run; the quarter-hour cron drains the rest. */
const MAX_ORPHAN_LIST_CALLS = 2000;

/**
 * Quarter-hour sweep: prune ancient metadata, claim expired/stale-pending
 * materials in the DB and delete their objects, then delete bucket objects
 * no row references (older than the 1h grace). The orphan pass is skipped
 * entirely when the referenced-paths read fails — never delete blind.
 */
export async function sweepStudyFiles(env: Env, now = Date.now()): Promise<StudyFileSweepResult> {
  const result: StudyFileSweepResult = {
    pruned: null, candidates: 0, expired: 0, pendingCleared: 0,
    objectsDeleted: 0, orphansDeleted: 0, orphanScanTruncated: false,
  };
  if (!configured(env)) return result;

  const pruned = await callRpc(env, 'study_prune_expired', {});
  if (pruned.ok) result.pruned = pruned.data;
  else console.error('study prune failed', { code: pruned.code });

  const candidates = await callRpc(env, 'study_file_sweep_candidates', {});
  if (candidates.ok && Array.isArray(candidates.data)) {
    result.candidates = candidates.data.length;
    const paths: string[] = [];
    for (const candidate of candidates.data) {
      if (!isUuid(candidate?.material_id)) continue;
      // Claim in the DB first (re-validates expiry under the member lock);
      // only the paths the claim returns are deleted.
      const claimed = await callRpc(env, 'study_file_expire_for', {
        p_material_id: candidate.material_id,
      });
      if (!claimed.ok) continue;
      const action = claimed.data?.action;
      if (action === 'deleted_expired') result.expired += 1;
      else if (action === 'deleted_pending' || action === 'cleared_pending') result.pendingCleared += 1;
      if (Array.isArray(claimed.data?.paths)) {
        for (const path of claimed.data.paths) {
          if (typeof path === 'string' && path) paths.push(path);
        }
      }
    }
    result.objectsDeleted = await deleteStudyObjects(env, paths);
  } else {
    console.error('study file sweep candidates failed', { code: candidates.code });
  }

  const referenced = await callRpc(env, 'study_file_referenced_paths', {});
  if (!referenced.ok || !Array.isArray(referenced.data)) {
    console.error('study file referenced paths failed; orphan pass skipped', { code: referenced.code });
    return result;
  }
  const keep = new Set<string>(referenced.data.filter((p: unknown) => typeof p === 'string'));
  const cutoff = now - STUDY_FILE_ORPHAN_GRACE_MS;
  const orphans: string[] = [];
  let listCalls = 0;

  // Paths are <uid>/<material_id>/<file>: walk the two folder levels with
  // pagination at each level. A stray object at any level is judged by the
  // same referenced+grace rule.
  const queue: string[] = [''];
  while (queue.length > 0) {
    if (listCalls >= MAX_ORPHAN_LIST_CALLS) {
      result.orphanScanTruncated = true;
      break;
    }
    const prefix = queue.shift() as string;
    for (let offset = 0; ; offset += 1000) {
      if (listCalls >= MAX_ORPHAN_LIST_CALLS) {
        result.orphanScanTruncated = true;
        break;
      }
      listCalls += 1;
      const entries = await listPrefix(env, prefix, offset);
      if (!entries) break;
      for (const entry of entries) {
        const fullPath = prefix ? `${prefix}/${entry.name}` : entry.name;
        if (!entry.id) {
          // Folder: descend <uid> and <uid>/<material_id> so the file
          // level gets listed; anything deeper is not our shape.
          if (fullPath.split('/').length <= 2) queue.push(fullPath);
          continue;
        }
        if (keep.has(fullPath)) continue;
        const created = entry.created_at ? Date.parse(entry.created_at) : NaN;
        if (Number.isFinite(created) && created < cutoff) orphans.push(fullPath);
      }
      if (entries.length < 1000) break;
    }
  }
  result.orphansDeleted = await deleteStudyObjects(env, orphans);
  return result;
}
