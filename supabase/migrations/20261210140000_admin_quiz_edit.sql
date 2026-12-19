-- Admin quiz editing, server-side.
--
-- Until now the only way to write a quiz row was the creator path: the
-- quizzes_update_own policy compares creator_id to auth.uid(). An admin could
-- not edit anyone else's quiz, from the site or from the app, and no function
-- existed to let them.
--
-- This adds one write path for admins and the super admin, and records every
-- use of it, because it is the only path that can touch someone else's quiz.
-- The creator path is untouched: a normal creator keeps editing their own quiz
-- through the existing policy.

create table if not exists public.admin_audit_log (
  id bigserial primary key,
  actor_uid text not null,
  actor_name text,
  action text not null,
  target_table text not null,
  target_id text not null,
  before jsonb,
  after jsonb,
  created_at timestamptz not null default now()
);

create index if not exists idx_admin_audit_log_created on public.admin_audit_log (created_at desc);
create index if not exists idx_admin_audit_log_target on public.admin_audit_log (target_table, target_id);

alter table public.admin_audit_log enable row level security;

-- Nobody writes to the log through a client: rows are inserted by the
-- SECURITY DEFINER function below, and only admins may read them back.
revoke all on public.admin_audit_log from anon, authenticated;
grant select on public.admin_audit_log to authenticated;
grant usage, select on sequence public.admin_audit_log_id_seq to authenticated;

drop policy if exists admin_audit_read on public.admin_audit_log;
create policy admin_audit_read on public.admin_audit_log
  for select to authenticated
  using (public.current_user_is_admin() or public.community_is_super_admin());

create or replace function public.admin_update_quiz(p_quiz_id text, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid text := auth.uid()::text;
  v_before public.quizzes;
  v_after public.quizzes;
  v_name text;
  v_key text;
  -- Ownership transfer and the derived counters are deliberately absent.
  v_allowed constant text[] := array[
    'title', 'description', 'category', 'time_limit', 'questions',
    'distribution_routing', 'classroom_id'
  ];
begin
  if v_uid is null then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if not (public.current_user_is_admin() or public.community_is_super_admin()) then
    raise exception 'not_admin' using errcode = '42501';
  end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception 'missing_patch' using errcode = '22023';
  end if;

  for v_key in select jsonb_object_keys(p_patch) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'field_not_editable:%', v_key using errcode = '22023';
    end if;
  end loop;

  if p_patch ? 'questions' and jsonb_typeof(p_patch -> 'questions') <> 'array' then
    raise exception 'questions_must_be_array' using errcode = '22023';
  end if;
  if p_patch ? 'title' and coalesce(trim(p_patch ->> 'title'), '') = '' then
    raise exception 'title_required' using errcode = '22023';
  end if;
  if p_patch ? 'distribution_routing'
     and coalesce(p_patch ->> 'distribution_routing', '') not in ('public', 'classroom', 'community') then
    raise exception 'bad_distribution_routing' using errcode = '22023';
  end if;

  select * into v_before from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;

  update public.quizzes q set
    title = case when p_patch ? 'title' then trim(p_patch ->> 'title') else q.title end,
    description = case when p_patch ? 'description' then p_patch ->> 'description' else q.description end,
    category = case when p_patch ? 'category' then coalesce(nullif(trim(p_patch ->> 'category'), ''), q.category) else q.category end,
    time_limit = case when p_patch ? 'time_limit' then greatest(0, coalesce((p_patch ->> 'time_limit')::integer, 0)) else q.time_limit end,
    questions = case when p_patch ? 'questions' then p_patch -> 'questions' else q.questions end,
    distribution_routing = case when p_patch ? 'distribution_routing' then p_patch ->> 'distribution_routing' else q.distribution_routing end,
    classroom_id = case when p_patch ? 'classroom_id' then nullif(p_patch ->> 'classroom_id', '') else q.classroom_id end
  where q.id = p_quiz_id
  returning * into v_after;

  select u.name into v_name from public.users u where u.uid = v_uid;

  insert into public.admin_audit_log (actor_uid, actor_name, action, target_table, target_id, before, after)
  values (v_uid, v_name, 'admin_update_quiz', 'quizzes', p_quiz_id, to_jsonb(v_before), to_jsonb(v_after));

  return jsonb_build_object('ok', true, 'quiz', to_jsonb(v_after));
end;
$$;

revoke all on function public.admin_update_quiz(text, jsonb) from public;
grant execute on function public.admin_update_quiz(text, jsonb) to authenticated;
