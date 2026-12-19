import { afterEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import { buildCosmoUserContent } from './routes/aiRoutes';

// A one-pixel PNG. What matters here is the shape of the request, not the pixels.
const IMAGE_BASE64 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/9pAAAAAASUVORK5CYII=';
const OCR_TEXT = 'اختبار الأحياء - الفصل الثالث\nالسؤال 4 من 10\nأي مما يلي يمثل وحدة بناء الجسم؟';

const envBase = {
  INCEPTION_API_KEY: 'test-inception-key',
  XKIRO_API_KEY: 'test-xkiro-key',
  SUPABASE_URL: 'https://test-project.supabase.co',
  SUPABASE_ANON_KEY: 'test-supabase-key',
  ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
  EXTRACTION_JOBS: { send: vi.fn(async () => undefined) },
} satisfies Partial<Env>;

type FetchCall = { url: string; init: RequestInit };

function stubProviderFetch(responder: (url: string, init: RequestInit) => Response) {
  const calls: FetchCall[] = [];
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
    calls.push({ url: String(input), init });
    return responder(String(input), init);
  }));
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
  return calls;
}

const jsonResponse = (payload: unknown, status = 200) =>
  new Response(JSON.stringify(payload), { status, headers: { 'Content-Type': 'application/json' } });

const requestBody = (call: FetchCall) => JSON.parse(String(call.init.body));

const messageText = (body: any): string =>
  (body.messages || [])
    .map((message: any) => (Array.isArray(message.content)
      ? message.content.map((part: any) => (typeof part?.text === 'string' ? part.text : '')).join('\n')
      : String(message.content || '')))
    .join('\n');

const carriesImage = (body: any): boolean =>
  JSON.stringify(body).includes(`data:image/png;base64,${IMAGE_BASE64}`);

async function screenshotContent() {
  const body = {
    prompt: 'إيه اللي في الصورة دي؟ اوصفها',
    attachment: { data: IMAGE_BASE64, mimeType: 'image/png', name: 'screenshot.png', kind: 'image' },
    ocrText: OCR_TEXT,
  };
  return buildCosmoUserContent(body, { ...envBase } as Env, []);
}

describe('Cosmo phone-app request shape', () => {
  it('reads a picture sent in the plural attachments array with no ocrText', async () => {
    const calls = stubProviderFetch((url) => {
      if (!url.includes('api.xkiro.com')) throw new Error(`Unexpected provider request: ${url}`);
      return jsonResponse({ choices: [{ message: { content: 'الصورة فيها سبورة بيضاء مكتوب عليها معادلة، وتحتها ثلاثة اختيارات.' } }] });
    });

    // Exactly the shape the Flutter app sends: an attachments array, no singular attachment, no ocrText.
    const content = String(await buildCosmoUserContent({
      prompt: 'إيه اللي في الصورة دي؟ اوصفها',
      attachments: [{ data: IMAGE_BASE64, mimeType: 'image/png', name: 'IMG_20261212_2206.png', kind: 'image' }],
    }, { ...envBase } as Env, []));

    const visionCall = calls.find((call) => carriesImage(requestBody(call)));
    expect(visionCall, 'the app picture must reach a vision-capable provider').toBeTruthy();
    expect(content).toContain('سبورة بيضاء');
  });

  it('reads a document sent in the plural array the same way it reads the singular key', async () => {
    const content = String(await buildCosmoUserContent({
      prompt: 'لخص الملف',
      attachments: [{ data: 'aGVsbG8gd29ybGQ=', mimeType: 'text/plain', name: 'notes.txt' }],
    }, { ...envBase } as Env, []));
    expect(content).toContain('hello world');
  });
});

afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe('Cosmo screenshot with OCR text still reaches the vision model', () => {
  it('reads the picture and hands the model the vision description plus the OCR text', async () => {
    const calls = stubProviderFetch((url, init) => {
      if (!url.includes('api.xkiro.com')) throw new Error(`Unexpected provider request: ${url}`);
      const body = JSON.parse(String(init.body));
      // The request that carries the picture is the vision reading; the one that does not is the chat answer.
      if (JSON.stringify(body).includes(`data:image/png;base64,${IMAGE_BASE64}`)) {
        return jsonResponse({ choices: [{ message: { content: 'لقطة شاشة لاختبار: عنوان وسؤال وأربعة خيارات، والإجابة المحددة ب. الخلية.' } }] });
      }
      return jsonResponse({ choices: [{ message: { content: 'الإجابة الصحيحة هي ب. الخلية.' } }] });
    });

    const content = String(await screenshotContent());
    expect(content).toContain('الإجابة المحددة ب. الخلية');

    const visionCall = calls.find((call) => carriesImage(requestBody(call)));
    expect(visionCall, 'the picture must be sent to a vision-capable provider').toBeTruthy();

    // Both readings reach the model: the picture's own description, and the transcription the user watched.
    expect(content).toContain('الإجابة المحددة ب. الخلية');
    expect(content).toContain(OCR_TEXT.split('\n')[0]);
  });

  it('still answers from the transcription when the vision reading fails', async () => {
    let seen = 0;
    const calls = stubProviderFetch((url) => {
      if (!url.includes('api.xkiro.com')) throw new Error(`Unexpected provider request: ${url}`);
      seen += 1;
      if (seen === 1) return jsonResponse({ error: 'vision model down' }, 503);
      return jsonResponse({ choices: [{ message: { content: 'السؤال الرابع عن وحدة بناء الجسم.' } }] });
    });

    const content = String(await screenshotContent());
    expect(content).toContain(OCR_TEXT.split('\n')[0]);
    // The transcription is what the model gets when the picture cannot be read; the request never fails on it.
    expect(content).toContain(OCR_TEXT.split('\n')[0]);
    expect(calls.length).toBeGreaterThan(0);
  });
});
