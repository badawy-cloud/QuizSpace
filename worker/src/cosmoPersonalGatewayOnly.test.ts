import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const read = (path: string) => readFileSync(resolve(process.cwd(), path), 'utf8');

describe('Cosmo answers through the personal Muse gateway only', () => {
  it('the gateway worker never answers its own job with a provider model', () => {
    const gateway = read('worker/src/cosmoGateway.ts');
    expect(gateway).not.toContain('generateWithProviderChain');
    expect(gateway).toContain('only an\n      // injected test model may claim here');
  });

  it('tool turns gate reasoning behind the gateway and disclose external tools', () => {
    const turn = read('worker/src/cosmoToolTurn.ts');
    expect(turn).toContain('const personal = personalMuseFileMode(env);');
    expect(turn).toContain('COSMO_IMAGE_TOOL_DISCLOSURE_AR');
    expect(turn).toContain('SenseNova');
    expect(turn).toContain('COSMO_WEB_TOOL_DISCLOSURE_AR');
    expect(turn).toContain('COSMO_GATEWAY_UNAVAILABLE_AR');
    // The general provider loop is reachable only after the personal gate returns.
    expect(turn.indexOf('if (personal) {')).toBeLessThan(turn.indexOf('let result = await generateWithProviderChain'));
  });

  it('provider-backed helpers refuse in personal mode and web search fails closed', () => {
    const tools = read('worker/src/cosmoTools.ts');
    expect(tools).toContain("checkAiDailyCap(ctx.env, ctx.userId, 'web_search', { failClosed: true })");
    expect(tools).toContain('if (personalMuseFileMode(env)) return null;');
    expect(tools).toContain('if (personalMuseFileMode(env)) return { text: COSMO_PROMISE_FAILED_TEXT };');
  });

  it('the web client discloses the external tools under the composer', () => {
    const web = read('src/pages/AIChat.tsx');
    expect(web).toContain('توليد الصور (SenseNova) والبحث في الويب أدوات خارجية');
  });
});
