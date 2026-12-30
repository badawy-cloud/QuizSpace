import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const worker = readFileSync(resolve(process.cwd(), 'public/_worker.js'), 'utf8');
const notFound = readFileSync(resolve(process.cwd(), 'public/404.html'), 'utf8');

describe('spa fallback contract', () => {
  it('serves the app shell when a document request resolves to no file', () => {
    expect(worker).toContain('function isDocumentRequest(');
    expect(worker).toContain('function looksLikeFile(');
    expect(worker).toContain(
      'if (asset.status === 404 && isDocumentRequest(request) && !looksLikeFile(path)) {',
    );
    expect(worker).toContain('return renderAppShell(request, env);');
  });

  it('keeps a missing asset a 404 instead of answering it with the app shell', () => {
    expect(worker).toContain('return /\\.[a-z0-9]+$/i.test(last);');
  });

  it('reloads the app at the root instead of dead-ending on the 404 page', () => {
    expect(notFound).toContain(
      "if (!/(^|\\.)github\\.io$/i.test(location.hostname) && (location.pathname !== '/' || location.search)) {",
    );
    expect(notFound).toContain("location.replace('https://www.quiz-space.live/#' + location.pathname + location.search + location.hash);");
  });

  it('keeps the old Pages host redirecting to the canonical host', () => {
    expect(notFound).toContain("var target = 'https://www.quiz-space.live' +");
    expect(notFound).toContain('location.replace(target + location.search + location.hash);');
  });
});
