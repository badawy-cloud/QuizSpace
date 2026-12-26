import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

/**
 * A revived job whose source upload has been swept by the retention window cannot be finished. It used
 * to report "the task stopped before finishing", which is not what happened and gives the member nothing
 * to do. This pins the copy to that one case, so it cannot blur back into the generic failure.
 */
describe('an extraction job whose source file expired', () => {
  const lifecycle = readFileSync('worker/src/extraction/lifecycle.ts', 'utf8');

  it('recognises the missing-source failure and says the file expired', () => {
    expect(lifecycle).toContain('Source upload is no longer available');
    expect(lifecycle).toContain('مدة الاحتفاظ');
    expect(lifecycle).toContain('ارفع الملف تاني');
  });

  it('reads the window from the one constant, so the copy and the sweeper cannot drift', () => {
    expect(lifecycle).toContain('EXTRACTION_UPLOAD_RETENTION_DAYS');
    const storage = readFileSync('worker/src/extraction/storage.ts', 'utf8');
    expect(storage).toContain('EXTRACTION_UPLOAD_RETENTION_DAYS = 7');
    expect(storage).toContain('STALE_UPLOAD_MS = EXTRACTION_UPLOAD_RETENTION_DAYS * 24 * 60 * 60 * 1000');
  });

  it('leaves every other failure on the generic line', () => {
    const branch = lifecycle.slice(lifecycle.indexOf('const sourceExpired'), lifecycle.indexOf('cleanMessage(error)'));
    expect(branch).toContain('توقفت المهمة قبل اكتمال الاستخراج.');
  });
});
