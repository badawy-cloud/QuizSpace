import { readFileSync } from 'node:fs';
import { describe, expect, it, vi, beforeEach } from 'vitest';
import { PDFDocument } from 'pdf-lib';

// The vision path used to ask the model for quiz JSON while the prompt told it to return plain text, so
// no provider could ever satisfy both and a scanned PDF could not produce a quiz at all. These pin the
// shape that replaced it: the pages are transcribed, and the transcription goes through the text path.

const generate = vi.fn();
const extractFromText = vi.fn();

vi.mock('./providerChain', () => ({
  generateWithProviderChain: (...args: unknown[]) => generate(...args),
  callAiWithFallback: async (_env: unknown, messages: unknown, _models: unknown, options: { validateResponse?: (text: string) => void }) => {
    const reply = await generate();
    options.validateResponse?.(reply.text);
    return reply;
  },
}));

vi.mock('./documentExtraction', async importOriginal => {
  const actual = await importOriginal<typeof import('./documentExtraction')>();
  return { ...actual, extractQuestionsFromText: (...args: unknown[]) => extractFromText(...args) };
});

const { extractPdfVision } = await import('./extraction/aiPipeline');

async function onePagePdf(): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  doc.addPage();
  return new Uint8Array(await doc.save());
}

const job = {
  id: 'job-1',
  user_id: 'user-1',
  file_mime_type: 'application/pdf',
  source_file_name: 'scan.pdf',
  extraction_mode: 'literal',
  custom_instruction: null,
  requested_question_count: null,
} as any;

beforeEach(() => {
  generate.mockReset();
  extractFromText.mockReset();
});

describe('a scanned PDF is transcribed, then read as text', () => {
  it('accepts a plain-text transcription and hands it to the text path', async () => {
    const transcription = '1. Insulin is made by the:\nA) Liver B) Pancreas\nTick: B';
    generate.mockResolvedValue({ text: transcription, model: 'gemini/gemini-3.5-flash-lite', provider: 'gemini' });
    extractFromText.mockResolvedValue({
      title: 'Extracted Quiz',
      description: '',
      questions: [{ number: 1, text: 'Insulin is made by the:', type: 'mcq', options: ['Liver', 'Pancreas'], correctIndex: 1, correctAnswer: 'Pancreas', explanation: '' }],
      provider: 'inception/mercury-3',
      chunks: 1,
    });

    const result = await extractPdfVision(await onePagePdf(), job, {} as any, async () => undefined);

    // Plain text is a valid reply now; before, the JSON check refused it.
    expect(generate).toHaveBeenCalledTimes(1);
    expect(extractFromText).toHaveBeenCalledTimes(1);
    expect(extractFromText.mock.calls[0][0]).toBe(transcription);
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctAnswer).toBe('Pancreas');
    expect(result.provider).toContain('gemini');
    expect(result.provider).toContain('inception/mercury-3');
  });

  it('still refuses an empty transcription instead of extracting from nothing', async () => {
    generate.mockResolvedValue({ text: '   ', model: 'gemini/gemini-3.5-flash-lite', provider: 'gemini' });

    await expect(extractPdfVision(await onePagePdf(), job, {} as any, async () => undefined))
      .rejects.toThrow(/no text|valid questions/i);
    expect(extractFromText).not.toHaveBeenCalled();
  });
});

// A composing run reads the transcription through the composing path, which asks the model for the answers
// and checks them; sent through the literal path it came back with every correctIndex -1 and no answer text.
describe('a composing run over a transcription', () => {
  it('goes through the composing path, not the literal one', () => {
    const pipeline = readFileSync('worker/src/extraction/aiPipeline.ts', 'utf8');
    const branch = pipeline.slice(pipeline.indexOf('const extracted = job.extraction_mode'), pipeline.indexOf('const finalQuestions = applyRequestedQuestionCount(extracted.questions'));
    expect(branch).toContain("job.extraction_mode === 'generate'");
    expect(branch).toContain('generateQuestionsFromText(transcription');
    expect(branch).toContain('extractQuestionsFromText(transcription');
  });
});
