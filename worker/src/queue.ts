import type { Env } from './platform';

export async function enqueueExtractionJob(env: Env, authHeader: string, jobId: string, taskId?: string): Promise<void> {
  if (!authHeader.startsWith('Bearer ')) throw new Error('Missing authenticated job token');
  // The message carries identifiers only. A user's bearer token in a queue message is a credential
  // written into another system's storage, and it is expired by the time a retry runs anyway.
  if (!env.SUPABASE_SERVICE_ROLE_KEY) {
    throw new Error('Extraction queue requires SUPABASE_SERVICE_ROLE_KEY');
  }
  await env.EXTRACTION_JOBS.send({
    jobId,
    ...(taskId ? { taskId } : {}),
  });
}

export async function scheduleExtractionJob(env: Env, authHeader: string, jobId: string, taskId?: string): Promise<boolean> {
  try {
    await enqueueExtractionJob(env, authHeader, jobId, taskId);
    return true;
  } catch (error) {
    // The job stays pending and its private source remains in Storage. A later
    // authenticated poll can submit it again after a transient queue failure.
    console.error('Unable to schedule extraction job; inline fallback will be attempted.', { jobId, error });
    return false;
  }
}
