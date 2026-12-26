import { afterEach, describe, expect, it, vi } from 'vitest';
import { sweepStalledExtractionJobs, STALLED_JOB_SWEEP_LIMIT } from './stalledJobs';

/**
 * The sweep is the only thing that revives a job whose queue message died or whose worker was killed.
 * These tests pin the two classes it may touch, and the rule that it never touches a job a live worker
 * is still reading.
 */
function env(send = vi.fn(async () => undefined)) {
  return {
    SUPABASE_URL: 'https://db.test',
    SUPABASE_ANON_KEY: 'anon',
    SUPABASE_SERVICE_ROLE_KEY: 'service',
    EXTRACTION_JOBS: { send },
  } as never;
}

function jsonResponse(body: unknown, ok = true) {
  return { ok, status: ok ? 200 : 500, json: async () => body } as unknown as Response;
}

afterEach(() => vi.unstubAllGlobals());

describe('the stalled extraction sweep', () => {
  it('touches only a stale pending job and a job whose lease has expired', async () => {
    const send = vi.fn(async () => undefined);
    const calls: string[] = [];
    const fetchMock = vi.fn(async (url: string) => {
      calls.push(String(url));
      if (calls.length === 1) {
        return jsonResponse([
          { id: 'job-pending', status: 'pending', user_id: 'u1' },
          { id: 'job-dead', status: 'processing', user_id: 'u1' },
        ]);
      }
      return jsonResponse([{ id: calls.length === 2 ? 'job-pending' : 'job-dead' }]);
    });
    vi.stubGlobal('fetch', fetchMock);

    const result = await sweepStalledExtractionJobs(env(send));

    expect(result).toEqual({ candidates: 2, requeued: 2 });
    expect(calls[0]).toContain('status.eq.pending,updated_at.lt.');
    expect(calls[0]).toContain('processing_lease_expires_at.is.null');
    expect(calls[0]).toContain(`limit=${STALLED_JOB_SWEEP_LIMIT}`);
    // A pending job is only taken while it is still older than the grace window; a processing job only
    // while its lease is still expired. A live worker renews the lease, so it never matches again.
    expect(calls[1]).toContain('status=eq.pending&updated_at=lt.');
    expect(calls[2]).toContain('status=eq.processing&updated_at=lt.');
    expect(calls[2]).toContain('processing_lease_expires_at.is.null');
    expect(send).toHaveBeenCalledTimes(2);
  });

  it('does not enqueue a job another sweep already took', async () => {
    const send = vi.fn(async () => undefined);
    let call = 0;
    vi.stubGlobal('fetch', vi.fn(async () => {
      call += 1;
      return call === 1 ? jsonResponse([{ id: 'job-1', status: 'pending', user_id: 'u1' }]) : jsonResponse([]);
    }));

    const result = await sweepStalledExtractionJobs(env(send));

    expect(result).toEqual({ candidates: 1, requeued: 0 });
    expect(send).not.toHaveBeenCalled();
  });

  it('does nothing at all without the worker credential', async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal('fetch', fetchMock);
    const noKey = { SUPABASE_URL: 'https://db.test', SUPABASE_ANON_KEY: 'anon', EXTRACTION_JOBS: { send: vi.fn() } } as never;

    expect(await sweepStalledExtractionJobs(noKey)).toEqual({ candidates: 0, requeued: 0 });
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
