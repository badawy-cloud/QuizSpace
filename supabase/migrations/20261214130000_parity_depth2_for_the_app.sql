-- Parity Depth-2 for the app: creator cover/essay fields, error bank identity,
-- smart review and verification-badge wrappers.
--
-- WRITE-ONLY / MANUAL APPLY: the owner applies this in the Supabase SQL editor,
-- then redeploys mobile-firebase-session-v2. The Edge code fail-softs around
-- every piece here (cover column, *_for wrappers), so applying late degrades
-- to "section unavailable", never to a broken save. Idempotent throughout:
-- safe to re-run.
--
-- 1) quizzes.cover_url: the web cover is profile-only (users.cover_url); a quiz
--    cover is new storage the app's creator writes and its cards read. The web
--    ignores the column. essay_grading_mode already exists on the web; the
--    add-if-missing keeps a rebuild honest.
-- 2) quiz_error_bank.user_id uuid -> text: mobile-first accounts have a text
--    uid in public.users and no auth.users row, so the uuid FK refused every
--    app insert. Existing uuids cast to text unchanged; policies compare
--    auth.uid()::text so the web path keeps working byte-for-byte.
-- 3) *_for wrappers take the actor uid the Edge function verified from the
--    Firebase token (service_role only), the same pattern as the retention,
--    classroom, community and admin packs.

-- ---------------------------------------------------------------- quizzes
alter table public.quizzes add column if not exists cover_url text;
alter table public.quizzes
  add column if not exists essay_grading_mode text not null default 'manual';

-- The owner's edit pair learns the two creator fields. Bodies copied from
-- 20261212170000 with essay_grading_mode + cover_url added to the draft read
-- and to the editable set; ownership rules unchanged.
create or replace function public.quiz_edit_draft_as(p_actor_uid text, p_quiz_id text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_quiz public.quizzes;
  v_questions jsonb;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;
  if v_quiz.creator_id is distinct from p_actor_uid
     and not public.admin_quiz_actor_is_admin(p_actor_uid) then
    raise exception 'not_owner' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(
           (qq.value
              - 'correctIndex' - 'correct_index'
              - 'correctAnswer' - 'correct_answer'
              - 'explanation')
           || jsonb_build_object(
                'id', coalesce(qq.value ->> 'id', ''),
                'correctIndex', to_jsonb(k.correct_index),
                'correctAnswer', to_jsonb(k.correct_answer))
           || case when k.explanation is not null
                   then jsonb_build_object('explanation', k.explanation)
                   else '{}'::jsonb end
           order by qq.ordinality), '[]'::jsonb)
    into v_questions
    from jsonb_array_elements(coalesce(v_quiz.questions, '[]'::jsonb))
         with ordinality as qq(value, ordinality)
    left join private.quiz_answer_keys k
      on k.quiz_id = v_quiz.id
     and k.question_id = coalesce(qq.value ->> 'id', '');

  return jsonb_build_object(
    'id', v_quiz.id,
    'title', v_quiz.title,
    'description', v_quiz.description,
    'category', v_quiz.category,
    'time_limit', v_quiz.time_limit,
    'creator_id', v_quiz.creator_id,
    'creator_name', v_quiz.creator_name,
    'distribution_routing', v_quiz.distribution_routing,
    'essay_grading_mode', coalesce(v_quiz.essay_grading_mode, 'manual'),
    'cover_url', coalesce(v_quiz.cover_url, ''),
    'questions', v_questions
  );
end;
$$;

create or replace function public.update_owned_quiz_as(p_actor_uid text, p_quiz_id text, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_quiz public.quizzes;
  v_after public.quizzes;
  v_key text;
  v_allowed constant text[] := array[
    'title', 'description', 'category', 'time_limit', 'questions',
    'essay_grading_mode', 'cover_url'
  ];
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'not_signed_in' using errcode = '42501';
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
  if p_patch ? 'title' and length(trim(p_patch ->> 'title')) > 160 then
    raise exception 'title_too_long' using errcode = '22023';
  end if;
  if p_patch ? 'essay_grading_mode'
     and coalesce(p_patch ->> 'essay_grading_mode', '') not in ('manual', 'ai') then
    raise exception 'essay_grading_mode_invalid' using errcode = '22023';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;
  if v_quiz.creator_id is distinct from p_actor_uid then
    raise exception 'not_owner' using errcode = '42501';
  end if;

  update public.quizzes q set
    title = case when p_patch ? 'title' then trim(p_patch ->> 'title') else q.title end,
    description = case when p_patch ? 'description' then p_patch ->> 'description' else q.description end,
    category = case when p_patch ? 'category' then coalesce(nullif(trim(p_patch ->> 'category'), ''), q.category) else q.category end,
    time_limit = case when p_patch ? 'time_limit' then greatest(0, least(86400, coalesce((p_patch ->> 'time_limit')::integer, 0))) else q.time_limit end,
    essay_grading_mode = case when p_patch ? 'essay_grading_mode' then p_patch ->> 'essay_grading_mode' else q.essay_grading_mode end,
    cover_url = case when p_patch ? 'cover_url' then nullif(trim(p_patch ->> 'cover_url'), '') else q.cover_url end,
    questions = case when p_patch ? 'questions' then p_patch -> 'questions' else q.questions end
  where q.id = p_quiz_id
  returning * into v_after;

  return jsonb_build_object('ok', true, 'quiz', to_jsonb(v_after));
end;
$$;
revoke all on function public.quiz_edit_draft_as(text, text) from public, anon, authenticated;
revoke all on function public.update_owned_quiz_as(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.quiz_edit_draft_as(text, text) to service_role;
grant execute on function public.update_owned_quiz_as(text, text, jsonb) to service_role;

-- ------------------------------------------------------------- error bank
-- Identity fix, data-preserving. The dependent policies and the web's invoker
-- RPCs are rebuilt around the text column; the old uuid-typed upsert is
-- replaced by a text-typed one with the same name/shape for the web client
-- (which passes auth.uid() — PostgREST casts the uuid string to text).
do $$
declare
  v_type text;
  v_constraint text;
begin
  select data_type into v_type
    from information_schema.columns
   where table_schema = 'public' and table_name = 'quiz_error_bank'
     and column_name = 'user_id';
  if v_type is null then
    raise notice 'quiz_error_bank absent; error-bank identity step skipped';
    return;
  end if;
  if v_type <> 'text' then
    -- Drop every policy that pins the column type, and the auth.users FK.
    drop policy if exists "Users can view their own error bank" on public.quiz_error_bank;
    drop policy if exists "Users can insert their own error bank rows" on public.quiz_error_bank;
    drop policy if exists "Users can update their own error bank rows" on public.quiz_error_bank;
    drop policy if exists "Users can delete their own error bank rows" on public.quiz_error_bank;
    for v_constraint in
      select conname from pg_constraint
       where conrelid = 'public.quiz_error_bank'::regclass and contype = 'f'
    loop
      execute format('alter table public.quiz_error_bank drop constraint %I', v_constraint);
    end loop;
    alter table public.quiz_error_bank
      alter column user_id type text using user_id::text;
  end if;
end;
$$;

-- Policies in text form (recreated identically on re-run).
do $$
begin
  if to_regclass('public.quiz_error_bank') is null then
    return;
  end if;
  drop policy if exists "Users can view their own error bank" on public.quiz_error_bank;
  create policy "Users can view their own error bank"
    on public.quiz_error_bank for select using (auth.uid()::text = user_id);
  drop policy if exists "Users can insert their own error bank rows" on public.quiz_error_bank;
  create policy "Users can insert their own error bank rows"
    on public.quiz_error_bank for insert with check (auth.uid()::text = user_id);
  drop policy if exists "Users can update their own error bank rows" on public.quiz_error_bank;
  create policy "Users can update their own error bank rows"
    on public.quiz_error_bank for update
    using (auth.uid()::text = user_id) with check (auth.uid()::text = user_id);
  drop policy if exists "Users can delete their own error bank rows" on public.quiz_error_bank;
  create policy "Users can delete their own error bank rows"
    on public.quiz_error_bank for delete using (auth.uid()::text = user_id);

  -- FK to the app's own identity table, only when every stored row resolves:
  -- an orphan legacy row must not fail the whole migration.
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.quiz_error_bank'::regclass
       and conname = 'quiz_error_bank_user_uid_fk'
  ) and not exists (
    select 1 from public.quiz_error_bank b
     where not exists (select 1 from public.users u where u.uid = b.user_id)
  ) then
    alter table public.quiz_error_bank
      add constraint quiz_error_bank_user_uid_fk
      foreign key (user_id) references public.users(uid) on delete cascade;
  end if;
end;
$$;

create index if not exists quiz_error_bank_user_idx
  on public.quiz_error_bank(user_id, resolved_at, last_attempted_at desc);

-- Web invoker RPCs, text-typed. The uuid overload is dropped so PostgREST
-- resolves one function; the web sends the uid as a JSON string either way.
drop function if exists public.upsert_quiz_error_bank_item(uuid, text, text, text, jsonb, text, text);
create or replace function public.upsert_quiz_error_bank_item(
  p_user_id text,
  p_quiz_id text,
  p_quiz_title text,
  p_question_id text,
  p_question jsonb,
  p_user_answer text,
  p_correct_answer text
)
returns public.quiz_error_bank
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare result_row public.quiz_error_bank;
begin
  if auth.uid() is null or auth.uid()::text <> p_user_id then
    raise exception 'Not allowed';
  end if;
  insert into public.quiz_error_bank(user_id, quiz_id, quiz_title, question_id, question, user_answer, correct_answer)
  values(p_user_id, p_quiz_id, coalesce(p_quiz_title,''), p_question_id, p_question, coalesce(p_user_answer,''), coalesce(p_correct_answer,''))
  on conflict(user_id, quiz_id, question_id) do update set
    quiz_title = excluded.quiz_title,
    question = excluded.question,
    user_answer = excluded.user_answer,
    correct_answer = excluded.correct_answer,
    mistake_count = public.quiz_error_bank.mistake_count + 1,
    last_attempted_at = now(),
    resolved_at = null;
  select * into result_row from public.quiz_error_bank
   where user_id = p_user_id and quiz_id = p_quiz_id and question_id = p_question_id;
  return result_row;
end;
$$;
grant execute on function public.upsert_quiz_error_bank_item(text,text,text,text,jsonb,text,text) to authenticated;

create or replace function public.resolve_quiz_error_bank_item(p_id uuid)
returns void language sql security invoker set search_path = public, pg_temp as $$
  update public.quiz_error_bank set resolved_at = now()
   where id = p_id and user_id = auth.uid()::text;
$$;
grant execute on function public.resolve_quiz_error_bank_item(uuid) to authenticated;

create or replace function public.clear_resolved_quiz_error_bank()
returns void language sql security invoker set search_path = public, pg_temp as $$
  delete from public.quiz_error_bank
   where user_id = auth.uid()::text and resolved_at is not null;
$$;
grant execute on function public.clear_resolved_quiz_error_bank() to authenticated;

-- App wrappers: the actor is the uid Edge verified, never a client value.
create or replace function public.error_bank_upsert_for(
  p_actor_uid text,
  p_quiz_id text,
  p_quiz_title text,
  p_question_id text,
  p_question jsonb,
  p_user_answer text,
  p_correct_answer text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare result_row public.quiz_error_bank;
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  insert into public.quiz_error_bank(user_id, quiz_id, quiz_title, question_id, question, user_answer, correct_answer)
  values(p_actor_uid, p_quiz_id, coalesce(p_quiz_title,''), p_question_id, p_question, coalesce(p_user_answer,''), coalesce(p_correct_answer,''))
  on conflict(user_id, quiz_id, question_id) do update set
    quiz_title = excluded.quiz_title,
    question = excluded.question,
    user_answer = excluded.user_answer,
    correct_answer = excluded.correct_answer,
    mistake_count = public.quiz_error_bank.mistake_count + 1,
    last_attempted_at = now(),
    resolved_at = null;
  select * into result_row from public.quiz_error_bank
   where user_id = p_actor_uid and quiz_id = p_quiz_id and question_id = p_question_id;
  return to_jsonb(result_row);
end;
$$;

create or replace function public.error_bank_resolve_for(p_actor_uid text, p_id uuid)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  update public.quiz_error_bank set resolved_at = now()
   where id = p_id and user_id = p_actor_uid and resolved_at is null
  returning true;
$$;

create or replace function public.error_bank_clear_resolved_for(p_actor_uid text)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_count integer;
begin
  delete from public.quiz_error_bank
   where user_id = p_actor_uid and resolved_at is not null;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.error_bank_upsert_for(text,text,text,text,jsonb,text,text) from public, anon, authenticated;
revoke all on function public.error_bank_resolve_for(text, uuid) from public, anon, authenticated;
revoke all on function public.error_bank_clear_resolved_for(text) from public, anon, authenticated;
grant execute on function public.error_bank_upsert_for(text,text,text,text,jsonb,text,text) to service_role;
grant execute on function public.error_bank_resolve_for(text, uuid) to service_role;
grant execute on function public.error_bank_clear_resolved_for(text) to service_role;

-- ------------------------------------------------------------ smart review
-- Bodies copied from get_smart_review_cards / get_personal_learning_improvement
-- with the uid as a parameter instead of auth.uid(), so the app reads the
-- same aggregates the web reads.
create or replace function public.get_smart_review_cards_for(p_actor_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_cards jsonb;
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  select coalesce(jsonb_agg(row_to_json(card) order by card.accuracy asc, card.attempts desc), '[]'::jsonb)
    into v_cards
  from (
    select
      coalesce(nullif(trim(q.category), ''), 'general') as topic,
      count(*)::integer as attempts,
      round(100 * avg(c.score::numeric / nullif(c.total_questions, 0)), 1) as accuracy,
      max(c.created_at) as last_attempt_at,
      array_agg(distinct c.quiz_id order by c.quiz_id) filter (where c.quiz_id is not null) as quiz_ids
    from public.completions c
    join public.quizzes q on q.id = c.quiz_id
    where c.taker_id = p_actor_uid
      and c.total_questions > 0
      and c.created_at >= now() - interval '60 days'
    group by coalesce(nullif(trim(q.category), ''), 'general')
    having count(*) >= 1
    order by accuracy asc, attempts desc
    limit 3
  ) as card;
  return jsonb_build_object('cards', v_cards, 'window_days', 60);
end;
$$;

create or replace function public.get_personal_learning_improvement_for(p_actor_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_current_count integer;
  v_previous_count integer;
  v_current_accuracy numeric;
  v_previous_accuracy numeric;
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  select count(*)::integer, round(100 * avg(score::numeric / nullif(total_questions, 0)), 1)
    into v_current_count, v_current_accuracy
  from public.completions
  where taker_id = p_actor_uid and total_questions > 0
    and created_at >= now() - interval '28 days';
  select count(*)::integer, round(100 * avg(score::numeric / nullif(total_questions, 0)), 1)
    into v_previous_count, v_previous_accuracy
  from public.completions
  where taker_id = p_actor_uid and total_questions > 0
    and created_at >= now() - interval '56 days'
    and created_at < now() - interval '28 days';
  return jsonb_build_object(
    'current_period', jsonb_build_object('days', 28, 'completed', coalesce(v_current_count, 0), 'accuracy', coalesce(v_current_accuracy, 0)),
    'previous_period', jsonb_build_object('days', 28, 'completed', coalesce(v_previous_count, 0), 'accuracy', coalesce(v_previous_accuracy, 0)),
    'accuracy_change', coalesce(v_current_accuracy, 0) - coalesce(v_previous_accuracy, 0),
    'completion_change', coalesce(v_current_count, 0) - coalesce(v_previous_count, 0)
  );
end;
$$;

revoke all on function public.get_smart_review_cards_for(text) from public, anon, authenticated;
revoke all on function public.get_personal_learning_improvement_for(text) from public, anon, authenticated;
grant execute on function public.get_smart_review_cards_for(text) to service_role;
grant execute on function public.get_personal_learning_improvement_for(text) to service_role;

-- ------------------------------------------------------- verification badge
-- The web's set_active_verification_badge reads auth.uid(); the app's actor
-- arrives as a parameter. Eligibility (paid plan) is enforced in Edge, the
-- same gate the web picker shows; this wrapper only refuses unknown badges.
create or replace function public.set_active_verification_badge_for(
  p_actor_uid text,
  p_badge_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  if p_badge_id is not null and not exists (
    select 1 from public.verification_badges
     where id = p_badge_id and is_active = true
  ) then
    raise exception 'badge_not_available';
  end if;
  update public.users
     set active_verification_badge_id = p_badge_id, updated_at = now()
   where uid = p_actor_uid;
  return found;
end;
$$;
revoke all on function public.set_active_verification_badge_for(text, uuid) from public, anon, authenticated;
grant execute on function public.set_active_verification_badge_for(text, uuid) to service_role;

-- --------------------------------------------------------- question ratings
-- The web upserts on (user_id, quiz_id, question_id); make that conflict
-- target real on a rebuild, keeping the newest row per triple.
do $$
begin
  if to_regclass('public.question_ratings') is null then
    return;
  end if;
  delete from public.question_ratings older
   using public.question_ratings newer
   where older.user_id = newer.user_id
     and older.quiz_id = newer.quiz_id
     and older.question_id = newer.question_id
     and (older.created_at, older.id) < (newer.created_at, newer.id);
end;
$$;
create unique index if not exists question_ratings_user_quiz_question_key
  on public.question_ratings(user_id, quiz_id, question_id);

-- ------------------------------------------------------------- quiz review
-- get_quiz_review reads auth.uid(), which is null on the Edge service-role
-- path, so the app's review read can be refused even after an attempt is
-- stored. This wrapper is the same release check with the verified actor as
-- a parameter; Edge tries the original first and falls back to this.
create or replace function public.get_quiz_review_for(
  p_actor_uid text,
  p_quiz_id text,
  p_attempt_id text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_quiz public.quizzes;
  v_unlocked boolean := false;
  v_rows jsonb;
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;
  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then raise exception 'quiz_not_found' using errcode = 'P0002'; end if;
  v_unlocked :=
    v_quiz.creator_id = p_actor_uid
    or exists (
      select 1 from public.users u where u.uid = p_actor_uid and u.is_admin = true
    )
    or exists (
      select 1 from public.completions c
       where c.quiz_id = p_quiz_id and c.taker_id = p_actor_uid
    );
  if not v_unlocked then
    raise exception 'attempt_required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'question_id', k.question_id,
      'position', qq.ordinality,
      'type', k.question_type,
      'correct_index', k.correct_index,
      'correct_answer', k.correct_answer,
      'explanation', k.explanation
    ) order by qq.ordinality), '[]'::jsonb)
    into v_rows
    from private.quiz_answer_keys k
    left join lateral (
      select value, ordinality
      from jsonb_array_elements(coalesce(v_quiz.questions, '[]'::jsonb)) with ordinality
      where value ->> 'id' = k.question_id
      limit 1
    ) qq on true
   where k.quiz_id = p_quiz_id;
  return jsonb_build_object(
    'quiz_id', p_quiz_id,
    'quiz_title', v_quiz.title,
    'questions', v_rows
  );
end;
$$;
revoke all on function public.get_quiz_review_for(text, text, text) from public, anon, authenticated;
grant execute on function public.get_quiz_review_for(text, text, text) to service_role;


notify pgrst, 'reload schema';
