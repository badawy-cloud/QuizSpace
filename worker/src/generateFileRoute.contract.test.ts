import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const routes = readFileSync(new URL('./routes/aiRoutes.ts', import.meta.url), 'utf8');
const client = readFileSync(new URL('../../src/services/aiWorkerClient.ts', import.meta.url), 'utf8');

describe('generate-from-file route unification', () => {
  it('serves legacy and stream paths from the direct agent stream only', () => {
    expect(routes).toContain("path === '/api/ai/generate-file/stream' || path === '/api/ai/generate-file'");
    expect(routes).not.toContain("if (path === '/api/ai/generate-file') {");
    // The removed legacy handler generated via providerText directly.
    expect(routes).not.toContain('Scanned-PDF quiz generation must use the per-page transcription route');
  });

  it('client helpers never call the legacy non-stream endpoint', () => {
    expect(client).not.toContain("workerRequest<GeneratedQuiz>('/api/ai/generate-file'");
    expect(client).toContain("getApiUrl('/api/ai/generate-file/stream')");
  });
});
