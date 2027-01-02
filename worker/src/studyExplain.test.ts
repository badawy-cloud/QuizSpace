import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  buildStudyExplainPrompt,
  handleStudyExplainRoutes,
  isAckOnlyReply,
  pollStudyExplanations,
  STUDY_EXPLAIN_REPLY_TARGET_MAX,
  truncateExplanationBody,
} from './studyExplain';

const env = {
  SUPABASE_URL: 'https://x.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
  SUPABASE_SERVICE_ROLE_KEY: 'service',
  COSMO_CLIENT_TOKEN: 'client-token',
  COSMO_ASSISTANT_TOKEN: 'assistant-token',
} as any;
const headers = { 'Content-Type': 'application/json' };
const MATERIAL_ID = '11111111-2222-3333-4444-555555555555';
const EXPLANATION_ID = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
const FILE_PATH = `user-1/${MATERIAL_ID}/99999999-8888-7777-6666-555555555555.txt`;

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
    authHeader: 'Bearer <redacted>',
    startTime: Date.now(),
  } as any;
}

interface Call { url: string; method: string; body: any; init?: RequestInit }

const JOB = {
  explanation_id: EXPLANATION_ID,
  existing: false,
  status: 'pending',
  subject_id: '22222222-3333-4444-5555-666666666666',
  subject_name: 'فسيولوجي',
  material_id: MATERIAL_ID,
  material_title: 'القلب والدورة الدموية',
  material_type: 'lecture',
  kind: 'file',
  source_ref: null,
  note: 'ركز على المعادلات',
  file_path: FILE_PATH,
  file_name: 'heart.txt',
  file_mime: 'text/plain',
};

/**
 * One stub for every door the module touches: quota counts, plan/admin
 * reads, study-explain RPCs, storage download + deferred re-host, the
 * gateway, and the performance log. `overrides` replaces single doors.
 */
function stubFetch(overrides: {
  quotaRequests?: number;
  job?: Record<string, unknown>;
  gatewayCreate?: () => Response;
  gatewayStatus?: () => Response;
  completeResult?: boolean;
  pendingRows?: unknown[];
} = {}) {
  const calls: Call[] = [];
  vi.stubGlobal('fetch', vi.fn(async (url: string, init?: RequestInit) => {
    const call: Call = {
      url: String(url),
      method: init?.method || 'GET',
      body: typeof init?.body === 'string' ? JSON.parse(init.body) : null,
      init,
    };
    calls.push(call);
    const u = call.url;
    if (u.includes('/rest/v1/ai_performance_logs')) {
      if (call.method === 'POST') return new Response('{}', { status: 201 });
      const total = u.includes('operation=eq.cosmo_chat') ? (overrides.quotaRequests ?? 0) : 0;
      return new Response('[]', { status: 200, headers: { 'content-range': `0-0/${total}` } });
    }
    if (u.includes('/rest/v1/users')) return new Response('[]', { status: 200 });
    if (u.includes('/rpc/study_explain_request_for') || u.includes('/rpc/study_explain_retry_for')) {
      return new Response(JSON.stringify(overrides.job ?? JOB), { status: 200 });
    }
    if (u.includes('/rpc/study_explain_attach_gateway_for')) {
      return new Response('true', { status: 200 });
    }
    if (u.includes('/rpc/study_explain_fail_for')) return new Response('true', { status: 200 });
    if (u.includes('/rpc/study_explain_complete_for')) {
      return new Response(String(overrides.completeResult ?? true), { status: 200 });
    }
    if (u.includes('/rpc/study_explain_sweep_stale')) return new Response('0', { status: 200 });
    if (u.includes('/rpc/study_explain_pending')) {
      return new Response(JSON.stringify(overrides.pendingRows ?? []), { status: 200 });
    }
    if (u.includes('/storage/v1/object/study-material-files/')) {
      return new Response('نص المحاضرة عن القلب وضغط الدم', { status: 200 });
    }
    if (u.includes('/storage/v1/object/quiz-extraction-uploads/')) {
      return new Response('{}', { status: 200 });
    }
    if (u.includes('cosmo-gateway') && u.endsWith('/v1/messages') && call.method === 'POST') {
      return overrides.gatewayCreate
        ? overrides.gatewayCreate()
        : new Response(JSON.stringify({ id: 'gw-1' }), { status: 200 });
    }
    if (u.includes('cosmo-gateway') && u.includes('/v1/messages/')) {
      return overrides.gatewayStatus
        ? overrides.gatewayStatus()
        : new Response(JSON.stringify({ status: 'pending' }), { status: 200 });
    }
    return new Response('{}', { status: 200 });
  }));
  return calls;
}

const rpcCalls = (calls: Call[], fn: string) => calls.filter(c => c.url.includes(`/rpc/${fn}`));
const gatewayCreates = (calls: Call[]) =>
  calls.filter(c => c.url.includes('cosmo-gateway') && c.method === 'POST');
const logPosts = (calls: Call[]) =>
  calls.filter(c => c.url.includes('/rest/v1/ai_performance_logs') && c.method === 'POST');

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('study explain prompt', () => {
  it('wraps member data and demands markdown-only, no ack', () => {
    const prompt = buildStudyExplainPrompt(JOB as any, {
      name: 'heart.txt',
      link: 'https://worker.test/api/ai/file/deferred/user-1/x.txt?t=1&s=abc',
      textExcerpt: 'نص المحاضرة',
    });
    expect(prompt).toContain('«القلب والدورة الدموية»');
    expect(prompt).toContain('«فسيولوجي»');
    expect(prompt).toContain('<<<STUDY_MATERIAL_DATA>>>');
    expect(prompt).toContain('ركز على المعادلات');
    expect(prompt).toContain('https://worker.test/api/ai/file/deferred/');
    expect(prompt).toContain('> تعريف:');
    expect(prompt).toContain('> اسكيمة الحفظ:');
    expect(prompt).toContain('> تنبيه امتحان:');
    expect(prompt).toContain('ممنوع تقول «استلمت»');
    expect(prompt).toContain('بنك أسئلة اختيار من متعدد');
    // Reply-length contract: capped well under the gateway's 12000 ceiling
    // from the start, so a long explanation is never refused whole.
    expect(STUDY_EXPLAIN_REPLY_TARGET_MAX).toBe(9000);
    expect(prompt).toContain('بحد أقصى 9000 حرف');
    expect(prompt).toContain('مفاهيم مجمعة');
  });

  it('truncates an over-long reply at a section boundary with an honest note', () => {
    const body = `# القسم الأول\n\n${'شرح. '.repeat(400)}\n\n# القسم الثاني\n\n${'تفاصيل. '.repeat(400)}`;
    const cut = truncateExplanationBody(body, 2000);
    expect(cut.length).toBeLessThanOrEqual(2000);
    expect(cut).toContain('# القسم الأول');
    expect(cut).not.toContain('# القسم الثاني');
    expect(cut).toContain('اتقص عند آخر قسم كامل');
    expect(truncateExplanationBody('# قصير', 2000)).toBe('# قصير');
  });

  it('recognises an ack-only reply', () => {
    expect(isAckOnlyReply('استلمت الملف، بقرأه وبشتغل عليه.')).toBe(true);
    expect(isAckOnlyReply('# شرح القلب\n\nالمحتوى')).toBe(false);
  });
});

describe('study explain start route', () => {
  it('creates the job, hands the file to the gateway, attaches, and charges nothing yet', async () => {
    const calls = stubFetch();
    const response = await handleStudyExplainRoutes(
      context('/api/ai/study-explain', { material_id: MATERIAL_ID }),
    );
    expect(response?.status).toBe(200);
    expect(await response!.json()).toEqual({
      ok: true, explanation_id: EXPLANATION_ID, status: 'pending',
    });

    const request = rpcCalls(calls, 'study_explain_request_for')[0];
    expect(request.body).toEqual({ p_actor_uid: 'user-1', p_material_id: MATERIAL_ID });

    // The member file was downloaded from the study bucket and re-hosted
    // behind our signed door; the gateway job carries that link + excerpt.
    expect(calls.some(c => c.url.includes(`/storage/v1/object/study-material-files/${FILE_PATH}`))).toBe(true);
    const creates = gatewayCreates(calls);
    expect(creates).toHaveLength(1);
    expect(creates[0].body.kind).toBe('explain');
    expect(creates[0].body.request_id).toBeTruthy();
    expect(creates[0].body.message).toContain('/api/ai/file/deferred/');
    expect(creates[0].body.message).toContain('نص المحاضرة عن القلب');
    expect((creates[0].init?.headers as any).authorization).toContain('client-token');

    const attach = rpcCalls(calls, 'study_explain_attach_gateway_for')[0];
    expect(attach.body.p_actor_uid).toBe('user-1');
    expect(attach.body.p_explanation_id).toBe(EXPLANATION_ID);
    expect(attach.body.p_gateway_id).toBe('gw-1');
    expect(attach.body.p_request_id).toBe(creates[0].body.request_id);

    // Charged only when the explanation lands (poll), never at start.
    expect(logPosts(calls)).toHaveLength(0);
  });

  it('retry goes through the retry RPC', async () => {
    const calls = stubFetch({ job: { ...JOB, file_path: null, file_name: null, file_mime: null } });
    const response = await handleStudyExplainRoutes(
      context('/api/ai/study-explain/retry', { explanation_id: EXPLANATION_ID }),
    );
    expect(response?.status).toBe(200);
    expect(rpcCalls(calls, 'study_explain_retry_for')[0].body)
      .toEqual({ p_actor_uid: 'user-1', p_explanation_id: EXPLANATION_ID });
    expect(gatewayCreates(calls)).toHaveLength(1);
  });

  it('an existing pending job is handed back with no new gateway job', async () => {
    const calls = stubFetch({ job: { ...JOB, existing: true, status: 'pending' } });
    const response = await handleStudyExplainRoutes(
      context('/api/ai/study-explain', { material_id: MATERIAL_ID }),
    );
    expect(response?.status).toBe(200);
    expect(await response!.json()).toEqual({
      ok: true, explanation_id: EXPLANATION_ID, status: 'pending', existing: true,
    });
    expect(gatewayCreates(calls)).toHaveLength(0);
    expect(rpcCalls(calls, 'study_explain_attach_gateway_for')).toHaveLength(0);
    expect(logPosts(calls)).toHaveLength(0);
  });

  it('quota refusal happens before any RPC or gateway call', async () => {
    const calls = stubFetch({ quotaRequests: 120 });
    const response = await handleStudyExplainRoutes(
      context('/api/ai/study-explain', { material_id: MATERIAL_ID }),
    );
    expect(response?.status).toBe(429);
    const data = await response!.json() as any;
    expect(data.code).toBe('cosmo_daily_requests');
    expect(calls.filter(c => c.url.includes('/rpc/study_explain'))).toHaveLength(0);
    expect(gatewayCreates(calls)).toHaveLength(0);
  });

  it('gateway failure marks the row failed and logs no charge', async () => {
    const calls = stubFetch({
      gatewayCreate: () => new Response('down', { status: 500 }),
    });
    const response = await handleStudyExplainRoutes(
      context('/api/ai/study-explain', { material_id: MATERIAL_ID }),
    );
    expect(response?.status).toBe(502);
    const fail = rpcCalls(calls, 'study_explain_fail_for')[0];
    expect(fail.body.p_explanation_id).toBe(EXPLANATION_ID);
    expect(fail.body.p_gateway_id).toBeNull();
    expect(fail.body.p_error_code).toBe('gateway_unavailable');
    expect(rpcCalls(calls, 'study_explain_attach_gateway_for')).toHaveLength(0);
    expect(logPosts(calls)).toHaveLength(0);
  });

  it('gateway daily limit fails the row as daily_limit with the Arabic ceiling text', async () => {
    const calls = stubFetch({
      gatewayCreate: () => new Response(
        JSON.stringify({ error: 'daily_limit_reached', daily_limit: 50 }), { status: 429 },
      ),
    });
    const response = await handleStudyExplainRoutes(
      context('/api/ai/study-explain', { material_id: MATERIAL_ID }),
    );
    expect(response?.status).toBe(429);
    const data = await response!.json() as any;
    expect(data.code).toBe('daily_limit');
    expect(data.error).toContain('لطلبات الشرح (50');
    expect(rpcCalls(calls, 'study_explain_fail_for')[0].body.p_error_code).toBe('daily_limit');
    expect(logPosts(calls)).toHaveLength(0);
  });
});

describe('study explain poll', () => {
  const pendingRow = {
    id: EXPLANATION_ID,
    user_id: 'user-1',
    gateway_id: 'gw-1',
    request_id: 'req-1',
    requested_at: new Date(Date.now() - 60_000).toISOString(),
  };

  it('done reply completes the row and logs the charge exactly once', async () => {
    const calls = stubFetch({
      pendingRows: [pendingRow],
      gatewayStatus: () => new Response(
        JSON.stringify({ status: 'done', reply: '# شرح القلب\n\n> تعريف: عضلة ضاخة.' }),
        { status: 200 },
      ),
    });
    const first = await pollStudyExplanations(env);
    expect(first).toEqual({ checked: 1, completed: 1, failed: 0, swept: 0 });
    // Sweep runs before the pending read.
    const sweepAt = calls.findIndex(c => c.url.includes('study_explain_sweep_stale'));
    const pendingAt = calls.findIndex(c => c.url.includes('study_explain_pending'));
    expect(sweepAt).toBeGreaterThanOrEqual(0);
    expect(sweepAt).toBeLessThan(pendingAt);

    const complete = rpcCalls(calls, 'study_explain_complete_for')[0];
    expect(complete.body.p_actor_uid).toBe('user-1');
    expect(complete.body.p_explanation_id).toBe(EXPLANATION_ID);
    expect(complete.body.p_gateway_id).toBe('gw-1');
    expect(complete.body.p_body_md).toContain('# شرح القلب');
    const logs = logPosts(calls);
    expect(logs).toHaveLength(1);
    expect(logs[0].body).toMatchObject({
      user_id: 'user-1', operation: 'cosmo_deferred',
      provider: 'cosmo-gateway', model: 'agent-pool', status: 'success',
    });

    // A repeated poll whose complete no longer lands must not charge again.
    const calls2 = stubFetch({
      pendingRows: [pendingRow],
      completeResult: false,
      gatewayStatus: () => new Response(
        JSON.stringify({ status: 'done', reply: '# شرح القلب' }), { status: 200 },
      ),
    });
    const second = await pollStudyExplanations(env);
    expect(second.completed).toBe(0);
    expect(logPosts(calls2)).toHaveLength(0);
  });

  it('an ack-only reply fails the row instead of being saved as the explanation', async () => {
    const calls = stubFetch({
      pendingRows: [pendingRow],
      gatewayStatus: () => new Response(
        JSON.stringify({ status: 'done', reply: 'استلمت الملف، بقرأه وبشتغل عليه. الشرح هيوصلك كمان شوية.' }),
        { status: 200 },
      ),
    });
    const result = await pollStudyExplanations(env);
    expect(result.failed).toBe(1);
    expect(result.completed).toBe(0);
    expect(rpcCalls(calls, 'study_explain_complete_for')).toHaveLength(0);
    expect(rpcCalls(calls, 'study_explain_fail_for')[0].body.p_error_code).toBe('ack_only');
    expect(logPosts(calls)).toHaveLength(0);
  });

  it('an expired gateway job fails the row as gateway_failed', async () => {
    const calls = stubFetch({
      pendingRows: [pendingRow],
      gatewayStatus: () => new Response(JSON.stringify({ status: 'expired' }), { status: 200 }),
    });
    const result = await pollStudyExplanations(env);
    expect(result.failed).toBe(1);
    expect(rpcCalls(calls, 'study_explain_fail_for')[0].body.p_error_code).toBe('gateway_failed');
    expect(logPosts(calls)).toHaveLength(0);
  });

  it('a gateway job gone (404) fails the row promptly instead of pending silently', async () => {
    const calls = stubFetch({
      pendingRows: [pendingRow],
      gatewayStatus: () => new Response(JSON.stringify({ error: 'not_found' }), { status: 404 }),
    });
    const result = await pollStudyExplanations(env);
    expect(result.failed).toBe(1);
    expect(result.completed).toBe(0);
    expect(rpcCalls(calls, 'study_explain_fail_for')[0].body.p_error_code).toBe('gateway_failed');
    expect(logPosts(calls)).toHaveLength(0);
  });

  it('a row past the 30-minute window fails as timeout without asking the gateway', async () => {
    const calls = stubFetch({
      pendingRows: [{ ...pendingRow, requested_at: new Date(Date.now() - 31 * 60_000).toISOString() }],
    });
    const result = await pollStudyExplanations(env);
    expect(result.failed).toBe(1);
    expect(rpcCalls(calls, 'study_explain_fail_for')[0].body.p_error_code).toBe('timeout');
    expect(calls.filter(c => c.url.includes('cosmo-gateway'))).toHaveLength(0);
  });
});
