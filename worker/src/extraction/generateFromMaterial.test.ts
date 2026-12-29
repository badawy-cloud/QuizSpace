import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { PDFDocument, StandardFonts } from 'pdf-lib';

// Generation from a file must read the material and write NEW questions. It
// must never require existing questions, and it must never be judged by the
// extraction gates (question-marker counts, the page pass, "no questions in
// the file"). These pin that separation with a mocked model.

const modelCall = vi.hoisted(() => vi.fn());

vi.mock('../providerChain', () => ({
  generateWithProviderChain: async (_env: unknown, messages: unknown, options?: { validateResponse?: (text: string) => void }) => {
    const reply = await modelCall(messages);
    options?.validateResponse?.(reply.text);
    return reply;
  },
}));

const { extractJobQuiz, generateQuestionsFromText } = await import('./aiPipeline');
const { cleanMessage, processExtractionJob } = await import('./lifecycle');
const { FileJobError } = await import('./fileJobErrors');

// Material only: prose about report writing, zero existing questions.
const MATERIAL = [
  'Report writing begins with a clear title that names the subject and the date of the observation.',
  'The introduction states the purpose of the report and the questions the work set out to answer.',
  'Materials and methods describe every sample, instrument and step so another reader can repeat the work.',
  'Results present the findings in order, using tables and figures for measurements that are hard to read as prose.',
  'The discussion interprets the results, compares them with earlier studies and explains any unexpected values.',
  'A conclusion summarises the main finding in a few sentences and states what should happen next.',
  'References list every source that was cited, in the order the sources first appear in the text.',
  'Good reports use short sentences, define abbreviations at first use and keep units consistent throughout.',
].join('\n');

function modelQuizForPrompt(messages: unknown): string {
  // A real model follows the exact type distribution in the prompt; the mock
  // must too, or quota validation rightly drops surplus-type rows.
  const prompt = JSON.stringify(messages);
  const dist = prompt.match(/mcq=(\d+), tf=(\d+), essay=(\d+)/);
  const [, mcq, tf, essay] = dist ? dist.map(Number) : [0, 2, 2, 1]; // fallback prompt: default all types, 5 = 2/2/1
  const questions: any[] = [];
  for (let i = 0; i < mcq; i += 1) questions.push({
    number: questions.length + 1, text: `Which statement about report writing is correct in part ${i + 1} of the material?`, type: 'mcq',
    options: ['The introduction states the purpose of the report', 'References are listed before the title', 'Results should hide unexpected values', 'Units may change from page to page'],
    correctIndex: 0, correctAnswer: 'The introduction states the purpose of the report',
    explanation: 'The material says the introduction states the purpose.',
  });
  for (let i = 0; i < tf; i += 1) questions.push({
    number: questions.length + 1, text: `The introduction of a report states its purpose clearly in section ${i + 1}.`, type: 'tf',
    options: ['True', 'False'], correctIndex: 0, correctAnswer: 'True',
    explanation: 'The material says the introduction states the purpose.',
  });
  for (let i = 0; i < essay; i += 1) questions.push({
    number: questions.length + 1, text: `Explain the role of report section ${i + 1} in the material?`, type: 'essay',
    options: [], correctIndex: -1, correctAnswer: 'It presents the findings and purpose in order.',
    explanation: 'The material describes each section and its role.',
  });
  return JSON.stringify({ title: 'Report Writing', description: 'Generated from the material.', questions });
}

function modelQuiz(count: number): string {
  return JSON.stringify({
    title: 'Report Writing',
    description: 'Generated from the material.',
    questions: Array.from({ length: count }, (_, index) => ({
      number: index + 1,
      text: `Which statement about report writing is correct in part ${index + 1} of the material?`,
      type: 'mcq',
      options: [
        'The introduction states the purpose of the report',
        'References are listed before the title',
        'Results should hide unexpected values',
        'Units may change from page to page',
      ],
      correctIndex: 0,
      correctAnswer: 'The introduction states the purpose of the report',
      explanation: 'The material says the introduction states the purpose.',
    })),
  });
}

const job = (overrides: Record<string, unknown> = {}) => ({
  id: 'job-generate-1',
  user_id: 'user-1',
  file_mime_type: 'text/plain',
  file_storage_path: 'user-1/jobs/material.txt',
  source_file_name: 'Report_Writing_Notes.txt',
  extraction_mode: 'generate',
  custom_instruction: null,
  requested_question_count: 5,
  status: 'pending',
  idempotency_key: 'attempt-key-generate-1',
  ...overrides,
}) as any;

beforeEach(() => { modelCall.mockReset(); });
afterEach(() => vi.unstubAllGlobals());

describe('generation from material with zero existing questions', () => {
  it('writes new questions from a material-only text file', async () => {
    modelCall.mockImplementation(async (messages: unknown) => ({ text: modelQuizForPrompt(messages), provider: 'mock', model: 'mock-model' }));

    const result = await extractJobQuiz(
      new TextEncoder().encode(MATERIAL),
      job(),
      {} as any,
      async () => undefined,
    );

    expect(result.questions).toHaveLength(5);
    expect(result.questions[0].correctAnswer).toBe('The introduction states the purpose of the report');
    // The model was asked to generate from the material, not to extract.
    const prompt = JSON.stringify(modelCall.mock.calls[0][0]);
    expect(prompt).toContain('Report writing begins with a clear title');
    expect(prompt).not.toContain('Extract EVERY question exactly as written');
  });

  it('completes a generate job over a question-bank PDF instead of emptying it', async () => {
    // A bank of existing questions is material in generate mode. The old path
    // judged the 5 generated questions against the bank's 60 markers, called
    // it a count mismatch, replaced them via the extraction page pass, and
    // completed the job with no questions at all.
    const pdf = await PDFDocument.create();
    const font = await pdf.embedFont(StandardFonts.Helvetica);
    let page = pdf.addPage([612, 792]);
    let y = 750;
    const line = (text: string) => {
      if (y < 50) { page = pdf.addPage([612, 792]); y = 750; }
      page.drawText(text, { x: 40, y, size: 10, font });
      y -= 16;
    };
    MATERIAL.split('\n').forEach(line);
    for (let n = 1; n <= 60; n += 1) {
      line(`${n}. Existing bank question number ${n} about report structure?`);
      line('A) Introduction B) Results C) References D) Title');
    }
    const bytes = new Uint8Array(await pdf.save());

    modelCall.mockImplementation(async (messages: unknown) => ({ text: modelQuizForPrompt(messages), provider: 'mock', model: 'mock-model' }));

    const patches: Array<Record<string, unknown>> = [];
    const row = job({
      file_mime_type: 'application/pdf',
      file_storage_path: 'user-1/jobs/Report_Writing_Question_Bank.pdf',
      source_file_name: 'Report_Writing_Question_Bank.pdf',
    });
    const gatewayStore = new Map<string, any>();
    vi.stubGlobal('fetch', async (url: string, init?: RequestInit) => {
      const method = init?.method ?? 'GET';
      if (url.includes('cosmo-gateway') || url.includes('/v1/messages') || url.includes('/v1/assistant/')) {
        const body = init?.body ? JSON.parse(String(init.body)) : {};
        if (url.endsWith('/v1/messages') && method === 'POST') {
          gatewayStore.set('gw-1', { ...body, status: 'pending', reply: null });
          return new Response(JSON.stringify({ id: 'gw-1', gateway_id: 'gw-1', request_id: body.request_id, uid: body.user_ref, read_token: 'r' }), { status: 201 });
        }
        if (url.endsWith('/v1/assistant/claim')) return new Response(JSON.stringify({ claim_token: 'c' }), { status: 200 });
        if (url.endsWith('/v1/assistant/reply')) { const m = gatewayStore.get('gw-1'); m.status = 'done'; m.reply = body.reply; return new Response('{}', { status: 200 }); }
        const m = gatewayStore.get('gw-1');
        return new Response(JSON.stringify({ request_id: m.request_id, uid: m.user_ref, status: m.status, reply: m.reply }), { status: 200 });
      }
      if (url.includes('/storage/v1/object/authenticated/')) {
        return new Response(bytes as BodyInit, { status: 200 });
      }
      if (method === 'PATCH' && url.includes('status=eq.pending')) {
        return new Response(JSON.stringify([row]), { status: 200 });
      }
      if (method === 'PATCH') {
        patches.push(JSON.parse(String(init?.body || '{}')));
        // Claimed-job updates ask for representation: a patched row comes
        // back, zero rows would mean the lease was lost.
        return new Response(JSON.stringify([row]), { status: 200 });
      }
      return new Response('[]', { status: 200 });
    });

    const env = {
      SUPABASE_URL: 'https://project.supabase.co',
      SUPABASE_ANON_KEY: 'anon-key',
      SUPABASE_SERVICE_ROLE_KEY: 'service-key',
      COSMO_CLIENT_TOKEN: 'client-token',
      COSMO_ASSISTANT_TOKEN: 'assistant-token',
    } as any;
    await processExtractionJob(env, 'Bearer service-key', row.id, async () => undefined);

    const final = patches.at(-1) || {};
    expect(final.status).toBe('complete');
    expect(Array.isArray(final.questions_json)).toBe(true);
    expect((final.questions_json as unknown[]).length).toBe(5);
    expect(String(final.progress_message)).not.toContain('مفيهوش أسئلة');
  });
});

describe('honest distinct generation errors', () => {
  it('an unreadable file says so, not "no questions in the file"', async () => {
    const error = await extractJobQuiz(
      new TextEncoder().encode('   \n  '),
      job(),
      {} as any,
      async () => undefined,
    ).catch((thrown: unknown) => thrown);

    expect(error).toBeInstanceOf(FileJobError);
    expect((error as InstanceType<typeof FileJobError>).kind).toBe('unreadable_file');
    const message = cleanMessage(error, 'generate');
    expect(message).toContain('مقدرناش نقرا محتوى الملف');
    expect(message).toContain('مفيش حاجة اتخصمت');
    expect(message).not.toContain('أسئلة واضحة');
    expect(modelCall).not.toHaveBeenCalled();
  });

  it('material too thin to write from is no_material, distinct from unreadable', async () => {
    const error = await generateQuestionsFromText(
      'Short note.',
      job(),
      {} as any,
      async () => undefined,
    ).catch((thrown: unknown) => thrown);

    expect(error).toBeInstanceOf(FileJobError);
    expect((error as InstanceType<typeof FileJobError>).kind).toBe('no_material');
    expect(cleanMessage(error, 'generate')).toContain('مفيهوش مادة');
  });

  it('a provider refusal is named as a refusal with no charge', async () => {
    modelCall.mockImplementation(async () => { throw new Error('Provider refused: content policy violation'); });
    const error = await generateQuestionsFromText(MATERIAL, job(), {} as any, async () => undefined)
      .catch((thrown: unknown) => thrown);
    expect(error).toBeInstanceOf(FileJobError);
    expect((error as InstanceType<typeof FileJobError>).kind).toBe('provider_refusal');
    const message = cleanMessage(error, 'generate');
    expect(message).toContain('رفضت');
    expect(message).toContain('مفيش حاجة اتخصمت');
    expect(message).not.toContain('أسئلة واضحة');
  });

  it('cleanMessage keeps the extraction sentence for the extraction door only', () => {
    const raw = new Error('The document did not contain any valid questions.');
    expect(cleanMessage(raw, 'literal')).toBe('لم يتم العثور على أسئلة واضحة في الملف المرفوع.');
    expect(cleanMessage(raw, 'generate')).not.toContain('أسئلة واضحة');
    expect(cleanMessage(raw, 'generate')).toContain('مفيش حاجة اتخصمت');
  });
});
