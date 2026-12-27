/**
 * A Cosmo quiz request that survives the browser.
 *
 * generate_quiz used to end at an action: the model validated its own arguments, the server returned
 * `{type:'generate_quiz', topic, amount, difficulty, mode}`, and the browser then ran the whole
 * generation. A tab closed in between left a "started" message and no quiz, a retry from another
 * device minted a new key and made a second one, and the turn never learned the outcome.
 *
 * When the client asks for the handoff (`quizJobHandoff: true`) the server creates the job itself: the
 * attachment goes to the private extraction bucket, a job row is created under the key
 * `cosmo-quiz:<conversationId>:<clientMessageId>`, and the action carries the job id. It is the same
 * job the create page uses, so the daily generation cap stays in the one place it is enforced, and it
 * runs on the queue instead of inside the request.
 *
 * Two rules, because this is new code on the money path:
 *   - It refuses rather than guesses. No attachment, no ids, no storage, no job. Every failure returns
 *     null and the caller falls back to the old action, which is exactly today's behaviour.
 *   - A job id is only returned once its file is really in the bucket. A jobId for a job whose file
 *     never arrived is a quiz that can never be made.
 */
import { checkAiDailyCap } from './aiDailyCaps';
import { createOrGetExtractionJob, processExtractionJob } from './extraction/lifecycle';
import { BUCKET, deleteSourceFile, encodeStoragePath } from './extraction/storage';
import type { CreateExtractionJobInput } from './extraction/types';
import type { Env } from './platform';
import { scheduleExtractionJob } from './queue';

export interface CosmoQuizAttachment {
  data: string;
  mimeType?: string;
  name?: string;
}

export interface CosmoQuizJobContext {
  env: Env;
  userId: string;
  /** The caller's Authorization header; the database work uses the worker's own credential. */
  authHeader: string;
  /** Present on the chat routes, so a queue failure can still run the job inline. */
  executionCtx?: { waitUntil(promise: Promise<unknown>): void };
}

export interface CosmoQuizJobInput {
  conversationId: string;
  clientMessageId: string;
  attachment: CosmoQuizAttachment | null;
  args: { topic: string; amount: number; difficulty: string; mode: 'generate' | 'extract' };
  customInstruction?: string;
}

/** The key the design fixed: one message, one job, whichever device asks for it. */
export function cosmoQuizIdempotencyKey(conversationId: string, clientMessageId: string): string | null {
  const conversation = String(conversationId || '').trim();
  const message = String(clientMessageId || '').trim();
  if (!conversation || !message) return null;
  const plain = `cosmo-quiz:${conversation}:${message}`;
  // The column allows 16 to 128 characters. Ids are normally short enough to read as they are, and a
  // pair that is not is hashed rather than truncated: two long ids must not collide on one job.
  if (plain.length >= 16 && plain.length <= 128) return plain;
  const digest = plain.split('').reduce((hash, char) => ((hash * 31 + char.charCodeAt(0)) >>> 0), 7);
  const hashed = `cosmo-quiz:${conversation.slice(0, 40)}:${message.slice(0, 40)}:${digest.toString(36)}`;
  return hashed.slice(0, 128);
}

/** The prompt the pipeline runs with: the person's own topic and the shape they asked for. */
export function cosmoQuizInstruction(input: CosmoQuizJobInput): string {
  const lines = [
    `طلب المستخدم: ${input.args.topic}`,
    `المستوى: ${input.args.difficulty}`,
    input.args.amount > 0
      ? `أنشئ ${input.args.amount} سؤالًا بالضبط.`
      : 'اختر عدد الأسئلة من اتساع المصدر وغطِّ كل فكرة مهمة.',
    'اعتمد على المصدر فقط ولا تخترع حقائق أو إجابات، واكتب كل شيء بلغة المصدر الغالبة.',
  ];
  return lines.join('\n').slice(0, 2000);
}

function serviceKey(env: Env): string | null {
  if (!env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  return env.SUPABASE_SERVICE_ROLE_KEY || null;
}

/**
 * Put the attachment in the private bucket the extraction jobs read from, at the same path shape the
 * client uses (`<uid>/<uuid>/<name>`). Returns the storage path, or null when the bytes did not land.
 */
export async function uploadSourceFile(env: Env, userId: string, attachment: CosmoQuizAttachment): Promise<string | null> {
  const key = serviceKey(env);
  if (!key) return null;
  let bytes: Uint8Array;
  try {
    bytes = Uint8Array.from(atob(attachment.data), char => char.charCodeAt(0));
  } catch {
    return null;
  }
  if (!bytes.byteLength) return null;
  const body = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
  const safeName = String(attachment.name || 'attachment').replace(/[^\w.\-]+/g, '_').slice(-80) || 'attachment';
  const path = `${userId}/${crypto.randomUUID()}/${safeName}`;
  try {
    const response = await fetch(
      `${env.SUPABASE_URL.replace(/\/$/, '')}/storage/v1/object/${BUCKET}/${encodeStoragePath(path)}`,
      {
        method: 'POST',
        headers: {
          apikey: key,
          Authorization: `Bearer ${key}`,
          'Content-Type': attachment.mimeType || 'application/octet-stream',
          'x-upsert': 'false',
        },
        body,
      },
    );
    if (!response.ok) {
      const detail = await response.text().catch(() => '');
      console.warn('Cosmo quiz handoff upload was refused', { status: response.status, detail: detail.slice(0, 300) });
      return null;
    }
    return path;
  } catch (error) {
    console.warn('Cosmo quiz handoff upload threw', error);
    return null;
  }
}

/** Run the job in this invocation when the queue refused, so a closed tab still gets its quiz. */
function startInline(ctx: CosmoQuizJobContext, authHeader: string, jobId: string): void {
  const run = async () => {
    try {
      await processExtractionJob(ctx.env, authHeader, jobId, async (parentJobId, chunkIds) => {
        await Promise.all(chunkIds.map(chunkId => ctx.env.EXTRACTION_JOBS.send({ jobId: parentJobId, chunkId })));
      });
    } catch (error) {
      // The row stays pending and the sweep picks it up; nothing is lost.
      console.error('Cosmo quiz handoff inline start failed; the sweep remains', { jobId, error });
    }
  };
  if (ctx.executionCtx) ctx.executionCtx.waitUntil(run());
  else void run();
}

/**
 * Create the job for one Cosmo quiz request, or return null so the caller keeps today's action.
 * Nothing here throws: a handoff that cannot be made is not an error a member should see.
 */
export async function createCosmoQuizJob(
  ctx: CosmoQuizJobContext,
  input: CosmoQuizJobInput,
): Promise<{ jobId: string } | null> {
  const { env, userId } = ctx;
  if (!userId || userId === 'guest' || userId === 'placeholder-user') return null;
  if (!serviceKey(env)) return null;
  if (!input.attachment || !input.attachment.data) return null;
  const idempotencyKey = cosmoQuizIdempotencyKey(input.conversationId, input.clientMessageId);
  if (!idempotencyKey) return null;

  // The cap stays where it is enforced for every other job: before the job exists, refusing closed.
  // A refusal here is not a handoff failure to report - the client path surfaces the cap in the
  // member's own words, so the old action is the right fallback.
  const quota = await checkAiDailyCap(env, userId, 'generation', { failClosed: true });
  if (!quota.ok) return null;

  const storagePath = await uploadSourceFile(env, userId, input.attachment);
  if (!storagePath) return null;

  const authHeader = ctx.authHeader || '';
  const jobInput: CreateExtractionJobInput = {
    idempotencyKey,
    fileStoragePath: storagePath,
    mimeType: input.attachment.mimeType || 'application/octet-stream',
    sourceFileName: input.attachment.name,
    extractionMode: input.args.mode === 'extract' ? 'literal' : 'generate',
    customInstruction: input.customInstruction || cosmoQuizInstruction(input),
    requestedQuestionCount: input.args.amount > 0 ? input.args.amount : undefined,
  };

  try {
    const job = await createOrGetExtractionJob(env, authHeader, userId, jobInput);
    // A retry of the same message finds the job already there; the file this attempt uploaded is then a
    // duplicate, and leaving it would keep a copy of the member's document for nothing.
    if (job.file_storage_path && job.file_storage_path !== storagePath) {
      await deleteSourceFile(env, authHeader, storagePath).catch(() => {});
    }
    const scheduled = await scheduleExtractionJob(env, authHeader, job.id);
    if (!scheduled) startInline(ctx, authHeader, job.id);
    return { jobId: job.id };
  } catch (error) {
    console.warn('Cosmo quiz handoff could not create its job', error);
    await deleteSourceFile(env, authHeader, storagePath).catch(() => {});
    return null;
  }
}

/**
 * A one-hour link to the uploaded file, for the gateway to read it while the turn is in flight. The
 * deferred sweep deletes the object when the link dies.
 */
export async function signSourceFile(env: Env, path: string, expiresInSeconds = 3600): Promise<string> {
  const key = serviceKey(env);
  if (!key || !path) return '';
  try {
    const response = await fetch(
      `${env.SUPABASE_URL.replace(/\/$/, '')}/storage/v1/object/sign/${BUCKET}/${encodeStoragePath(path)}`,
      {
        method: 'POST',
        headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ expiresIn: expiresInSeconds }),
      },
    );
    if (!response.ok) return '';
    const body = (await response.json().catch(() => null)) as { signedURL?: string; signedUrl?: string } | null;
    const signed = String(body?.signedURL || body?.signedUrl || '');
    if (!signed) return '';
    return signed.startsWith('http')
      ? signed
      : `${env.SUPABASE_URL.replace(/\/$/, '')}/storage/v1${signed.startsWith('/') ? '' : '/'}${signed}`;
  } catch {
    return '';
  }
}
