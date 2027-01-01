import { describe, expect, it } from 'vitest';
import { isFetchableLink, linksIn, MAX_REHOSTED_LINKS, rehostLinks, typeForLink } from './deferredLinks';
import type { Env } from './platform';

const env = { SUPABASE_URL: 'https://project.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'service-key' } as unknown as Env;
const origin = 'https://quiz-space-ai.example.workers.dev';

describe('links in an explanation', () => {
  it('finds links once each and trims trailing punctuation', () => {
    expect(linksIn('اسمع هنا https://a.example/x.mp3. وكمان https://a.example/x.mp3')).toEqual(['https://a.example/x.mp3']);
    expect(linksIn('مفيش لينكات')).toEqual([]);
  });

  it('takes the type from the name when the header is generic', () => {
    expect(typeForLink('https://a.example/x.mp3', 'application/octet-stream')).toBe('audio/mpeg');
    expect(typeForLink('https://a.example/y.pdf', null)).toBe('application/pdf');
    expect(typeForLink('https://a.example/z.bin', 'application/octet-stream')).toBe('');
  });

  it('leaves a link that is already ours untouched', async () => {
    const result = await rehostLinks(env, 'user-1', `هنا ${origin}/api/ai/file/x`, origin, {
      fetchFn: (async () => { throw new Error('should not fetch'); }) as unknown as typeof fetch,
    });
    expect(result.moved).toBe(0);
    expect(result.text).toContain(origin);
  });

  it('never re-hosts an HTML page under our origin', () => {
    expect(typeForLink('https://a.example/page', 'text/html; charset=utf-8')).toBe('');
    expect(typeForLink('https://a.example/x.mp3', 'text/html')).toBe('');
    expect(typeForLink('https://a.example/x.mp3', 'audio/mpeg')).toBe('audio/mpeg');
    expect(typeForLink('https://a.example/x.pdf', 'application/pdf')).toBe('application/pdf');
  });

  it('refuses loopback and private hosts', () => {
    expect(isFetchableLink('http://127.0.0.1/x.mp3')).toBe(false);
    expect(isFetchableLink('http://192.168.1.5/x.mp3')).toBe(false);
    expect(isFetchableLink('http://172.16.0.9/x.mp3')).toBe(false);
    expect(isFetchableLink('https://localhost/x.mp3')).toBe(false);
    expect(isFetchableLink('https://cdn.example.com/x.mp3')).toBe(true);
  });

  it('bounds how many links one reply can make the worker fetch', async () => {
    let fetches = 0;
    const many = Array.from({ length: MAX_REHOSTED_LINKS + 4 }, (_, i) => `https://elsewhere.example/${i}.mp3`).join(' ');
    const result = await rehostLinks(env, 'user-1', many, origin, {
      fetchFn: (async () => { fetches += 1; return new Response('nope', { status: 500 }); }) as unknown as typeof fetch,
    });
    expect(fetches).toBe(MAX_REHOSTED_LINKS);
    expect(result.kept).toBe(MAX_REHOSTED_LINKS + 4);
  });

  it('keeps the words when the file cannot be fetched', async () => {
    const result = await rehostLinks(env, 'user-1', 'الملف https://elsewhere.example/a.mp3', origin, {
      fetchFn: (async () => new Response('nope', { status: 500 })) as unknown as typeof fetch,
    });
    expect(result.kept).toBe(1);
    expect(result.text).toContain('https://elsewhere.example/a.mp3');
  });
});
