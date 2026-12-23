import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('QuizCreator image fallback contract', () => {
  it('reads an uploaded image in the fallback instead of blaming it unread', () => {
    const branch = source.indexOf("uploadedFile.type.startsWith('image/') || /\\.(jpe?g|png|webp|gif|bmp)$/i");
    expect(branch).toBeGreaterThan(-1);
    const slice = source.slice(branch, branch + 4000);
    expect(slice).toContain('ocrAttachment({ name: uploadedFile.name');
    expect(slice).toContain('generateQuizFromTranscription({');
    expect(slice).toContain('fallbackResult = { title: composed.title, description: composed.description, quiz: composed };');
  });

  it('tells the member the service refused, never that their picture is unclear', () => {
    const branch = source.indexOf("uploadedFile.type.startsWith('image/') || /\\.(jpe?g|png|webp|gif|bmp)$/i");
    const slice = source.slice(branch, branch + 4000);
    expect(slice).toContain('if (outcomeIsRefusal(imageOcr))');
    expect(slice).toContain('throw new Error(OCR_REFUSAL_MESSAGE);');
    // The unclear-picture message is reachable only after a genuinely empty read.
    expect(slice.indexOf('if (!imageOcr.text.trim())')).toBeLessThan(slice.indexOf('لم نجد في هذه الصورة نصًا دراسيًا واضحًا'));
    expect(source.split('لم نجد في هذه الصورة نصًا دراسيًا واضحًا').length - 1).toBe(1);
  });
});
