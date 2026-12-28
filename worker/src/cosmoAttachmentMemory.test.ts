import { afterEach, describe, expect, it, vi } from 'vitest';
import { deleteExpiredCosmoAttachmentText, loadCosmoAttachmentText, rememberCosmoAttachmentText, MAX_STORED_ATTACHMENT_CHARS } from './cosmoAttachmentMemory';
import type { Env } from './platform';

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'svc' } as unknown as Env;

const jsonResponse = (body: unknown, ok = true) =>
  ({ ok, json: async () => body }) as unknown as Response;

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('cosmo attachment text memory', () => {
  it('stores the extracted text on the user message and keeps what the message already carried', async () => {
    const calls: Array<{ url: string; init?: RequestInit }> = [];
    vi.stubGlobal('fetch', async (url: string, init?: RequestInit) => {
      calls.push({ url, init });
      if (!init || init.method !== 'PATCH') {
        return jsonResponse([{ id: 'row-1', metadata: { fileName: 'x.pdf', kind: 'file' } }]);
      }
      return jsonResponse(null);
    });

    const ok = await rememberCosmoAttachmentText(env, {
      userId: 'u1',
      conversationId: 'conv-1',
      clientMessageId: 'msg-1',
      fileName: 'تقرير.pdf',
      text: 'نص الملف',
    });

    expect(ok).toBe(true);
    expect(calls).toHaveLength(2);
    expect(calls[0].url).toContain('client_message_id=eq.msg-1');
    const body = JSON.parse(String(calls[1].init?.body));
    expect(body.metadata).toMatchObject({ fileName: 'x.pdf', kind: 'file', attachmentText: 'نص الملف', attachmentFileName: 'تقرير.pdf' });
  });

  it('caps what it stores so one upload cannot fill a row', async () => {
    let patched: any = null;
    vi.stubGlobal('fetch', async (_url: string, init?: RequestInit) => {
      if (init?.method === 'PATCH') {
        patched = JSON.parse(String(init.body));
        return jsonResponse(null);
      }
      return jsonResponse([{ id: 'row-1', metadata: {} }]);
    });

    await rememberCosmoAttachmentText(env, {
      userId: 'u1',
      conversationId: 'conv-1',
      fileName: 'big.pdf',
      text: 'ا'.repeat(MAX_STORED_ATTACHMENT_CHARS + 500),
    });

    expect(patched.metadata.attachmentText).toHaveLength(MAX_STORED_ATTACHMENT_CHARS);
  });

  it('does nothing for a guest, an empty text, or no conversation', async () => {
    const fetchSpy = vi.fn();
    vi.stubGlobal('fetch', fetchSpy);

    await expect(rememberCosmoAttachmentText(env, { userId: 'guest', conversationId: 'c', fileName: 'a', text: 'b' })).resolves.toBe(false);
    await expect(rememberCosmoAttachmentText(env, { userId: 'u1', conversationId: 'c', fileName: 'a', text: '   ' })).resolves.toBe(false);
    await expect(rememberCosmoAttachmentText(env, { userId: 'u1', conversationId: '', fileName: 'a', text: 'b' })).resolves.toBe(false);
    await expect(loadCosmoAttachmentText(env, 'u1', '')).resolves.toBeNull();
    expect(fetchSpy).not.toHaveBeenCalled();
  });

  it('reads the newest stored file text back for the conversation', async () => {
    vi.stubGlobal('fetch', async () => jsonResponse([{
      metadata: { attachmentText: 'نص محفوظ', attachmentFileName: 'تقرير.pdf' },
      created_at: new Date(Date.now() - 2 * 24 * 3600_000).toISOString(),
    }]));
    await expect(loadCosmoAttachmentText(env, 'u1', 'conv-1')).resolves.toEqual({ fileName: 'تقرير.pdf', text: 'نص محفوظ' });
  });

  it('refuses file text older than three days on read, sweep or no sweep', async () => {
    const now = Date.now();
    vi.stubGlobal('fetch', async () => jsonResponse([{
      metadata: {
        attachmentText: 'نص قديم', attachmentFileName: 'old.pdf',
        attachmentExpiresAt: new Date(now - 60_000).toISOString(),
      },
      created_at: new Date(now - 4 * 24 * 3600_000).toISOString(),
    }]));
    await expect(loadCosmoAttachmentText(env, 'u1', 'conv-1', now)).resolves.toBeNull();
    // Legacy rows without an expiry stamp expire by message age too.
    vi.stubGlobal('fetch', async () => jsonResponse([{
      metadata: { attachmentText: 'نص قديم', attachmentFileName: 'old.pdf' },
      created_at: new Date(now - 3 * 24 * 3600_000 - 60_000).toISOString(),
    }]));
    await expect(loadCosmoAttachmentText(env, 'u1', 'conv-1', now)).resolves.toBeNull();
  });

  it('stamps a three-day expiry when the file text is stored', async () => {
    let patched: any = null;
    vi.stubGlobal('fetch', async (_url: string, init?: RequestInit) => {
      if (init?.method === 'PATCH') { patched = JSON.parse(String(init.body)); return jsonResponse(null); }
      return jsonResponse([{ id: 'row-1', metadata: {} }]);
    });
    const now = 1_700_000_000_000;
    await rememberCosmoAttachmentText(env, {
      userId: 'u1', conversationId: 'conv-1', fileName: 'x.pdf', text: 'نص', now,
    });
    expect(Date.parse(patched.metadata.attachmentExpiresAt) - now).toBe(3 * 24 * 3600_000);
  });

  it('deletes expired attachment text completely and keeps the message itself', async () => {
    const patches: Array<{ url: string; body: any }> = [];
    vi.stubGlobal('fetch', async (url: string, init?: RequestInit) => {
      if (init?.method === 'PATCH') {
        patches.push({ url, body: JSON.parse(String(init.body)) });
        return jsonResponse(null);
      }
      // The sweep query itself only returns rows past the three-day cutoff.
      expect(url).toContain('attachmentText=not.is.null');
      expect(url).toContain('created_at=lt.');
      return jsonResponse([{
        id: 'row-old',
        metadata: {
          fileName: 'old.pdf', attachmentText: 'نص الملف كله',
          attachmentFileName: 'old.pdf', attachmentExpiresAt: '2026-12-20T00:00:00.000Z',
        },
      }]);
    });
    await expect(deleteExpiredCosmoAttachmentText(env, Date.now())).resolves.toBe(1);
    expect(patches).toHaveLength(1);
    expect(patches[0].url).toContain('id=eq.row-old');
    expect(patches[0].body.metadata).toEqual({ fileName: 'old.pdf' });
  });

  it('returns null when the conversation never carried a file', async () => {
    vi.stubGlobal('fetch', async () => jsonResponse([]));
    await expect(loadCosmoAttachmentText(env, 'u1', 'conv-1')).resolves.toBeNull();
  });
});
