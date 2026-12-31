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

## Isolated agent pool (2026-12-28)

Extraction, generation and Cosmo jobs run in bounded parallel agent slots,
enforced here on claims because this Durable Object is the one place every
isolate and assistant shares:

- `AGENT_POOL_CONCURRENCY` (default 4, clamped 1..16): at most that many
  claimed jobs run at once. `GET /v1/assistant/pending` hands out at most
  the free slots, oldest first; a claim beyond the bound answers
  `429 pool_busy` (`fallback: false`) and the job stays queued.
- One chat, one agent at a time: a second turn of the same
  `conversation_id` is neither handed out nor claimable (`409
  conversation_busy`) until the earlier turn is answered. Different chats
  run in parallel. File chunks are exempt (independent, chunk-indexed).
- Every job carries `request_id` + `gateway_id` + anonymous `uid` +
  `conversation_id`; replies are checked against those ids by the worker.
- Plan daily limits are counted once, here: free 10 / silver 50 / gold 150
  / diamond 300, honoured only from the authenticated QuizSpace worker.
- A waiting turn reports `delay_message` after 60 seconds; pool stats ride
  on create/status/pending responses.
- The worker's own pool agents claim and answer Cosmo/extraction/generation
  jobs (the external assistant is stopped); an external assistant claiming
  first still works through the same endpoints.

Cosmo chat files live at most three days in the worker's private storage
(signed links only), then are deleted completely; quiz-creation uploads
keep their separate three-hour window.

## Safety built in
- Assistant endpoints require `ASSISTANT_TOKEN` (constant-time compare); wrong token = 401.
- `POST /v1/assistant/upload` (raw bytes, file content-type) is the assistant file door: the gateway forwards to the AI worker over the `QUIZ_WORKER` service binding, presenting `ASSISTANT_UPLOAD_KEY` itself. That key is a Worker secret on both workers, synced from the GitHub secret of the same name; no client holds it and it never appears in the repo. Rotate it by replacing the GitHub secret and redeploying both workflows.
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
