import { afterEach, describe, expect, it, vi } from 'vitest';
import { PAID_AI_PATHS } from './paidGate';
import {
  handleStudyFileRoutes,
  normalizeStudyFileMime,
  sweepStudyFiles,
} from './studyFiles';

const env = {
  SUPABASE_URL: 'https://x.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
  SUPABASE_SERVICE_ROLE_KEY: 'service',
} as any;
const headers = { 'Content-Type': 'application/json' };
const MATERIAL_ID = '11111111-2222-3333-4444-555555555555';
const SUBJECT_ID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
const PATH = `user-1/${MATERIAL_ID}/99999999-8888-7777-6666-555555555555.pdf`;

function context(path: string, body: unknown, userId = 'user-1') {
  return {
    request: new Request(`https://worker.test${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    }),
    env,
    headers,
    userId,
    authHeader: 'Bearer token',
    startTime: Date.now(),
  } as any;
}

interface Call { url: string; method: string; body: any }

function stubFetch(handler: (call: Call) => Response | null) {
  const calls: Call[] = [];
  vi.stubGlobal('fetch', vi.fn(async (url: string, init?: RequestInit) => {
    const call: Call = {
      url: String(url),
      method: init?.method || 'GET',
      body: typeof init?.body === 'string' ? JSON.parse(init.body) : null,
    };
    calls.push(call);
    return handler(call) ?? new Response('{}', { status: 200 });
  }));
  return calls;
}

function rpcError(code: string) {
  return new Response(JSON.stringify({ code: 'P0001', message: code }), { status: 400 });
}

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('study file mime normalization', () => {
  it('accepts the allow-list and known aliases, rejects the rest', () => {
    expect(normalizeStudyFileMime('application/pdf')).toBe('application/pdf');
    expect(normalizeStudyFileMime('Text/Markdown; charset=utf-8')).toBe('text/markdown');
    expect(normalizeStudyFileMime('image/jpg')).toBe('image/jpeg');
    expect(normalizeStudyFileMime('application/zip')).toBeNull();
    expect(normalizeStudyFileMime(undefined)).toBeNull();
  });

  it('study-file paths are not paid-assistant paths', () => {
    for (const path of [
      '/api/ai/study-file/reserve',
      '/api/ai/study-file/finalize',
      '/api/ai/study-file/download-url',
      '/api/ai/study-file/cancel',
    ]) {
      expect(PAID_AI_PATHS.has(path)).toBe(false);
    }
  });
});

describe('study file routes', () => {
  it('reserve signs an upload URL for the RPC path and ignores a body uid', async () => {
    const calls = stubFetch(call => {
      if (call.url.includes('/rpc/study_material_file_reserve_for')) {
        return new Response(JSON.stringify({
          material_id: MATERIAL_ID, path: PATH, replaced_pending_path: null,
        }), { status: 200 });
      }
      if (call.url.includes('/object/upload/sign/study-material-files/')) {
        return new Response(JSON.stringify({
          url: `/object/upload/sign/study-material-files/${PATH}?token=abc`,
        }), { status: 200 });
      }
      return null;
    });
    const response = await handleStudyFileRoutes(context('/api/ai/study-file/reserve', {
      uid: 'someone-else',
      user_id: 'someone-else',
      subject_id: SUBJECT_ID,
      material_type: 'lecture',
      title: 'محاضرة 1',
      note: null,
      file_name: 'lecture.pdf',
      mime_type: 'application/pdf',
      size_bytes: 2048,
    }));
    expect(response?.status).toBe(200);
    const data = await response!.json() as any;
    expect(data.material_id).toBe(MATERIAL_ID);
    expect(data.path).toBe(PATH);
    expect(data.upload_url).toBe(
      `https://x.supabase.co/storage/v1/object/upload/sign/study-material-files/${PATH}?token=abc`);
    const rpc = calls.find(call => call.url.includes('reserve_for'));
    expect(rpc?.body.p_actor_uid).toBe('user-1');
    expect(rpc?.body.p_material_id).toBeNull();
  });

  it('reserve maps quota and type refusals to Arabic codes', async () => {
    stubFetch(call => (call.url.includes('reserve_for')
      ? rpcError('study_file_quota_exceeded')
      : null));
    const quota = await handleStudyFileRoutes(context('/api/ai/study-file/reserve', {
      subject_id: SUBJECT_ID, title: 'x', file_name: 'a.pdf',
      mime_type: 'application/pdf', size_bytes: 10,
    }));
    expect(quota?.status).toBe(403);
    expect((await quota!.json() as any).code).toBe('study_file_quota_exceeded');

    const type = await handleStudyFileRoutes(context('/api/ai/study-file/reserve', {
      subject_id: SUBJECT_ID, title: 'x', file_name: 'a.zip',
      mime_type: 'application/zip', size_bytes: 10,
    }));
    expect(type?.status).toBe(415);
    expect((await type!.json() as any).code).toBe('study_file_type_not_allowed');

    const tooLarge = await handleStudyFileRoutes(context('/api/ai/study-file/reserve', {
      subject_id: SUBJECT_ID, title: 'x', file_name: 'a.pdf',
      mime_type: 'application/pdf', size_bytes: 10485761,
    }));
    expect(tooLarge?.status).toBe(413);
  });

  it('guests are refused before any RPC', async () => {
    const calls = stubFetch(() => null);
    const response = await handleStudyFileRoutes(
      context('/api/ai/study-file/reserve', {}, 'guest'));
    expect(response?.status).toBe(401);
    expect(calls).toHaveLength(0);
  });

  it('finalize verifies the stored size, swaps, and deletes the old object', async () => {
    const oldPath = `user-1/${MATERIAL_ID}/old.pdf`;
    const calls = stubFetch(call => {
      if (call.url.includes('/rpc/study_material_file_pending_for')) {
        return new Response(JSON.stringify({
          material_id: MATERIAL_ID, path: PATH, file_name: 'lecture.pdf',
          mime_type: 'application/pdf', size_bytes: 2048,
        }), { status: 200 });
      }
      if (call.url.includes('/object/list/study-material-files')) {
        return new Response(JSON.stringify([{
          name: PATH.split('/').pop(), id: 'obj-1',
          created_at: new Date().toISOString(), metadata: { size: 2000 },
        }]), { status: 200 });
      }
      if (call.url.includes('/rpc/study_material_file_finalize_for')) {
        return new Response(JSON.stringify({
          material_id: MATERIAL_ID, old_path: oldPath,
          file: { name: 'lecture.pdf', mime: 'application/pdf', size: 2000, ready: true },
          visible_until: '2027-01-08T00:00:00Z',
        }), { status: 200 });
      }
      return null;
    });
    const response = await handleStudyFileRoutes(
      context('/api/ai/study-file/finalize', { material_id: MATERIAL_ID }));
    expect(response?.status).toBe(200);
    const data = await response!.json() as any;
    expect(data.ok).toBe(true);
    expect(data.file.size).toBe(2000);
    const finalize = calls.find(call => call.url.includes('finalize_for'));
    expect(finalize?.body.p_actual_size_bytes).toBe(2000);
    const deletion = calls.find(call => call.method === 'DELETE');
    expect(deletion?.body.prefixes).toEqual([oldPath]);
  });

  it('finalize refuses an object bigger than declared and releases the slot', async () => {
    const calls = stubFetch(call => {
      if (call.url.includes('/rpc/study_material_file_pending_for')) {
        return new Response(JSON.stringify({
          material_id: MATERIAL_ID, path: PATH, file_name: 'lecture.pdf',
          mime_type: 'application/pdf', size_bytes: 100,
        }), { status: 200 });
      }
      if (call.url.includes('/object/list/study-material-files')) {
        return new Response(JSON.stringify([{
          name: PATH.split('/').pop(), id: 'obj-1',
          created_at: new Date().toISOString(), metadata: { size: 5000 },
        }]), { status: 200 });
      }
      if (call.url.includes('/rpc/study_material_file_cancel_for')) {
        return new Response(JSON.stringify({ path: PATH, deleted_material: true }), { status: 200 });
      }
      return null;
    });
    const response = await handleStudyFileRoutes(
      context('/api/ai/study-file/finalize', { material_id: MATERIAL_ID }));
    expect(response?.status).toBe(413);
    expect(calls.some(call => call.url.includes('finalize_for'))).toBe(false);
    expect(calls.some(call => call.url.includes('cancel_for'))).toBe(true);
    const deletion = calls.find(call => call.method === 'DELETE');
    expect(deletion?.body.prefixes).toEqual([PATH]);
  });

  it('finalize with no uploaded object keeps the reservation', async () => {
    const calls = stubFetch(call => {
      if (call.url.includes('/rpc/study_material_file_pending_for')) {
        return new Response(JSON.stringify({
          material_id: MATERIAL_ID, path: PATH, file_name: 'lecture.pdf',
          mime_type: 'application/pdf', size_bytes: 100,
        }), { status: 200 });
      }
      if (call.url.includes('/object/list/study-material-files')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      return null;
    });
    const response = await handleStudyFileRoutes(
      context('/api/ai/study-file/finalize', { material_id: MATERIAL_ID }));
    expect(response?.status).toBe(409);
    expect((await response!.json() as any).code).toBe('study_file_upload_missing');
    expect(calls.some(call => call.url.includes('cancel_for'))).toBe(false);
  });

  it('download-url signs 120s with the filename; expired maps to 410', async () => {
    stubFetch(call => {
      if (call.url.includes('/rpc/study_material_file_download_for')) {
        return new Response(JSON.stringify({
          material_id: MATERIAL_ID, path: PATH, file_name: 'محاضرة 1.pdf',
          mime_type: 'application/pdf', size_bytes: 2000,
          visible_until: '2027-01-08T00:00:00Z',
        }), { status: 200 });
      }
      if (call.url.includes('/object/sign/study-material-files/')) {
        expect(call.body.expiresIn).toBe(120);
        return new Response(JSON.stringify({
          signedURL: `/object/sign/study-material-files/${PATH}?token=xyz`,
        }), { status: 200 });
      }
      return null;
    });
    const response = await handleStudyFileRoutes(
      context('/api/ai/study-file/download-url', { material_id: MATERIAL_ID }));
    expect(response?.status).toBe(200);
    const data = await response!.json() as any;
    expect(data.url).toContain('token=xyz');
    expect(data.url).toContain(`download=${encodeURIComponent('محاضرة 1.pdf')}`);
    expect(data.visible_until).toBe('2027-01-08T00:00:00Z');

    stubFetch(call => (call.url.includes('download_for')
      ? rpcError('study_file_expired')
      : null));
    const expired = await handleStudyFileRoutes(
      context('/api/ai/study-file/download-url', { material_id: MATERIAL_ID }));
    expect(expired?.status).toBe(410);
    expect((await expired!.json() as any).code).toBe('study_file_expired');
  });

  it('cancel deletes the pending object', async () => {
    const calls = stubFetch(call => (call.url.includes('/rpc/study_material_file_cancel_for')
      ? new Response(JSON.stringify({ path: PATH, deleted_material: true }), { status: 200 })
      : null));
    const response = await handleStudyFileRoutes(
      context('/api/ai/study-file/cancel', { material_id: MATERIAL_ID }));
    expect(response?.status).toBe(200);
    expect((await response!.json() as any).ok).toBe(true);
    const deletion = calls.find(call => call.method === 'DELETE');
    expect(deletion?.body.prefixes).toEqual([PATH]);
  });

  it('unknown study-file paths fall through', async () => {
    stubFetch(() => null);
    const response = await handleStudyFileRoutes(
      context('/api/ai/study-file/nope', {}));
    expect(response).toBeNull();
  });
});

describe('study file sweep', () => {
  it('claims candidates, deletes claimed objects, and orphan-deletes only old unreferenced objects', async () => {
    const now = Date.parse('2027-01-01T12:00:00Z');
    const old = new Date(now - 2 * 60 * 60 * 1000).toISOString();
    const fresh = new Date(now - 10 * 60 * 1000).toISOString();
    const referencedPath = `user-1/${MATERIAL_ID}/keep.pdf`;
    const orphanPath = `user-1/${MATERIAL_ID}/orphan.pdf`;
    const freshPath = `user-1/${MATERIAL_ID}/fresh.pdf`;
    const expiredPath = `user-2/${MATERIAL_ID}/expired.pdf`;
    const calls = stubFetch(call => {
      if (call.url.includes('/rpc/study_prune_expired')) {
        return new Response(JSON.stringify({ explanations: 0, materials: 0, subjects: 0 }), { status: 200 });
      }
      if (call.url.includes('/rpc/study_file_sweep_candidates')) {
        return new Response(JSON.stringify([
          { material_id: MATERIAL_ID, reason: 'expired', paths: [expiredPath] },
        ]), { status: 200 });
      }
      if (call.url.includes('/rpc/study_file_expire_for')) {
        return new Response(JSON.stringify({
          action: 'deleted_expired', paths: [expiredPath],
        }), { status: 200 });
      }
      if (call.url.includes('/rpc/study_file_referenced_paths')) {
        return new Response(JSON.stringify([referencedPath]), { status: 200 });
      }
      if (call.url.includes('/object/list/study-material-files')) {
        if (call.body.prefix === '') {
          return new Response(JSON.stringify([
            { name: 'user-1', id: null }, { name: 'user-2', id: null },
          ]), { status: 200 });
        }
        if (call.body.prefix === 'user-1' || call.body.prefix === 'user-2') {
          return new Response(JSON.stringify([{ name: MATERIAL_ID, id: null }]), { status: 200 });
        }
        if (call.body.prefix === `user-1/${MATERIAL_ID}`) {
          return new Response(JSON.stringify([
            { name: 'keep.pdf', id: '1', created_at: old, metadata: { size: 1 } },
            { name: 'orphan.pdf', id: '2', created_at: old, metadata: { size: 1 } },
            { name: 'fresh.pdf', id: '3', created_at: fresh, metadata: { size: 1 } },
          ]), { status: 200 });
        }
        return new Response(JSON.stringify([]), { status: 200 });
      }
      return null;
    });
    const result = await sweepStudyFiles(env, now);
    expect(result.expired).toBe(1);
    expect(result.objectsDeleted).toBe(1);
    expect(result.orphansDeleted).toBe(1);
    const deleted = calls
      .filter(call => call.method === 'DELETE')
      .flatMap(call => call.body.prefixes as string[]);
    expect(deleted).toContain(expiredPath);
    expect(deleted).toContain(orphanPath);
    expect(deleted).not.toContain(referencedPath);
    expect(deleted).not.toContain(freshPath);
  });

  it('skips the orphan pass when referenced paths cannot be read', async () => {
    const calls = stubFetch(call => {
      if (call.url.includes('/rpc/study_file_referenced_paths')) {
        return new Response(JSON.stringify({ message: 'boom' }), { status: 500 });
      }
      if (call.url.includes('/rpc/study_file_sweep_candidates')) {
        return new Response(JSON.stringify([]), { status: 200 });
      }
      return null;
    });
    const result = await sweepStudyFiles(env);
    expect(result.orphansDeleted).toBe(0);
    expect(calls.some(call => call.url.includes('/object/list/'))).toBe(false);
    expect(calls.some(call => call.method === 'DELETE')).toBe(false);
  });
});
