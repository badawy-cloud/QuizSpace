-- In-app update policy for the native Flutter app.
--
-- Additive only: two new tables, four new functions, their grants and policies.
-- No existing table, column, function or row is altered or dropped.
--
-- app_releases        one row per native release (native-uat-<run>), with a stored
--                     sequence number so the count never drifts when a GitHub release
--                     is deleted or falls off the API's first page.
-- app_release_audit   who changed which release's state, and when.
--
-- Rule the app applies:
--   * a release is created optional (mandatory = false) and stays optional until an
--     admin marks it; there is no automatic fill;
--   * an admin can flip any row either way (set_native_release_mandatory), audited;
--   * a build is forced when any release newer than it is marked mandatory, or when
--     it is three or more releases behind (the app counts releases newer than the
--     installed build). Updating resets that by itself; nothing is stored per user.
--
-- Seed: every native release that existed on 9 Dec 2026, optional, seq 1..7. The
-- behind-count is what protects anyone on an old build.
--
-- Undo (nothing else depends on these objects):
--   drop function if exists public.set_native_release_mandatory(integer, boolean);
--   drop function if exists public.register_native_release(integer, text, text, text, text, timestamptz);
--   drop function if exists public.list_native_release_audit(integer);
--   drop table if exists public.app_release_audit;
--   drop table if exists public.app_releases;

create table if not exists public.app_releases (
  run integer primary key,
  tag text not null unique,
  seq integer not null unique,
  mandatory boolean not null,
  backfilled boolean not null default false,
  apk_url text not null,
  checksum_url text not null,
  release_url text not null default '',
  notes text not null default '',
  released_at timestamptz,
  updated_by text,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table if not exists public.app_release_audit (
  id bigserial primary key,
  run integer not null,
  tag text not null,
  old_mandatory boolean,
  new_mandatory boolean not null,
  source text not null,
  changed_by text,
  changed_by_email text,
  changed_at timestamptz not null default now()
);

alter table public.app_releases enable row level security;
alter table public.app_release_audit enable row level security;

-- The release list is public information (the APK links are public GitHub assets).
drop policy if exists app_releases_read on public.app_releases;
create policy app_releases_read on public.app_releases for select to anon, authenticated using (true);

-- The audit trail is readable by admins only, and only through list_native_release_audit.
revoke all on public.app_releases from anon, authenticated;
grant select on public.app_releases to anon, authenticated;
revoke all on public.app_release_audit from anon, authenticated;

-- Seed: every native release that existed on 9 Dec 2026, optional, seq 1..7.
insert into public.app_releases (run, tag, seq, mandatory, backfilled, apk_url, checksum_url, release_url, released_at, updated_by)
select v.run, v.tag, v.seq, false, true, v.apk_url, v.checksum_url, v.release_url, v.released_at, 'seed'
from (values
  (146, 'native-uat-146', 1, 'https://github.com/koomn1/quiz-space/releases/download/native-uat-146/quizspace-native-uat-146.apk', 'https://github.com/koomn1/quiz-space/releases/download/native-uat-146/quizspace-native-uat-146.apk.sha256', 'https://github.com/koomn1/quiz-space/releases/tag/native-uat-146', '2026-11-28T11:06:30Z'::timestamptz),
  (148, 'native-uat-148', 2, 'https://github.com/koomn1/quiz-space/releases/download/native-uat-148/quizspace-native-uat-148.apk', 'https://github.com/koomn1/quiz-space/releases/download/native-uat-148/quizspace-native-uat-148.apk.sha256', 'https://github.com/koomn1/quiz-space/releases/tag/native-uat-148', '2026-11-28T11:46:06Z'::timestamptz),
  (149, 'native-uat-149', 3, 'https://github.com/koomn1/quiz-space/releases/download/native-uat-149/quizspace-native-uat-149.apk', 'https://github.com/koomn1/quiz-space/releases/download/native-uat-149/quizspace-native-uat-149.apk.sha256', 'https://github.com/koomn1/quiz-space/releases/tag/native-uat-149', '2026-11-28T12:29:44Z'::timestamptz),
  (150, 'native-uat-150', 4, 'https://github.com/koomn1/quiz-space/releases/download/native-uat-150/quizspace-native-uat-150.apk', 'https://github.com/koomn1/quiz-space/releases/download/native-uat-150/quizspace-native-uat-150.apk.sha256', 'https://github.com/koomn1/quiz-space/releases/tag/native-uat-150', '2026-11-28T12:47:42Z'::timestamptz),
  (151, 'native-uat-151', 5, 'https://github.com/koomn1/quiz-space/releases/download/native-uat-151/quizspace-native-uat-151.apk', 'https://github.com/koomn1/quiz-space/releases/download/native-uat-151/quizspace-native-uat-151.apk.sha256', 'https://github.com/koomn1/quiz-space/releases/tag/native-uat-151', '2026-11-28T13:28:51Z'::timestamptz),
  (153, 'native-uat-153', 6, 'https://github.com/koomn1/quiz-space/releases/download/native-uat-153/quizspace-native-uat-153.apk', 'https://github.com/koomn1/quiz-space/releases/download/native-uat-153/quizspace-native-uat-153.apk.sha256', 'https://github.com/koomn1/quiz-space/releases/tag/native-uat-153', '2026-11-28T14:56:58Z'::timestamptz),
  (156, 'native-uat-156', 7, 'https://github.com/koomn1/quiz-space/releases/download/native-uat-156/quizspace-native-uat-156.apk', 'https://github.com/koomn1/quiz-space/releases/download/native-uat-156/quizspace-native-uat-156.apk.sha256', 'https://github.com/koomn1/quiz-space/releases/tag/native-uat-156', '2026-11-28T15:40:29Z'::timestamptz)
) as v(run, tag, seq, apk_url, checksum_url, release_url, released_at)
on conflict (run) do nothing;

insert into public.app_release_audit (run, tag, old_mandatory, new_mandatory, source, changed_by)
select r.run, r.tag, null, false, 'seed', 'seed'
from public.app_releases r
where r.backfilled
  and not exists (select 1 from public.app_release_audit a where a.run = r.run);

-- Registers a release the sync function found on GitHub. Idempotent. service_role only.
create or replace function public.register_native_release(
  p_run integer,
  p_tag text,
  p_apk_url text,
  p_checksum_url text,
  p_release_url text,
  p_released_at timestamptz
)
returns public.app_releases
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.app_releases;
  v_seq integer;
begin
  if p_run is null or p_run <= 0 or p_tag <> 'native-uat-' || p_run::text then
    raise exception 'invalid_release';
  end if;
  select * into v_row from public.app_releases where run = p_run;
  if found then
    return v_row;
  end if;
  perform pg_advisory_xact_lock(7710001);
  select * into v_row from public.app_releases where run = p_run;
  if found then
    return v_row;
  end if;
  select coalesce(max(seq), 0) into v_seq from public.app_releases;
  v_seq := v_seq + 1;
  insert into public.app_releases (run, tag, seq, mandatory, apk_url, checksum_url, release_url, released_at, updated_by)
  values (p_run, p_tag, v_seq, false, p_apk_url, p_checksum_url, coalesce(p_release_url, ''), p_released_at, 'rule')
  returning * into v_row;
  insert into public.app_release_audit (run, tag, old_mandatory, new_mandatory, source, changed_by)
  values (p_run, p_tag, null, false, 'rule', 'rule');
  return v_row;
end;
$$;

revoke all on function public.register_native_release(integer, text, text, text, text, timestamptz) from public, anon, authenticated;
grant execute on function public.register_native_release(integer, text, text, text, text, timestamptz) to service_role;

-- The admin switch. Either direction. Every change is written to the audit trail.
create or replace function public.set_native_release_mandatory(p_run integer, p_mandatory boolean)
returns public.app_releases
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.app_releases;
  v_old boolean;
  v_email text;
begin
  if auth.uid() is null or not exists (
    select 1 from public.users where uid = auth.uid()::text and is_admin = true
  ) then
    raise exception 'Administrator permission is required to change an update.' using errcode = '42501';
  end if;
  select * into v_row from public.app_releases where run = p_run for update;
  if not found then
    raise exception 'release_not_found';
  end if;
  v_old := v_row.mandatory;
  if v_old = p_mandatory then
    return v_row;
  end if;
  select email into v_email from auth.users where id = auth.uid();
  update public.app_releases
     set mandatory = p_mandatory, updated_by = auth.uid()::text, updated_at = now()
   where run = p_run
   returning * into v_row;
  insert into public.app_release_audit (run, tag, old_mandatory, new_mandatory, source, changed_by, changed_by_email)
  values (v_row.run, v_row.tag, v_old, p_mandatory, 'admin', auth.uid()::text, v_email);
  return v_row;
end;
$$;

revoke all on function public.set_native_release_mandatory(integer, boolean) from public, anon;
grant execute on function public.set_native_release_mandatory(integer, boolean) to authenticated;

-- Admin-only read of the audit trail.
create or replace function public.list_native_release_audit(p_limit integer default 50)
returns setof public.app_release_audit
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.users where uid = auth.uid()::text and is_admin = true
  ) then
    raise exception 'Administrator permission is required.' using errcode = '42501';
  end if;
  return query select * from public.app_release_audit order by changed_at desc, id desc limit least(greatest(coalesce(p_limit, 50), 1), 200);
end;
$$;

revoke all on function public.list_native_release_audit(integer) from public, anon;
grant execute on function public.list_native_release_audit(integer) to authenticated;
