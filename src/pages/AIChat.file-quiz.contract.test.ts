import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/AIChat.tsx'), 'utf8');

describe('Cosmo quiz generation uses the generate-button pipeline', () => {
  it('runs the shared useQuizGenerator for files and topics', () => {
    expect(source).toContain("from '../hooks/useQuizGenerator'");
    expect(source).toContain("type: 'file_direct'");
    expect(source).toContain("type: 'topic'");
  });
  it('starts generation from the generate_quiz tool action, not from a redirect', () => {
    expect(source).toContain("a.type === 'generate_quiz'");
    expect(source).not.toContain('isQuizCreationRequest');
  });
});
