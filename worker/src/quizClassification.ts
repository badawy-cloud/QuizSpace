import type { Env } from './platform';
import { GROQ_TEXT_MODEL, ZAI_TEXT_MODEL, generateWithProviderChain } from './providerChain';
import {
  GENERAL_CATEGORY,
  normalizeCategory,
  sanitizeTags,
  taxonomyInstruction,
} from './quizTaxonomy';
import { apiFailureFrom } from './apiFailure';

/**
 * Server-side classification of quizzes.
 *
 * Every quiz that reaches the database without a real subject category is
 * picked up by the worker's scheduled sweep, classified with the AI chain, and
 * written back. Nothing on the client is trusted to do it: a quiz created by
 * any path - manual form, file extraction, Cosmo, an admin import - ends up in
 * this queue because the queue is "a row whose category is still عام".
 *
 * When the model cannot name a category, the quiz keeps عام and stays
 * unclassified: a wrong subject is worse than no subject, because a wrong one
 * files the quiz under a track where no student will ever look for it.
 */

const MAX_ATTEMPTS = 3;
const DEFAULT_BATCH = 15;
const QUESTION_SAMPLE = 8;
const QUESTION_CHARS = 220;

type CandidateRow = {
  id: string;
  title: string | null;
  description: string | null;
  questions: unknown;
  classification_attempts?: number | null;
};

export type ClassificationResult = {
  classified: number;
  general: number;
  failed: number;
  remaining: number;
  sample: Array<{ id: string; category: string; tags: string[] }>;
};

function rest(env: Env, path: string, init: RequestInit = {}) {
  const key = env.SUPABASE_SERVICE_ROLE_KEY as string;
  // Every Supabase call is bounded. A single hung fetch used to hold the sweep past the
  // point where the invocation is killed, so the run filed nothing, wrote nothing, and
  // left the same quizzes first in the queue for the next run to hang on again.
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 4_000);
  return fetch(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/${path}`, {
    ...init,
    signal: controller.signal,
    headers: {
      apikey: key,
      Authorization: `Bearer ${key}`,
      'Content-Type': 'application/json',
      ...(init.headers || {}),
    },
  }).finally(() => clearTimeout(timer));
}

/** The text the model sees: what the quiz is called, what it claims, and a few real questions. */
export function classificationSource(row: CandidateRow): string {
  const questions = Array.isArray(row.questions) ? row.questions : [];
  const lines = questions
    .slice(0, QUESTION_SAMPLE)
    .map((question, index) => {
      const text = question && typeof question === 'object'
        ? String((question as Record<string, unknown>).text ?? '')
        : '';
      return text.trim() ? `${index + 1}. ${text.trim().replace(/\s+/g, ' ').slice(0, QUESTION_CHARS)}` : '';
    })
    .filter(Boolean);
  return [
    `العنوان: ${String(row.title ?? '').trim().slice(0, 200) || '(بدون عنوان)'}`,
    `الوصف: ${String(row.description ?? '').trim().slice(0, 400) || '(بدون وصف)'}`,
    lines.length ? `أسئلة من الاختبار:\n${lines.join('\n')}` : 'لا توجد أسئلة متاحة.',
  ].join('\n');
}

export function classificationMessages(row: CandidateRow) {
  return [
    {
      role: 'system',
      content: [
        'أنت مصنّف اختبارات دراسية في منصة عربية للاختبارات. مهمتك اختيار تصنيف واحد للاختبار ثم من 1 إلى 4 وسوم موضوعية.',
        taxonomyInstruction(),
        'قواعد:',
        '- اختر تصنيفاً واحداً من القائمة كما هو مكتوب. لا تخترع تصنيفاً جديداً ولا تكتب أكثر من تصنيف.',
        `- إذا كان المحتوى غير واضح أو مختلطاً بلا مجال غالب، أعد "${GENERAL_CATEGORY}".`,
        '- الوسوم كلمات موضوعية مفيدة للبحث (أمثلة: القلب، الكربوهيدرات، البلاغة، التكامل)، بلغة الاختبار نفسها، كل وسم من كلمة إلى ثلاث كلمات، بلا تكرار للتصنيف.',
        '- أعد JSON فقط بهذا الشكل: {"category":"...","tags":["..."]}',
      ].join('\n'),
    },
    { role: 'user', content: classificationSource(row) },
  ];
}

/** Models wrap JSON in fences and prose; take the first balanced object and nothing else. */
export function parseClassification(text: string): { category: string | null; tags: string[]; raw: string } {
  const raw = String(text || '');
  const start = raw.indexOf('{');
  const end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) return { category: null, tags: [], raw: '' };
  let parsed: any = null;
  try {
    parsed = JSON.parse(raw.slice(start, end + 1));
  } catch {
    return { category: null, tags: [], raw: '' };
  }
  const category = normalizeCategory(parsed?.category);
  // The raw answer is kept so an unfiled quiz can say what the model actually said.
  const answer = typeof parsed?.category === 'string' ? parsed.category.trim().slice(0, 60) : '';
  return { category, tags: sanitizeTags(parsed?.tags, category), raw: answer };
}

const ZAI_URL = 'https://api.z.ai/api/paas/v4/chat/completions';
const GROQ_URL = 'https://api.groq.com/openai/v1/chat/completions';

async function postChat(url: string, key: string, model: string, messages: unknown[]): Promise<string> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8_000);
  try {
    const response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` },
      // JSON mode: a model that answers in prose costs a second call and a retry.
      body: JSON.stringify({ model, messages, max_tokens: 400, temperature: 0, response_format: { type: 'json_object' } }),
      signal: controller.signal,
    });
    if (!response.ok) throw new Error(`${model} answered ${response.status}`);
    const payload: any = await response.json();
    const text = payload?.choices?.[0]?.message?.content;
    if (typeof text !== 'string' || !text.trim()) throw new Error(`${model} returned an empty response`);
    return text;
  } finally {
    clearTimeout(timer);
  }
}

/**
 * One classifier call, deliberately not through the provider chain.
 *
 * The sweep shares the cron invocation's subrequest budget with the notification
 * emails, and the chain spends several subrequests per call (telemetry, provider
 * health, then the model). Measured on the live sweep: eight quizzes, then the
 * invocation ran out. A direct call is one subrequest, so a run files many more.
 */
async function callClassifier(
  env: Env,
  messages: unknown[],
  state: { zaiDown: boolean; groqDown: boolean },
): Promise<string> {
  let lastError: unknown = null;
  // One dead provider must not cost every quiz in the run its own timeout: the first
  // failure parks that provider for the rest of the sweep and the next one takes over.
  if (env.ZAI_API_KEY && !state.zaiDown) {
    try { return await postChat(ZAI_URL, env.ZAI_API_KEY, ZAI_TEXT_MODEL, messages); } catch (error) { lastError = error; state.zaiDown = true; }
  }
  if (env.GROQ_API_KEY && !state.groqDown) {
    try { return await postChat(GROQ_URL, env.GROQ_API_KEY, GROQ_TEXT_MODEL, messages); } catch (error) { lastError = error; state.groqDown = true; }
  }
  try {
    const result = await generateWithProviderChain(env, messages as any, {
      max_tokens: 400,
      temperature: 0,
      timeoutMs: 25_000,
      noReasoning: true,
      preferInception: true,
      response_format: { type: 'json_object' },
    });
    return result.text;
  } catch (error) {
    throw lastError || error;
  }
}

const ROW_BUDGET_MS = 6_000;

/** Give one quiz at most twelve seconds, then abandon it and let a later run try again. */
function withRowBudget<T>(work: Promise<T>): Promise<T> {
  return Promise.race([
    work,
    new Promise<T>((_, reject) => setTimeout(() => reject(new Error('classifier_timeout')), ROW_BUDGET_MS)),
  ]);
}

async function classifyOne(
  env: Env,
  row: CandidateRow,
  state: { zaiDown: boolean; groqDown: boolean },
): Promise<{ category: string | null; tags: string[]; raw: string }> {
  const messages = classificationMessages(row);
  const parsed = parseClassification(await callClassifier(env, messages, state));
  if (parsed.raw) return parsed;
  // Nothing usable came back (empty body or prose). One stricter retry, then give up on this row.
  return parseClassification(await callClassifier(env, [
    ...messages,
    { role: 'user', content: 'أعد JSON فقط بالشكل {"category":"التصنيف","tags":["وسم"]} ولا تكتب أي نص آخر.' },
  ], state));
}

async function markAttempt(env: Env, id: string, attempts: number, error: string) {
  await rest(env, `quizzes?id=eq.${encodeURIComponent(id)}`, {
    method: 'PATCH',
    headers: { Prefer: 'return=minimal' },
    body: JSON.stringify({
      classification_attempts: attempts,
      classification_error: error.slice(0, 300),
      ...(attempts >= MAX_ATTEMPTS ? { category_source: 'fallback' } : {}),
    }),
  });
}

async function saveClassification(env: Env, id: string, category: string, tags: string[], attempts: number) {
  const response = await rest(env, `quizzes?id=eq.${encodeURIComponent(id)}`, {
    method: 'PATCH',
    headers: { Prefer: 'return=minimal' },
    body: JSON.stringify({
      category,
      tags,
      category_source: 'ai',
      classified_at: new Date().toISOString(),
      classification_attempts: attempts,
      classification_error: null,
    }),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('classification save failed', response));
}

/**
 * One sweep. Returns what it did so the caller (and the tests) can see it;
 * a failure on one quiz never stops the rest.
 */
export type SweepRunRecord = {
  startedAt: string;
  candidates: number;
  filed: number;
  general: number;
  failed: number;
  remaining: number;
  stoppedReason: string;
  error?: string;
};

/**
 * One row per sweep, so a stall names its own cause instead of being guessed from
 * quiz timestamps. Bookkeeping failure is swallowed: it must never break the sweep.
 */
/** Opens the run row before any work happens, so a run that is killed still leaves a trace. */
async function startSweepRun(env: Env, startedAt: string, candidates: number): Promise<number | null> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY || !env.SUPABASE_URL) return null;
  try {
    const response = await rest(env, 'classification_sweep_runs', {
      method: 'POST',
      headers: { Prefer: 'return=representation' },
      body: JSON.stringify({ started_at: startedAt, candidates_seen: candidates, stopped_reason: 'running' }),
    });
    if (!response.ok) return null;
    const rows = (await response.json()) as Array<{ id: number }>;
    return rows?.[0]?.id ?? null;
  } catch {
    return null;
  }
}

async function finishSweepRun(env: Env, id: number | null, run: Omit<SweepRunRecord, 'startedAt'> & { startedAt: string }): Promise<void> {
  // The row opened at the start is closed here. If this line is never reached the row still
  // says 'running', which is how a killed run is told apart from a finished one.
  if (id == null) {
    await recordSweepRun(env, { ...run });
    return;
  }
  if (!env.SUPABASE_SERVICE_ROLE_KEY || !env.SUPABASE_URL) return;
  try {
    const response = await rest(env, `classification_sweep_runs?id=eq.${id}`, {
      method: 'PATCH',
      headers: { Prefer: 'return=minimal' },
      body: JSON.stringify({
        finished_at: new Date().toISOString(),
        filed: run.filed,
        general: run.general,
        failed: run.failed,
        remaining: run.remaining,
        stopped_reason: run.stoppedReason,
        duration_ms: Math.max(0, Date.now() - Date.parse(run.startedAt)),
        error: run.error ? run.error.slice(0, 300) : null,
      }),
    });
    // A close that did not land would leave the row reading 'running', which is the signal
    // for a killed run. Write the summary separately rather than lose the run.
    if (!response.ok) await recordSweepRun(env, { ...run });
  } catch {
    // Nothing to do: the run row still shows that it started.
  }
}

export async function recordSweepRun(env: Env, run: SweepRunRecord): Promise<void> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY || !env.SUPABASE_URL) return;
  try {
    await rest(env, 'classification_sweep_runs', {
      method: 'POST',
      headers: { Prefer: 'return=minimal' },
      body: JSON.stringify({
        started_at: run.startedAt,
        finished_at: new Date().toISOString(),
        candidates_seen: run.candidates,
        filed: run.filed,
        general: run.general,
        failed: run.failed,
        remaining: run.remaining,
        stopped_reason: run.stoppedReason,
        error: run.error ? run.error.slice(0, 300) : null,
        duration_ms: Math.max(0, Date.now() - Date.parse(run.startedAt)),
      }),
    });
  } catch {
    // Nothing to do: the next run records itself.
  }
}

export async function classifyPendingQuizzes(
  env: Env,
  options: { limit?: number } = {},
): Promise<ClassificationResult> {
  const empty: ClassificationResult = { classified: 0, general: 0, failed: 0, remaining: 0, sample: [] };
  if (!env.SUPABASE_SERVICE_ROLE_KEY || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return empty;

  const limit = Math.max(1, Math.min(options.limit ?? DEFAULT_BATCH, 50));
  const query = [
    'select=id,title,description,questions,classification_attempts',
    `category=eq.${encodeURIComponent(GENERAL_CATEGORY)}`,
    'category_source=is.null',
    `classification_attempts=lt.${MAX_ATTEMPTS}`,
    'order=created_at.desc',
    `limit=${limit}`,
  ].join('&');

  const response = await rest(env, `quizzes?${query}`);
  if (!response.ok) throw new Error(`supabase ${response.status}`);
  const rows = (await response.json()) as CandidateRow[];
  const sweepStartedAt = new Date().toISOString();
  const runId = await startSweepRun(env, sweepStartedAt, Array.isArray(rows) ? rows.length : 0);
  if (!Array.isArray(rows) || rows.length === 0) {
    // Close the row this run opened. Inserting a second row here left the first one saying
    // 'running' for ever, which made a finished run look like a killed one.
    await finishSweepRun(env, runId, {
      startedAt: sweepStartedAt,
      candidates: 0,
      filed: 0,
      general: 0,
      failed: 0,
      remaining: 0,
      stoppedReason: 'no_candidates',
    });
    return empty;
  }

  const result: ClassificationResult = { ...empty };
  // A cron invocation has a wall-clock budget shared with the other sweeps; stop cleanly and let
  // the next run continue rather than being cut off mid-row.
  // The cron invocation is killed roughly thirty seconds in, so the sweep finishes on its
  // own first: one hanging quiz used to eat a whole run, and every later run hit the same
  // quiz first and filed nothing.
  const startedAt = new Date().toISOString();
  const deadline = Date.now() + 12_000;
  const providerState = { zaiDown: false, groqDown: false };
  let stoppedReason = 'exhausted';
  for (const row of rows) {
    if (!row?.id) continue;
    if (Date.now() > deadline) { stoppedReason = 'deadline'; break; }
    const attempts = Number(row.classification_attempts ?? 0) + 1;
    try {
      // The whole row - the model call and the write that records its answer - sits inside
      // one budget. Capping only the model call let a slow write run the loop past the point
      // where the invocation is killed, which is why runs died with no closing row.
      const outcome = await withRowBudget((async () => {
        const parsed = await classifyOne(env, row, providerState);
        if (!parsed.category) {
          // "Could not tell" is an answer: keep the quiz unclassified rather than guessing.
          await markAttempt(env, row.id, attempts, parsed.raw ? `no_confident_category:${parsed.raw}` : 'no_confident_category');
          return { kind: 'general' as const, parsed };
        }
        await saveClassification(env, row.id, parsed.category, parsed.tags, attempts);
        return { kind: 'classified' as const, parsed };
      })());
      if (outcome.kind === 'general') {
        result.general += 1;
        continue;
      }
      result.classified += 1;
      if (result.sample.length < 5) result.sample.push({ id: row.id, category: outcome.parsed.category ?? '', tags: outcome.parsed.tags });
    } catch (error) {
      result.failed += 1;
      const message = error instanceof Error ? error.message : String(error);
      await markAttempt(env, row.id, attempts, message).catch(() => {});
    }
  }

  const remaining = await rest(env, `quizzes?select=id&category=eq.${encodeURIComponent(GENERAL_CATEGORY)}&category_source=is.null&classification_attempts=lt.${MAX_ATTEMPTS}&limit=200`);
  if (remaining.ok) {
    const left = (await remaining.json()) as unknown[];
    result.remaining = Array.isArray(left) ? left.length : 0;
  }
  await finishSweepRun(env, runId, {
    startedAt,
    candidates: rows.length,
    filed: result.classified,
    general: result.general,
    failed: result.failed,
    remaining: result.remaining,
    stoppedReason,
  });
  return result;
}

/**
 * The row a single-quiz classification needs, scoped to its creator so a caller
 * can only ask about their own quiz. Returns null when it is not theirs.
 */
export async function loadQuizForClassification(
  env: Env,
  quizId: string,
  creatorId: string,
): Promise<(CandidateRow & { category?: string | null; category_source?: string | null }) | null> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY) return null;
  const response = await rest(
    env,
    `quizzes?select=id,title,description,questions,category,category_source,classification_attempts&id=eq.${encodeURIComponent(quizId)}&creator_id=eq.${encodeURIComponent(creatorId)}&limit=1`,
  );
  if (!response.ok) return null;
  const rows = (await response.json()) as Array<CandidateRow & { category?: string | null; category_source?: string | null }>;
  return rows[0] ?? null;
}

/**
 * Classify one quiz the caller just created, so its card shows a real subject
 * immediately instead of waiting for the next sweep. The sweep still runs: this
 * is the fast path, not the guarantee.
 */
export async function classifyQuizById(
  env: Env,
  row: CandidateRow & { category?: string | null; category_source?: string | null },
): Promise<{ status: 'classified' | 'general' | 'skipped' | 'failed'; category?: string; tags?: string[] }> {
  if (row.category_source) return { status: 'skipped' };
  const attempts = Number(row.classification_attempts ?? 0) + 1;
  try {
    const { category, tags, raw } = await classifyOne(env, row, { zaiDown: false, groqDown: false });
    if (!category) {
      await markAttempt(env, row.id, attempts, raw ? `no_confident_category:${raw}` : 'no_confident_category');
      return { status: 'general' };
    }
    await saveClassification(env, row.id, category, tags, attempts);
    return { status: 'classified', category, tags };
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    await markAttempt(env, row.id, attempts, message).catch(() => {});
    return { status: 'failed' };
  }
}
