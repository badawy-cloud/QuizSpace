-- Which tabs the app guide (the robot) has introduced to a person, and which
-- "what is new" announcements it has already told them.
--
-- Additive only: one new table, its policies, and two functions with their
-- grants. Nothing dropped, no existing table, function or row touched.
--
-- Why server side: browser storage is once per browser. This makes it once per
-- person, on any device and after a cleared browser. Guests have no account and
-- keep using browser storage.
--
-- Shape: one row per user. intro_tabs holds tab ids the intro was shown for;
-- told_updates holds announcement ids that were shown. Both only ever grow.

create table if not exists public.user_app_guide (
  user_id      text primary key,
  intro_tabs   text[] not null default '{}',
  told_updates text[] not null default '{}',
  updated_at   timestamptz not null default now(),
  constraint user_app_guide_sizes check (
    coalesce(array_length(intro_tabs, 1), 0) <= 200
    and coalesce(array_length(told_updates, 1), 0) <= 500
  )
);

alter table public.user_app_guide enable row level security;

-- A person can read their own row. Writing goes only through the function below,
-- so a client cannot store arbitrary values or someone else's id.
drop policy if exists user_app_guide_own_read on public.user_app_guide;
create policy user_app_guide_own_read on public.user_app_guide
  for select to authenticated
  using (user_id = auth.uid()::text);

revoke all on public.user_app_guide from anon, authenticated;
grant select on public.user_app_guide to authenticated;

-- Record that the guide showed a tab's intro and/or some announcements.
-- Merges into the arrays (never removes), ignores blanks, caps each id at 80
-- characters and each call at 50 ids, and returns the resulting row.
create or replace function public.mark_app_guide_shown(
  p_tab text default null,
  p_update_ids text[] default '{}'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_tab text := left(nullif(btrim(coalesce(p_tab, '')), ''), 80);
  v_ids text[];
  v_row public.user_app_guide;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;

  select coalesce(array_agg(distinct left(btrim(x), 80)), '{}')
    into v_ids
  from (select unnest(coalesce(p_update_ids, '{}')) as x limit 50) s
  where btrim(x) <> '';

  insert into public.user_app_guide (user_id, intro_tabs, told_updates)
  values (v_user, case when v_tab is null then '{}' else array[v_tab] end, v_ids)
  on conflict (user_id) do update set
    intro_tabs = (
      select coalesce(array_agg(distinct t), '{}')
      from unnest(public.user_app_guide.intro_tabs || excluded.intro_tabs) t
    ),
    told_updates = (
      select coalesce(array_agg(distinct t), '{}')
      from unnest(public.user_app_guide.told_updates || excluded.told_updates) t
    ),
    updated_at = now()
  returning * into v_row;

  return jsonb_build_object('intro_tabs', v_row.intro_tabs, 'told_updates', v_row.told_updates);
end;
$$;

revoke all on function public.mark_app_guide_shown(text, text[]) from public, anon;
grant execute on function public.mark_app_guide_shown(text, text[]) to authenticated;

-- Read the caller's own record (same data the select policy allows), as one call.
create or replace function public.get_app_guide_progress()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select jsonb_build_object('intro_tabs', intro_tabs, 'told_updates', told_updates)
     from public.user_app_guide where user_id = auth.uid()::text),
    jsonb_build_object('intro_tabs', '[]'::jsonb, 'told_updates', '[]'::jsonb)
  );
$$;

revoke all on function public.get_app_guide_progress() from public, anon;
grant execute on function public.get_app_guide_progress() to authenticated;
