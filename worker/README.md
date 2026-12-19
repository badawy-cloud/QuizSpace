# Quiz Space AI Worker

This worker keeps provider keys off GitHub Pages. It accepts only authenticated Supabase users.

1. Run `pnpm install` from the repository root (the repository uses pnpm lockfiles).
2. Set `INCEPTION_API_KEY`, `XKIRO_API_KEY`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `ALLOWED_ORIGIN` (for example, `https://www.quiz-space.live`) as Wrangler secrets. Inception Mercury 3 handles text generation. xKiro asks `subquadratic/subq-savant-1.4:free` first for vision, extraction and question generation, and keeps `cohere/command-a-plus` as the fallback for the same requests.
3. Run `npm run deploy` and copy the Worker URL into the GitHub repository secret `VITE_AI_WORKER_URL`.

Do not create `VITE_*_API_KEY` secrets. Vite embeds every `VITE_*` value into the public browser bundle.

## xKiro models

The named model is `subquadratic/subq-savant-1.4:free`; `cohere/command-a-plus` stays behind it as the fallback. The
two do not accept the same parameters: Savant 400s on `reasoning_effort: "none"` (reasoning cannot be switched off)
and on any `temperature` except 1. `XKIRO_MODEL_PROFILES` in `src/providerChain.ts` carries those differences, so the
call path adapts the request to the model instead of the model having to accept what the old one did. A request that
the named model refuses for its own reasons is retried once on the fallback model; a spent or rejected key is not,
because the fallback would meet the same key.

## Provider keys: one key or a pool

`XKIRO_API_KEY` still works on its own. To use several xKiro keys as one pool, set them as numbered
secrets, one key per secret:

    npx wrangler secret put XKIRO_API_KEY_1
    npx wrangler secret put XKIRO_API_KEY_2
    ...

or as a single comma- or newline-separated list in `XKIRO_API_KEYS`. The pool is tried in this order:
numbered secrets (`_1`, `_2`, `_3`, ...), then `XKIRO_API_KEYS`, then the original `XKIRO_API_KEY`. A gap
in the numbering is fine, a key set twice is used once, and a deployment with one key is a pool of one
that behaves exactly as it did before.

A key that answers 429, a spent quota (402) or a rejected key (401/403) is parked and the next key answers
the same request, so a section is not lost because the key that went first was spent. A rate limit parks
the key for its own `retry-after` (60s by default), a spent quota for 15 minutes, a rejected key for 10.
A failure that is not about the key (400, 5xx, an empty reply) fails once instead of once per key.

Responses and logs name a key by its position in the pool ("key 2"), never by its value, and provider
error bodies are scrubbed of every known key before they reach a log, a response or the admin card.

The parking is per worker isolate and lives in memory: a restart, or a request served by a fresh isolate,
forgets it and tries a spent key once more before parking it again. The worker never writes a key
anywhere.

### Pin the config when writing secrets

There is a `wrangler.jsonc` at the repository root for the Pages project (`quiz-space-frontend`). Run
`wrangler secret put` / `wrangler secret bulk` from `worker/` without pinning the config and Wrangler can
pick that root file up instead of `worker/wrangler.toml`, which writes the secrets to the wrong Worker
without failing. Always pass the config explicitly:

    npx wrangler secret bulk secrets.json --config worker/wrangler.toml

Read the "Processing the secrets for the Worker ..." line in the output and check the name is
`quiz-space-ai` before trusting the write.
