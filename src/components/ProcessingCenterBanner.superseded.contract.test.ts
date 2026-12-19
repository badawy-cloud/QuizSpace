import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const banner = readFileSync(resolve(process.cwd(), 'src/components/ProcessingCenterBanner.tsx'), 'utf8');
const workerLifecycle = readFileSync(resolve(process.cwd(), 'worker/src/extraction/lifecycle.ts'), 'utf8');

/**
 * What happened on a real upload: attempt 1 failed, attempt 2 on the same file produced 93 questions
 * 13 seconds later. The banner only ever received unfinished jobs, so it kept showing the failed
 * attempt with zero counts and the user believed the whole file had failed.
 */
describe('a failed extraction is not reported once a later attempt on the same file succeeded', () => {
  it('asks the worker for recently finished jobs too', () => {
    const listAt = workerLifecycle.indexOf('export async function listActiveExtractionJobs');
    const list = workerLifecycle.slice(listAt, listAt + 900);
    expect(list).toContain('status.eq.complete');
  });

  it('drops a failure superseded by a later completion of the same file', () => {
    expect(banner).toContain('supersededBySuccess');
    const checkAt = banner.indexOf('const supersededBySuccess');
    const check = banner.slice(checkAt, checkAt + 700);
    expect(check).toContain("['error', 'paused']");
    expect(check).toContain('completedAtByFile.get(file)');
    expect(banner).toContain('if (supersededBySuccess(job)) return false;');
  });

  it('still shows a failure that nothing superseded', () => {
    const checkAt = banner.indexOf('const supersededBySuccess');
    const check = banner.slice(checkAt, checkAt + 700);
    expect(check).toContain('completedAt > at');
  });
});
