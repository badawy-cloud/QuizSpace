import type { ExtractionJobRow } from './types';

export interface RateLimitBinding {
  limit(options: { key: string }): Promise<{ success: boolean }>;
}

export interface Env {
  /** Primary text-generation provider. */
  INCEPTION_API_KEY?: string;
  /**
   * xKiro keys. The pool is every key this deployment has: `XKIRO_API_KEY_1`..`XKIRO_API_KEY_24` (one key per
   * secret), then `XKIRO_API_KEYS` (one comma- or newline-separated list), then this original single key. One key
   * here and nothing else is a pool of one and behaves exactly as it did before the pool existed.
   */
  XKIRO_API_KEY?: string;
  XKIRO_API_KEYS?: string;
  /** Free fallback chain (see providerChain.ts). Both are optional: without them the chain is exactly what it was. */
  GROQ_API_KEY?: string;
  ZAI_API_KEY?: string;
  /** Temporary admin provider-eval route (worker/src/routes/adminProviderEvalRoute.ts); not in the serving chain. */
  MISTRAL_API_KEY?: string;
  CEREBRAS_API_KEY?: string;
  /** Munsit Arabic TTS key (owner-funded credits); lessons fall back to the browser voice without it. */
  MUNSIT_API_KEY?: string;
  SPEECHIFY_API_KEY?: string;
  WHISPER_API_KEY?: string;
  WHISPER_STT_URL?: string;
  WHISPER_STT_MODEL?: string;
  /** Server-only web search key; never expose this to the React bundle. */
  TAVILY_API_KEY?: string;
  SUPABASE_URL: string;
  SUPABASE_ANON_KEY: string;
  /** Optional server-only key used only by queue consumers; never sent to clients. */
  SUPABASE_SERVICE_ROLE_KEY?: string;
  /** Comma-separated user ids that skip the daily AI caps. Configuration, never source: the ids live
   *  in the Worker's vars/secrets, so no account id is committed and every other account is untouched. */
  AI_CAP_BYPASS_USER_IDS?: string;
  RESEND_API_KEY?: string;
  /** Where member feedback is emailed. Defaults to the support address the site publishes. */
  FEEDBACK_INBOX?: string;
  /** Shared with the account-security Edge Function; enables the daily
   * scheduled-account-deletion sweep. Same value in both places. */
  ACCOUNT_SECURITY_CRON_SECRET?: string;
  /** '1' sends offer emails to every opted-in user. Anything else limits them to OFFER_EMAIL_TEST_UIDS. */
  OFFER_EMAIL_BROADCAST?: string;
  /** Comma-separated user ids that receive offer emails while broadcast is off. */
  OFFER_EMAIL_TEST_UIDS?: string;
  /** Signs unsubscribe links. Optional: when it is absent the legacy service-role derivation is used,
   *  so links already sent keep working. Setting it lets the signing key be rotated on its own. */
  UNSUBSCRIBE_SECRET?: string;
  /** Google AI Studio key for the Gemini flash models (vision reader for Arabic and visual PDFs). */
  GEMINI_API_KEY?: string;
  /**
   * NVIDIA NIM key(s). Free for development and evaluation, about 40 requests a minute with no daily cap, so it is
   * the fallback behind Gemini Flash-Lite for vision and part of the text chain. `NVIDIA_NIM_API_KEY_1..24` or
   * `NVIDIA_NIM_API_KEYS` also work: the pool is read the same way as every other provider's.
   */
  NVIDIA_NIM_API_KEY?: string;
  /** '0' switches off the independent answer audit that runs after question generation. */
  EXTRACTION_ANSWER_AUDIT?: string;
  /** '1' mounts the temporary provider-evaluation admin route. Off by default. */
  ENABLE_PROVIDER_EVAL?: string;
  /** '1' routes plain Cosmo text turns through Youssef's assistant gateway, with model fallback. */
  COSMO_GATEWAY_ENABLED?: string;
  COSMO_GATEWAY_URL?: string;
  /** This worker's own origin, where the file door lives. */
  WORKER_ORIGIN?: string;
  /** Service binding to the gateway worker: a plain fetch to its workers.dev host is refused (1042). */
  COSMO_GATEWAY?: { fetch: (input: RequestInfo | URL, init?: RequestInit) => Promise<Response> };
  COSMO_GATEWAY_WAIT_MS?: string;
  /** Key for the member reference sent to the Cosmo gateway: stable per member, not reversible. */
  COSMO_USERREF_SECRET?: string;
  COSMO_CLIENT_TOKEN?: string;
  COSMO_ASSISTANT_TOKEN?: string;
  /** '1': owner's personal Muse claims gateway jobs and does the work
   * itself; this worker queues + polls only, no provider-model converter. */
  PERSONAL_MUSE_GATEWAY_MODE?: string;
  /** Isolated agent pool bound (extraction/generation/Cosmo). Default 4, clamped 1..16. */
  AGENT_POOL_CONCURRENCY?: string;
  /** How many agent jobs may queue when every pool slot is busy. Default 64. */
  AGENT_POOL_MAX_QUEUE?: string;
  EXTRACTION_NORMALIZE?: string;
  /** Cap of offer emails per cron run (daily Resend quota guard). Default 80. */
  OFFER_EMAIL_MAX_PER_RUN?: string;
  ALLOWED_ORIGIN: string;
  /** Optional Cloudflare Rate Limiting bindings. When absent, the per-isolate in-memory limiter is used. */
  RL_IP?: RateLimitBinding;
  RL_AI_GUEST?: RateLimitBinding;
  RL_AI_AUTH?: RateLimitBinding;
  RL_EXPENSIVE_GUEST?: RateLimitBinding;
  RL_EXPENSIVE_AUTH?: RateLimitBinding;
  EXTRACTION_JOBS: {
    send(message: ExtractionQueueMessage): Promise<void>;
  };
  /** Cloudflare Workers AI binding: image generation, and the OCR fallback when the main reader fails. */
  AI?: { run(model: string, input: unknown): Promise<any> };
  /** Shared provider health (Durable Object). Without the binding the chain falls back to its isolate cooldown. */
  PROVIDER_HEALTH?: {
    idFromName(name: string): unknown;
    get(id: unknown): { fetch(input: string | Request, init?: RequestInit): Promise<Response> };
  };
}

export interface WorkerExecutionContext {
  waitUntil(promise: Promise<unknown>): void;
}

export interface ExtractionQueueMessage {
  jobId: string;
  /** Legacy queue messages may carry a user token; new messages rely on the server key. */
  authHeader?: string;
  chunkId?: string;
  taskId?: string;
}

export function supabaseBaseUrl(env: Env): string {
  return env.SUPABASE_URL.replace(/\/$/, '');
}

export function publicExtractionJob(job: ExtractionJobRow) {
  const questions = Array.isArray(job.questions_json) ? job.questions_json : [];
  const reviewRequiredQuestions = questions.filter((question: any) => question && typeof question === 'object' && Number(question.correctIndex) < 0).length;
  return {
    id: job.id,
    status: job.status,
    progressPercentage: job.progress_percentage,
    processedChunks: job.processed_chunks,
    totalChunks: job.total_chunks,
    progressMessage: job.progress_message,
    // What the member should know about how the file was read, in their own words. An empty list means
    // there was nothing to say, so a client never has to tell "no warnings" from "no column".
    warnings: Array.isArray(job.warnings) ? job.warnings : [],
    sourceFileName: job.source_file_name,
    extractionMode: job.extraction_mode,
    requestedQuestionCount: job.requested_question_count ?? null,
    extractedQuestions: questions.length,
    completedQuestions: job.status === 'complete' ? questions.length : 0,
    reviewRequiredQuestions,
    estimatedSecondsRemaining: null,
    quiz: job.status === 'complete' && Array.isArray(job.questions_json)
      ? {
          title: job.quiz_title || 'اختبار مستخرج',
          description: job.quiz_description || '',
          questions: job.questions_json,
        }
      : null,
    errorMessage: job.status === 'error' ? job.error_message : null,
    createdAt: job.created_at,
    updatedAt: job.updated_at,
  };
}
