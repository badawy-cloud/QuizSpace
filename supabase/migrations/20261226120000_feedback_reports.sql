-- MEMBER FEEDBACK, KEPT WHERE THE OWNER CAN READ IT.
--
-- The feedback tab inside the app posts a bug, an idea or a note to the Worker. The Worker emails
-- the owner (that is the alert he sees) and writes the row here (that is the archive: what was
-- said, from which page, by which member, on which build). Both paths are independent, so a
-- missing table or a Resend outage never swallows what a member wrote.
--
-- Nothing is exposed to members: RLS is on and there is no policy, so only the Worker's service
-- role reads or writes these rows. A member can send one; nobody can list them from the client.

create table if not exists public.feedback_reports (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  user_id uuid references auth.users (id) on delete set null,
  kind text not null check (kind in ('bug', 'idea', 'other')),
  message text not null check (char_length(message) between 1 and 2000),
  email text,
  page_url text,
  page_title text,
  viewport text,
  user_agent text,
  app_build text,
  sent_at timestamptz,
  status text not null default 'new' check (status in ('new', 'read', 'done'))
);

alter table public.feedback_reports enable row level security;
revoke all on table public.feedback_reports from public, anon, authenticated;

create index if not exists feedback_reports_created_at_idx on public.feedback_reports (created_at desc);
create index if not exists feedback_reports_status_idx on public.feedback_reports (status) where status = 'new';
