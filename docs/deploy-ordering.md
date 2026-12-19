# Deploy ordering

The Build & Deploy workflow runs in the concurrency group deploy-<ref> with cancel-in-progress on,
so a push cancels the run already in flight for main and only the newest tree publishes.
The tip job stays as a second guard.

Proven on 2026-12-13: two pushes 25 seconds apart, the older run skipped its deploys and the newer one published.

Refined the same day: the workflow-level group was dropped entirely (it drops the older pending run), so every push builds and only publishing is serialised and gated by the tip-now check.
