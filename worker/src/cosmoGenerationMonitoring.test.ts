import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const workerSource = readFileSync(resolve(process.cwd(), 'worker/src/index.ts'), 'utf8');
const authSource = readFileSync(resolve(process.cwd(), 'worker/src/auth.ts'), 'utf8');
const cosmoRoutesSource = readFileSync(resolve(process.cwd(), 'worker/src/cosmoRoutes.ts'), 'utf8');
const providerChainSource = readFileSync(resolve(process.cwd(), 'worker/src/providerChain.ts'), 'utf8');
const routeSources = [workerSource, authSource, cosmoRoutesSource].join('\n');

describe('Cosmo generation recovery contract', () => {
  it('uses Mercury 3 as the only text provider', () => {
    expect(providerChainSource).toContain("export const INCEPTION_MODEL = 'mercury-3'");
            expect(providerChainSource).toContain("[callInception, 'inception', INCEPTION_MODEL]");
  });

  it('uses Xkiro as the only vision provider', () => {
        expect(providerChainSource).toContain("export const XKIRO_VISION_MODEL = 'cohere/command-a-plus'");
    expect(providerChainSource).toContain("[callXkiro, 'xkiro', XKIRO_VISION_MODEL]");
    expect(providerChainSource).toContain('api.xkiro.com/v1/chat/completions');
  });

  it('batches Cosmo quiz generation within provider output limits', () => {
    expect(workerSource).toContain("if (provider !== 'inception'");
    expect(workerSource).toContain('const initialBatchSize = Math.min(body.amount, 25);');
    expect(workerSource).toContain('const reasoning_effort = await getAccountReasoningEffort(request, env, userId);');
    expect(workerSource).toContain('providerText(provider, quizPrompt(body.topic, initialBatchSize, baseQuestions), env, { reasoning_effort });');
    expect(workerSource).toContain('Math.min(missing, 25)');
  });

  it('normalizes wrapped provider content and extracts balanced JSON safely', () => {
    expect(workerSource).toContain('function providerContentToText(value: unknown): string');
    expect(workerSource).toContain("for (const key of ['text', 'content', 'output', 'result', 'data', 'response'])");
    expect(workerSource).toContain('function balancedJsonCandidates(value: string): string[]');
    expect(workerSource).toContain("for (const key of ['result', 'data', 'text', 'content', 'output', 'response', 'body'])");
    expect(workerSource).toContain('providerContentToText(record[key])');
  });

  it('validates answer review before accepting a provider response and falling back', () => {
    expect(workerSource).toContain('const ANSWER_REVIEW_MODEL_TIMEOUT_MS = 30_000');
    expect(workerSource).toContain('validateResponse: (text, _provider, model) =>');
    expect(workerSource).toContain('validateAnswerReviewResponse(text, expectedAnswerCount, model');
    expect(workerSource).toContain('export async function callAiWithParallelAnswerReviewFallback(');
    expect(providerChainSource).toContain('options.validateResponse?.(text, provider, model)');
    expect(workerSource).toContain('Answer-review contract recovery activated');
  });

  it('limits the provider chain to configured supported endpoints', () => {
    expect(providerChainSource).toContain('api.inceptionlabs.ai/v1/chat/completions');
    expect(providerChainSource).toContain('api.xkiro.com/v1/chat/completions');
    expect(providerChainSource).not.toContain('openrouter.ai');
    expect(providerChainSource).not.toContain('api.deepseek.com');
    expect(workerSource).not.toContain("provider: 'deepseek'");
    expect(workerSource).not.toContain("provider: 'direct'");
  });

  it('records safe generation failures so Super Admin monitoring can diagnose them', () => {
    expect(workerSource).toContain("aiOperation = 'generation'");
    expect(workerSource).toContain("status: 'error'");
    expect(workerSource).toContain('const described = describeAiFailure(error)');
    expect(workerSource).toContain("error_message: aiOperation === 'answer_review' ? safeAiErrorCategory(error) : described");
    expect(workerSource).toContain('error_category: safeAiErrorCategory(error)');
    expect(workerSource).toContain('Quiz generation providers are temporarily unavailable. Please retry shortly.');
  });

  it('does not silently ignore a rejected Supabase telemetry insert', () => {
    expect(workerSource).toContain("console.error('AI performance logging rejected', response.status, details)");
  });

  it('enforces paid entitlement on question explanations before calling the AI provider', () => {
    expect(routeSources).toContain('export async function hasPaidCosmoAccess');
    expect(workerSource).toContain("if (userId === 'guest' || userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, headers);");
    expect(workerSource).toContain("if (!(await hasPaidCosmoAccess(request, env, userId))) return json({ error: 'Cosmo explanations require an active paid plan.' }, 403, headers);");
    expect(routeSources).toContain('&limit=1');
    expect(routeSources).toContain('isEffectivePaidMembership(profile)');
  });

  it('bounds explanation inputs before constructing the provider prompt', () => {
    expect(workerSource).toContain('body.questionText.length > 8_000');
    expect(workerSource).toContain('body.options.length > 20');
    expect(workerSource).toContain('body.correctAnswer.length > 2_000');
  });

  it('explains answers in the language of the question instead of forcing Arabic', () => {
    expect(workerSource).toContain('const languageSample = [body.questionText, ...body.options, body.correctAnswer].join');
    expect(workerSource).toContain('Write the explanation in English.');
    expect(workerSource).toContain('اكتب الشرح بلغة السؤال والخيارات');
    expect(workerSource).toContain('موضع الخطأ في أقرب مشتت');
  });

  it('honors explicit source-language selection when Arabic prompt instructions are present', () => {
    expect(workerSource).toContain('topic.match(/\\[COSMO_OUTPUT_LANGUAGE:\\s*(ar|en)\\]/i)');
    expect(workerSource).toContain("explicitLanguage === 'en'");
    expect(workerSource).toContain("explicitLanguage === 'ar'");
  });
});
