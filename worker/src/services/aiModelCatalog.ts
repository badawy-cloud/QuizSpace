import type { Env } from '../platform';
import {
  GROQ_TEXT_MODEL,
  GROQ_VISION_MODEL,
  INCEPTION_MODEL,
  WORKERS_AI_TEXT_MODEL,
  WORKERS_AI_VISION_MODEL,
  SUBQ_VISION_MODEL,
  XKIRO_VISION_MODEL,
  CEREBRAS_VISION_MODEL,
  ZAI_TEXT_MODEL,
  ZAI_VISION_MODEL,
  GEMINI_VISION_MODEL,
  NIM_TEXT_FALLBACK_MODEL,
  NIM_TEXT_MODEL,
  NIM_VISION_MODEL,
} from '../providerChain';
import type { ModelInfo } from './aiModelTelemetry';
import { hasProviderKeys } from '../providerKeys';

/**
 * Every model the chain can reach, in the order the chain tries them, with the key that makes it reachable.
 * The ids come from providerChain so a model swap there shows up on the admin card without a second edit.
 */
export function buildModelCatalog(env: Env): ModelInfo[] {
  return [
    { provider: 'gemini', model: GEMINI_VISION_MODEL, label: 'Gemini · 2.5 flash (free tier)', tier: 'free', capabilities: ['vision', 'text'], configured: Boolean(env.GEMINI_API_KEY) },
    { provider: 'nim', model: NIM_VISION_MODEL, label: `NVIDIA NIM · ${NIM_VISION_MODEL} (free)`, tier: 'free', capabilities: ['vision'], configured: hasProviderKeys(env, 'nim') },
    { provider: 'xkiro', model: SUBQ_VISION_MODEL, label: 'xKiro · subq-savant-1.4 (free)', tier: 'free', capabilities: ['vision', 'text'], configured: hasProviderKeys(env, 'xkiro') },
    { provider: 'xkiro', model: XKIRO_VISION_MODEL, label: 'xKiro · cohere/command-a-plus (fallback)', tier: 'paid', capabilities: ['vision', 'text'], configured: hasProviderKeys(env, 'xkiro') },
    { provider: 'inception', model: INCEPTION_MODEL, label: 'Inception · mercury-3', tier: 'paid', capabilities: ['text'], configured: Boolean(env.INCEPTION_API_KEY) },
    { provider: 'nim', model: NIM_TEXT_MODEL, label: `NVIDIA NIM · ${NIM_TEXT_MODEL} (free)`, tier: 'free', capabilities: ['text'], configured: hasProviderKeys(env, 'nim') },
    { provider: 'nim', model: NIM_TEXT_FALLBACK_MODEL, label: `NVIDIA NIM · ${NIM_TEXT_FALLBACK_MODEL} (free, text fallback)`, tier: 'free', capabilities: ['text'], configured: hasProviderKeys(env, 'nim') },
    { provider: 'cerebras', model: CEREBRAS_VISION_MODEL, label: 'Cerebras · qwen-3.8-27b', tier: 'free', capabilities: ['vision'], configured: Boolean(env.CEREBRAS_API_KEY) },
    { provider: 'groq', model: GROQ_VISION_MODEL, label: 'Groq · qwen3.8-27b', tier: 'free', capabilities: ['vision'], configured: Boolean(env.GROQ_API_KEY) },
    { provider: 'groq', model: GROQ_TEXT_MODEL, label: 'Groq · gpt-oss-120b', tier: 'free', capabilities: ['text'], configured: Boolean(env.GROQ_API_KEY) },
    { provider: 'zai', model: ZAI_VISION_MODEL, label: 'Z.AI · glm-4.6v-flash', tier: 'free', capabilities: ['vision'], configured: Boolean(env.ZAI_API_KEY) },
    { provider: 'zai', model: ZAI_TEXT_MODEL, label: 'Z.AI · glm-4.7-flash', tier: 'free', capabilities: ['text'], configured: Boolean(env.ZAI_API_KEY) },
    { provider: 'workers-ai', model: WORKERS_AI_VISION_MODEL, label: 'Workers AI · llama-3.2-11b-vision', tier: 'included', capabilities: ['vision'], configured: Boolean(env.AI) },
    { provider: 'workers-ai-text', model: WORKERS_AI_TEXT_MODEL, label: 'Workers AI · llama-3.3-70b', tier: 'included', capabilities: ['text'], configured: Boolean(env.AI) },
  ];
}
