# Extraction QA runbook

Notes that cost an hour each to learn, so the next person does not rediscover them.

## The QA account

- QA user id `d963dbb7-f377-4385-80b4-b89bf5e3f2ef`, `qa.agent.test.20260903@gmail.com`.
- **Leave it on a paid tier while it is being used for measurement.** Clearing the plan
  (`plan_id`, `plan_name`, `is_premium` all null) is what makes the site say "المجانية" and
  refuse extraction with `plan_required`. Restoring it is a deliberate step, not a cleanup.

### What the paid gate actually reads

`isEffectivePaidMembership` in `worker/src/auth.ts` needs **all** of:

1. `users.is_premium = true`, and
2. `users.renewal_date` in the future — **or** `is_lifetime = true` / `is_founder = true`.

`premium_until` is **not read** by the gate. Setting it alone leaves the account refused with
`plan_required`, which looks like a plan problem and is really a missing `renewal_date`.

```sql
update users
   set plan_id = 'diamond',
       plan_name = 'Diamond Elite VIP',
       is_premium = true,
       renewal_date = now() + interval '2 days',
       premium_until = now() + interval '2 days',
       updated_at = now()
 where uid = 'd963dbb7-f377-4385-80b4-b89bf5e3f2ef'
returning plan_id, is_premium, renewal_date;
```

## Reading a run

`extraction_jobs` rows are keyed by the page's transcription digest, so **a repeat run updates the
earlier row**: read them by `updated_at`, never by `created_at`. `questions_json` holds the rows the
run produced, and `cached_response->'scanParts'` holds the counters
(`droppedNotInSource`, `droppedMetaQuestions`, `essayHeadingsAdded`, `preGateRows`,
`optionsDroppedForeign`, `provenance*`).

The editor draft lives in the browser at `quiz_creator_extracted_draft_v1_<user id>`; read it with
`execute-js` rather than inferring what the editor shows.

## Deploying without pushing

A worker deploy does not need a push. To test an unpushed commit:

```bash
git worktree add -f /tmp/deploy-x <sha>
ln -sfn /path/to/repo/worker/node_modules /tmp/deploy-x/worker/node_modules
cd /tmp/deploy-x/worker
CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=104913e1e6cd5b95c9236dc366283f37 \
  npx wrangler deploy --config wrangler.toml
```

`--config wrangler.toml` matters: without it wrangler picks up the repository-root config and fails
with `assets.directory ... does not exist`.

Record the version that was live before the deploy (`/workers/scripts/quiz-space-ai/deployments`) so
a bad window can be closed by redeploying the previous commit.

## CI

- `Build & Deploy` is the workflow that builds the app, deploys Pages and deploys the worker.
- Its `Public Profile Asset E2E` step can fail and mark the whole run failed **after** the app and the
  worker have deployed. Read the per-job conclusions, not only the run conclusion.
- The app bundle a browser is running can be checked for a new string with `execute-js` +
  `fetch` on the page's `script[src]` entries.

## Known-failing client tests (baseline, 2026-12-21)

These fail on a clean `origin/main` too. They are listed so the next regression is visible.

| Test | Reason |
| --- | --- |
| `src/a11y.iconButtons.contract.test.ts` — 2FA toggle is an accessible switch | the toggle's accessible name/role no longer matches the contract |
| `src/legacyDeploymentRedirect.contract.test.ts` | the redirect contract text changed without the test |
| `src/lib/appGuide.test.ts` — anchors every step | an app-guide step points at an element that is not on that page |
| `src/lib/db.avatarUpload.test.ts` — 3 cases | the upload path no longer labels a browser-fallback jpeg as jpeg |
| `src/lib/db/coverUpload.test.ts` — 2 cases | same, for cover images |
| `src/lib/secretWordColors.test.ts` | the colour contrast rule for the stroke on both boards |
| `src/services/extractionJob.pdfTextGeneration.test.ts` — 1 case | **extraction path**: the text-generation route assertion |
| `src/services/extractionJob.textGeneration.test.ts` — 3 cases | **extraction path**: `messages[1]` is undefined, so the request shape changed and the test still expects the old one |

The four extraction-path failures are in the queue; the rest are UI contract and colour tests.
