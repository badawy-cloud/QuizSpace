# Cosmo Assistant Gateway (prototype)

Youssef owns this API. An external assistant (e.g. Instinct) connects **to it** —
no API is taken from anyone.

```
User -> Cosmo -> POST /v1/messages            -> queue
Assistant -> GET  /v1/assistant/pending       (Bearer token)
Assistant -> POST /v1/assistant/claim         (Bearer)
Assistant -> POST /v1/assistant/reply         (Bearer)
Cosmo -> GET /v1/messages/:id                 (poll; expired => fallback to current models)
```

## Safety built in
- Assistant endpoints require `ASSISTANT_TOKEN` (constant-time compare); wrong token = 401.
- Messages expire after 10 minutes; expired status returns `fallback: true` so Cosmo
  answers with its current models instead of leaving the user waiting.
- Claim lease 2 minutes; double-claim blocked (409); already-done reply blocked.
- Rate limits: 30 creates/min/IP, 240 assistant calls/min/IP.
- No private data: only message text + opaque `user_ref` (never email/name).
- Standalone Worker — live Cosmo untouched. Integrate behind a flag later:
  Cosmo POSTs, polls every ~2s up to ~45s, then falls back.

## Test locally
```
node test/e2e.mjs        # end-to-end with fake assistant logic — all passing
wrangler dev             # then: ASSISTANT_TOKEN=... node fake-assistant.mjs
```

## Deploy
Deployed via GitHub Actions (`.github/workflows/cosmo-gateway.yml` in
badawy-cloud/QuizSpace, folder `cosmo-gateway/`) using the repo's existing
Cloudflare secrets. Queue storage is a Durable Object (`CosmoQueue`) — the
account's API token has no KV permission, so KV is not used.
`ASSISTANT_TOKEN` is set as a Worker secret from the GitHub secret
`COSMO_ASSISTANT_TOKEN`; the token value itself is stored only in a
restricted local file (`.assistant-token`, chmod 600, never committed).

## What to give Instinct (docs + key, privately)
> عندي بوابة كوزمو، إنت اللي هتتصل بيها:
> - Base URL: https://cosmo-gateway.<account>.workers.dev
> - Header: `Authorization: Bearer <ASSISTANT_TOKEN>`
> - كل ثانيتين: `GET /v1/assistant/pending?limit=5`
> - لكل رسالة: `POST /v1/assistant/claim {"id": "..."}` ثم فكّر واستخدم أدواتك،
>   ثم `POST /v1/assistant/reply {"id": "...", "reply": "..."}`
> - الرسالة بتنتهي بعد ١٠ دقائق، والـclaim بعد دقيقتين لو ما رديتش.
> - ما تبعتش بيانات خاصة، الرد نص بس.

Give the token only in a private channel, rotate it by re-running
`wrangler secret put ASSISTANT_TOKEN` if it leaks.
