-- Point notifications used to be one row per reward-ledger insert, so a student who
-- retakes the same quiz saw «حصلت على 59 نقطة» once per attempt (a QA account that
-- retook one quiz fourteen times left fourteen identical rows).
--
-- Quiz-completion rewards now roll up into one row per user, per quiz, per Cairo day,
-- carrying that day's total and the number of attempts. Every other reward type
-- (milestones, weekly tasks, the lucky wheel, quiz creation) keeps its own row.
--
-- The roll-up row is keyed by notifications.agg_key so the update is atomic, and the
-- push dispatcher only fires on INSERT, so a growing total never re-pushes.

alter table public.notifications add column if not exists agg_key text;

create unique index if not exists notifications_agg_key_key on public.notifications (agg_key);

create or replace function public.reward_points_body(p_points int, p_coins int, p_attempts int)
returns text
language sql
immutable
as $function$
  select 'حصلت على ' ||
    case when p_points > 0 then p_points::text || ' نقطة' else '' end ||
    case when p_points > 0 and p_coins > 0 then ' و ' else '' end ||
    case when p_coins > 0 then p_coins::text || ' عملة' else '' end ||
    case when p_attempts = 2 then ' من محاولتين'
         when p_attempts between 3 and 10 then ' من ' || p_attempts::text || ' محاولات'
         when p_attempts > 10 then ' من ' || p_attempts::text || ' محاولة'
         else '' end;
$function$;

create or replace function public.trg_notify_rewards_ledger()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  j jsonb := to_jsonb(new);
  v_points int := coalesce(nullif(j->>'points', '')::int, 0);
  v_coins int := coalesce(nullif(j->>'coins', '')::int, 0);
  v_type text := coalesce(j->>'event_type', '');
  v_quiz text := nullif(j->'metadata'->>'quiz_id', '');
  v_title text;
  v_body text;
  v_points_total int;
  v_coins_total int;
  v_attempts int;
  v_key text;
begin
  if v_points <= 0 and v_coins <= 0 then return new; end if;

  if v_type = 'quiz_completion' and v_quiz is not null then
    select coalesce(sum(l.points), 0), coalesce(sum(l.coins), 0), count(*)
      into v_points_total, v_coins_total, v_attempts
      from public.reward_points_ledger l
     where l.user_id = new.user_id
       and l.event_type = 'quiz_completion'
       and l.metadata->>'quiz_id' = v_quiz
       and (l.created_at at time zone 'Africa/Cairo')::date = (new.created_at at time zone 'Africa/Cairo')::date;

    v_key := 'reward:quiz:' || new.user_id::text || ':' || v_quiz || ':' ||
             to_char(new.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD');
    v_title := '✨ تمت إضافة رصيد لحسابك';
    v_body := public.reward_points_body(v_points_total, v_coins_total, v_attempts);

    insert into public.notifications (user_id, type, title, body, sender_name, link, is_read, created_at, agg_key)
    values (new.user_id::text, 'reward', v_title, v_body, 'QuizSpace', '/#/rewards', false, new.created_at, v_key)
    on conflict (agg_key) do update
      set body = excluded.body,
          created_at = excluded.created_at,
          is_read = false;
    return new;
  end if;

  v_title := case when v_type = 'lucky_spin' then '🎡 فزت في عجلة الحظ!' else '✨ تمت إضافة رصيد لحسابك' end;
  v_body := 'حصلت على ' ||
    case when v_points > 0 then v_points::text || ' نقطة' else '' end ||
    case when v_points > 0 and v_coins > 0 then ' و ' else '' end ||
    case when v_coins > 0 then v_coins::text || ' عملة' else '' end;
  perform public.push_emit_notification(new.user_id::text, 'reward', v_title, v_body, '/#/rewards');
  return new;
end;
$function$;

-- Collapse the rows already in the table. A notification is matched to its ledger row
-- by (user_id, created_at): push_emit_notification stamped it with the same now() as
-- the ledger insert it fired for. Rows that do not match a quiz-completion ledger row
-- are left untouched.
create table if not exists public.notifications_backup_20261210 as
select n.*
  from public.notifications n
  join public.reward_points_ledger l
    on l.user_id = n.user_id and l.created_at = n.created_at
 where n.type = 'reward'
   and l.event_type = 'quiz_completion'
   and l.metadata->>'quiz_id' is not null;

do $$
declare
  r record;
  v_keep text;
  v_key text;
  v_body text;
  v_title text := '✨ تمت إضافة رصيد لحسابك';
  v_points int;
  v_coins int;
  v_attempts int;
  v_max timestamptz;
begin
  for r in
    select distinct n.user_id,
           l.metadata->>'quiz_id' as quiz_id,
           (l.created_at at time zone 'Africa/Cairo')::date as d
      from public.notifications n
      join public.reward_points_ledger l
        on l.user_id = n.user_id and l.created_at = n.created_at
     where n.type = 'reward'
       and n.agg_key is null
       and l.event_type = 'quiz_completion'
       and l.metadata->>'quiz_id' is not null
  loop
    select coalesce(sum(l.points), 0), coalesce(sum(l.coins), 0), count(*), max(l.created_at)
      into v_points, v_coins, v_attempts, v_max
      from public.reward_points_ledger l
     where l.user_id = r.user_id
       and l.event_type = 'quiz_completion'
       and l.metadata->>'quiz_id' = r.quiz_id
       and (l.created_at at time zone 'Africa/Cairo')::date = r.d;

    select n.id into v_keep
      from public.notifications n
      join public.reward_points_ledger l
        on l.user_id = n.user_id and l.created_at = n.created_at
     where n.type = 'reward'
       and n.agg_key is null
       and n.user_id = r.user_id
       and l.event_type = 'quiz_completion'
       and l.metadata->>'quiz_id' = r.quiz_id
       and (l.created_at at time zone 'Africa/Cairo')::date = r.d
     order by n.created_at asc
     limit 1;

    if v_keep is null then continue; end if;

    v_key := 'reward:quiz:' || r.user_id || ':' || r.quiz_id || ':' || to_char(r.d, 'YYYY-MM-DD');
    v_body := public.reward_points_body(v_points, v_coins, v_attempts);

    update public.notifications
       set agg_key = v_key, title = v_title, body = v_body, created_at = v_max
     where id = v_keep;

    delete from public.notifications n
     where n.type = 'reward'
       and n.agg_key is null
       and n.user_id = r.user_id
       and n.id <> v_keep
       and exists (
         select 1
           from public.reward_points_ledger l
          where l.user_id = n.user_id
            and l.created_at = n.created_at
            and l.event_type = 'quiz_completion'
            and l.metadata->>'quiz_id' = r.quiz_id
            and (l.created_at at time zone 'Africa/Cairo')::date = r.d
       );
  end loop;
end $$;

-- Rows rolled up before the plural helper existed carried the wrong Arabic plural
-- ("من 14 محاولات"); recompute them from the ledger.
update public.notifications n
   set body = public.reward_points_body(x.points, x.coins, x.attempts)
  from (
    select l.user_id,
           l.metadata->>'quiz_id' as quiz_id,
           (l.created_at at time zone 'Africa/Cairo')::date as d,
           sum(l.points)::int as points,
           sum(l.coins)::int as coins,
           count(*)::int as attempts
      from public.reward_points_ledger l
     where l.event_type = 'quiz_completion'
       and l.metadata->>'quiz_id' is not null
     group by 1, 2, 3
  ) x
 where n.agg_key = 'reward:quiz:' || x.user_id || ':' || x.quiz_id || ':' || to_char(x.d, 'YYYY-MM-DD');
