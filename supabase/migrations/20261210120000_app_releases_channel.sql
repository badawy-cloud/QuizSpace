-- Update channels for the in-app update system.
--
-- The app ships on two channels with their own tags and APKs:
--   native   native-uat-<run>   quizspace-native-uat-<run>.apk   versionCode 3000000 + run
--   flutter  flutter-vX.Y.Z     quizspace-flutter.apk            versionCode 3001000 + CI run
-- app_releases only knew the native one, so a flutter build was never told about
-- a newer flutter release. This adds the channel to each row, and registers
-- flutter releases beside the native ones. The app compares an installed build
-- only with releases of its own channel.
--
-- Additive: two new columns on app_releases (this feature's own table, created
-- 9 Dec) with defaults, one index, one new function, one replaced function with
-- the same signature. No rows are removed or rewritten except that existing rows
-- get their version_code filled in.
--
-- `run` stays the row key and means versionCode - 3000000 in both channels
-- (native 207, flutter 1047), so builds already installed, which read rows by
-- `run` against their own versionCode - 3000000, keep working and a 3.2.0 install
-- sees a later flutter release as newer. Native CI runs are far below 1000, so
-- the two ranges do not meet.
--
-- Undo:
--   drop function if exists public.register_app_release(text, integer, text, text, text, text, timestamptz);
--   delete from public.app_releases where channel = 'flutter';
--   drop index if exists public.app_releases_channel_code_key;
--   alter table public.app_releases drop column if exists version_code, drop column if exists channel;
--   (and re-create register_native_release from 20261209190000_native_app_releases.sql)

alter table public.app_releases add column if not exists channel text not null default 'native';
alter table public.app_releases add column if not exists version_code integer;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'app_releases_channel_check') then
    alter table public.app_releases add constraint app_releases_channel_check check (channel in ('native', 'flutter'));
  end if;
end $$;

update public.app_releases set version_code = 3000000 + run where version_code is null;

create unique index if not exists app_releases_channel_code_key on public.app_releases (channel, version_code);

-- Same signature as before; also stores the channel and versionCode.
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
begin
  if p_run is null or p_run <= 0 or p_run >= 1000 or p_tag <> 'native-uat-' || p_run::text then
    raise exception 'invalid_release';
  end if;
  return public.register_app_release('native', 3000000 + p_run, p_tag, p_apk_url, p_checksum_url, p_release_url, p_released_at);
end;
$$;

-- Registers a release of either channel. Idempotent. service_role only.
create or replace function public.register_app_release(
  p_channel text,
  p_version_code integer,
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
  v_run integer;
  v_seq integer;
begin
  if p_channel not in ('native', 'flutter') or p_version_code is null then
    raise exception 'invalid_release';
  end if;
  if p_channel = 'native' and (p_version_code < 3000001 or p_version_code >= 3001000 or p_tag <> 'native-uat-' || (p_version_code - 3000000)::text) then
    raise exception 'invalid_release';
  end if;
  if p_channel = 'flutter' and (p_version_code < 3001000 or p_tag !~ '^flutter-v[0-9]+\.[0-9]+\.[0-9]+$') then
    raise exception 'invalid_release';
  end if;
  v_run := p_version_code - 3000000;

  select * into v_row from public.app_releases where channel = p_channel and version_code = p_version_code;
  if found then
    return v_row;
  end if;
  perform pg_advisory_xact_lock(7710001);
  select * into v_row from public.app_releases where channel = p_channel and version_code = p_version_code;
  if found then
    return v_row;
  end if;
  select coalesce(max(seq), 0) + 1 into v_seq from public.app_releases;
  insert into public.app_releases (run, tag, seq, mandatory, channel, version_code, apk_url, checksum_url, release_url, released_at, updated_by)
  values (v_run, p_tag, v_seq, false, p_channel, p_version_code, p_apk_url, p_checksum_url, coalesce(p_release_url, ''), p_released_at, 'rule')
  returning * into v_row;
  insert into public.app_release_audit (run, tag, old_mandatory, new_mandatory, source, changed_by)
  values (v_run, p_tag, null, false, 'rule', 'rule');
  return v_row;
end;
$$;

revoke all on function public.register_app_release(text, integer, text, text, text, text, timestamptz) from public, anon, authenticated;
grant execute on function public.register_app_release(text, integer, text, text, text, text, timestamptz) to service_role;
revoke all on function public.register_native_release(integer, text, text, text, text, timestamptz) from public, anon, authenticated;
grant execute on function public.register_native_release(integer, text, text, text, text, timestamptz) to service_role;

-- The flutter releases that exist now. versionCode read from each published APK.
select public.register_app_release('flutter', 3001046, 'flutter-v3.1.9',
  'https://github.com/koomn1/quiz-space/releases/download/flutter-v3.1.9/quizspace-flutter.apk',
  'https://github.com/koomn1/quiz-space/releases/download/flutter-v3.1.9/quizspace-flutter.apk.sha256',
  'https://github.com/koomn1/quiz-space/releases/tag/flutter-v3.1.9', '2026-12-10T09:03:53Z');
select public.register_app_release('flutter', 3001047, 'flutter-v3.2.0',
  'https://github.com/koomn1/quiz-space/releases/download/flutter-v3.2.0/quizspace-flutter.apk',
  'https://github.com/koomn1/quiz-space/releases/download/flutter-v3.2.0/quizspace-flutter.apk.sha256',
  'https://github.com/koomn1/quiz-space/releases/tag/flutter-v3.2.0', '2026-12-10T10:08:48Z');
