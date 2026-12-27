import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import { generateWithProviderChain, resetProviderHealth } from './providerChain';
import { resetProviderHealthCache } from './services/providerHealthClient';

// The extraction pipeline hands a document to the chain as a `file` part with a base64 data URL. Gemini
// was the only provider that translated anything, and it translated images only, so a document part was
// dropped without a word: the model got the prompt and no document. These pin the translation and the
// loud failure that replaces the silent drop.

const pdfDataUrl = 'data:application/pdf;base64,JVBERi0xLjQK';

function geminiOnlyEnv(): Env {
  return {
    SUPABASE_URL: 'https://test-project.supabase.co',
    SUPABASE_ANON_KEY: 'anon',
    ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
    GEMINI_API_KEY: 'gem',
  } as unknown as Env;
}

function stubGemini(bodies: any[]) {
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    if (url.includes('generativelanguage')) {
      bodies.push(JSON.parse(String(init?.body || '{}')));
      return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: '{"ok":true}' }] } }] }), { status: 200 });
    }
    return new Response('{}', { status: 200 });
  }));
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
}

beforeEach(() => {
  resetProviderHealth();
  resetProviderHealthCache();
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('a document part reaches the provider', () => {
  it('sends a file part as inline_data with its own mime type and payload', async () => {
    const bodies: any[] = [];
    stubGemini(bodies);

    await generateWithProviderChain(geminiOnlyEnv(), [{
      role: 'user',
      content: [
        { type: 'text', text: 'read these pages' },
        { type: 'file', file: { filename: 'pages-1.pdf', file_data: pdfDataUrl } },
      ],
    }], {});

    expect(bodies).toHaveLength(1);
    const parts = bodies[0].contents[0].parts;
    expect(parts).toContainEqual({ inline_data: { mime_type: 'application/pdf', data: 'JVBERi0xLjQK' } });
  });

  it('keeps an image part working the way it did', async () => {
    const bodies: any[] = [];
    stubGemini(bodies);

    await generateWithProviderChain(geminiOnlyEnv(), [{
      role: 'user',
      content: [
        { type: 'text', text: 'read this page' },
        { type: 'image_url', image_url: { url: 'data:image/png;base64,AAAA' } },
      ],
    }], {});

    expect(bodies[0].contents[0].parts).toContainEqual({ inline_data: { mime_type: 'image/png', data: 'AAAA' } });
  });

  it('fails loudly when a document part carries no base64 data URL', async () => {
    const bodies: any[] = [];
    stubGemini(bodies);

    await expect(generateWithProviderChain(geminiOnlyEnv(), [{
      role: 'user',
      content: [
        { type: 'text', text: 'read these pages' },
        { type: 'file', file: { filename: 'pages-1.pdf', file_data: 'https://example.test/pages-1.pdf' } },
      ],
    }], {})).rejects.toThrow(/without a base64 data URL/);

    // Nothing was sent at all: a prompt with the document stripped out is the silent drop this replaces.
    expect(bodies).toHaveLength(0);
  });
});
