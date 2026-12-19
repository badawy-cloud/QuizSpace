-- One row per quiz-classification sweep, so a stall reports its own cause.
-- The sweep is the guarantee that no quiz stays unfiled; when it stops early the only
-- trace used to be quiz timestamps, which cannot say whether it hit its deadline, threw,
-- or found nothing to do.
create table if not exists public.classification_sweep_runs (
  id bigserial primary key,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  candidates_seen integer not null default 0,
  filed integer not null default 0,
  general integer not null default 0,
  failed integer not null default 0,
  remaining integer not null default 0,
  stopped_reason text not null,
  error text,
  duration_ms integer
);

create index if not exists classification_sweep_runs_started_at_idx
  on public.classification_sweep_runs (started_at desc);

-- Service role only: the worker writes it, nobody else needs it.
alter table public.classification_sweep_runs enable row level security;

-- The worker writes with the service role; without these the insert fails silently and
-- the table stays empty, which is exactly the invisibility this table exists to remove.
grant all on public.classification_sweep_runs to service_role;
grant usage, select on sequence public.classification_sweep_runs_id_seq to service_role;
