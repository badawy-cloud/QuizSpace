-- Parity Depth-3A for the app: the mock exam's server-side session.
--
-- WRITE-ONLY / MANUAL APPLY: the owner applies this in the Supabase SQL
-- editor, then redeploys mobile-firebase-session-v2. The Edge code
-- fail-softs around both functions (a missing RPC answers not_available and
-- the app says the exam is still being switched on), so applying late
-- degrades to one honest message, never a broken screen. Idempotent
-- throughout: safe to re-run.
--
-- Why a session table at all: the web mock exam (lib/mockExam.ts +
-- MockExamPanel) is client-side over quizzes whose payload still carries
-- correctIndex. The app never receives a key before an attempt is stored
-- (see loadQuizDetails / check_quiz_answer), so the exam the phone runs
-- must be built and scored where the keys live. mock_exam_start_for picks
-- the questions (public, auto-gradable mcq/tf, deduped by normalized text,
-- shuffled — the web pool rules), stores the pick as a private session,
-- and returns the questions without keys. mock_exam_score_for scores that
-- exact pick once and only then releases each correct index + explanation
-- for the review, the same moment the web shows them. A caller cannot
-- score questions they were never dealt, and cannot score twice.
--
-- Everything else in Depth-3A (Cosmo conversations/memory/search, knowledge
-- duel, analytics depth, teacher progress) reads and writes tables that
-- already exist through the Edge function's service role with the uid it
-- verified from the Firebase token, so no other schema change is needed.
--
-- Both functions take the member as an argument, so neither may be
-- reachable by a browser or an anon key: execute is service_role alone,
-- the same pattern as cosmo_history_for / the retention *_for wrappers.

create table if not exists private.mock_exam_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id text not null,
  subject text not null default '__all__',
  -- The dealt questions, in exam order:
  -- [{quiz_id, quiz_title, question_index, question_id}]
  items jsonb not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '3 hours',
  scored_at timestamptz
);

create index if not exists mock_exam_sessions_user_created_idx
  on private.mock_exam_sessions (user_id, created_at desc);

revoke all on private.mock_exam_sessions from public, anon, authenticated;

-- Deals one exam. p_subject is a quiz category, '__all__' for every
-- subject, or '__none__' for uncategorized — the web's ALL_SUBJECTS /
-- UNCATEGORIZED sentinels. p_count clamps to the web's 0..100 and to what
-- the pool actually holds. Returns the session id and the questions with
-- no key material (no correctIndex / correctAnswer / explanation).
create or replace function public.mock_exam_start_for(
  p_actor_uid text,
  p_subject text default '__all__',
  p_count integer default 10
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_subject text := coalesce(nullif(btrim(coalesce(p_subject, '')), ''), '__all__');
  v_count integer := greatest(0, least(coalesce(p_count, 10), 100));
  v_items jsonb;
  v_questions jsonb;
  v_session uuid;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'actor_required' using errcode = '42501';
  end if;
  if v_count = 0 then
    raise exception 'invalid_count' using errcode = '22023';
  end if;

  -- One live exam per member is plenty; stale unscored sessions go first
  -- so the table cannot grow on abandoned starts.
  delete from private.mock_exam_sessions
   where user_id = p_actor_uid
     and scored_at is null
     and expires_at <= now();

  with pool as (
    select
      q.id as quiz_id,
      q.title as quiz_title,
      (ord - 1)::integer as question_index,
      qq.value ->> 'id' as question_id,
      qq.value as question,
      lower(regexp_replace(btrim(coalesce(qq.value ->> 'text', qq.value ->> 'question', '')), '\s+', ' ', 'g')) as fingerprint
    from public.quizzes q
    cross join lateral jsonb_array_elements(
      case when jsonb_typeof(q.questions) = 'array' then q.questions else '[]'::jsonb end
    ) with ordinality as qq(value, ord)
    where coalesce(q.distribution_routing, 'public') = 'public'
      and q.id not like 'daily-%'
      and (
        v_subject = '__all__'
        or (v_subject = '__none__' and coalesce(btrim(q.category), '') = '')
        or btrim(coalesce(q.category, '')) = v_subject
      )
      and coalesce(nullif(qq.value ->> 'type', ''), 'mcq') in ('mcq', 'tf')
      and btrim(coalesce(qq.value ->> 'text', qq.value ->> 'question', '')) <> ''
      and jsonb_typeof(qq.value -> 'options') = 'array'
      and jsonb_array_length(qq.value -> 'options') between 2 and 8
      -- Every option must be a non-blank string: the app drops blank
      -- options when drawing, which would shift the key's index.
      and not exists (
        select 1
          from jsonb_array_elements(qq.value -> 'options') as opt(value)
         where jsonb_typeof(opt.value) <> 'string'
            or btrim(opt.value #>> '{}') = ''
      )
      -- Only questions the private key can actually score are dealt, and
      -- the key must point inside the options the app will draw.
      and exists (
        select 1 from private.quiz_answer_keys k
         where k.quiz_id = q.id
           and k.question_id = qq.value ->> 'id'
           and k.correct_index is not null
           and k.correct_index < jsonb_array_length(qq.value -> 'options')
      )
  ),
  deduped as (
    select distinct on (fingerprint) *
      from pool
     order by fingerprint, quiz_id, question_index
  ),
  dealt as (
    select * from deduped order by random() limit v_count
  )
  select
    coalesce(jsonb_agg(
      jsonb_build_object(
        'quiz_id', quiz_id,
        'quiz_title', quiz_title,
        'question_index', question_index,
        'question_id', question_id
      ) order by dealt_order
    ), '[]'::jsonb),
    coalesce(jsonb_agg(
      jsonb_build_object(
        'key', quiz_id || ':' || coalesce(question_id, question_index::text),
        'quiz_id', quiz_id,
        'quiz_title', quiz_title,
        'question_index', question_index,
        'text', coalesce(question ->> 'text', question ->> 'question', ''),
        'type', coalesce(nullif(question ->> 'type', ''), 'mcq'),
        'options', question -> 'options'
      ) order by dealt_order
    ), '[]'::jsonb)
  into v_items, v_questions
  from (
    select *, row_number() over () as dealt_order from dealt
  ) ordered;

  if jsonb_array_length(v_items) = 0 then
    raise exception 'mock_pool_empty' using errcode = 'P0002';
  end if;

  insert into private.mock_exam_sessions (user_id, subject, items)
  values (p_actor_uid, v_subject, v_items)
  returning id into v_session;

  return jsonb_build_object(
    'session_id', v_session,
    'subject', v_subject,
    'questions', v_questions
  );
end;
$$;

-- Scores the dealt exam once. p_answers aligns with the dealt order: a
-- selected option index, or null / -1 for unanswered. The result mirrors
-- the web's scoreMockExam (total/correct/wrong/unanswered/percent) plus a
-- per-question review whose correct index and explanation are released
-- only now that the exam is finished.
create or replace function public.mock_exam_score_for(
  p_actor_uid text,
  p_session_id uuid,
  p_answers jsonb
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_session private.mock_exam_sessions%rowtype;
  v_total integer;
  v_correct integer := 0;
  v_unanswered integer := 0;
  v_review jsonb := '[]'::jsonb;
  v_item jsonb;
  v_index integer;
  v_picked integer;
  v_key integer;
  v_explanation text;
  v_is_correct boolean;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'actor_required' using errcode = '42501';
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'array' then
    raise exception 'invalid_answers' using errcode = '22023';
  end if;

  select * into v_session
    from private.mock_exam_sessions
   where id = p_session_id
     and user_id = p_actor_uid
   for update;
  if not found then
    raise exception 'mock_session_not_found' using errcode = 'P0002';
  end if;
  if v_session.scored_at is not null then
    raise exception 'mock_session_scored' using errcode = '55000';
  end if;
  if v_session.expires_at <= now() then
    raise exception 'mock_session_expired' using errcode = '55000';
  end if;

  v_total := jsonb_array_length(v_session.items);
  if jsonb_array_length(p_answers) > v_total then
    raise exception 'invalid_answers' using errcode = '22023';
  end if;

  for v_index in 0 .. v_total - 1 loop
    v_item := v_session.items -> v_index;
    v_picked := case
      when jsonb_typeof(p_answers -> v_index) = 'number'
        then (p_answers ->> v_index)::integer
      else -1
    end;
    if v_picked < 0 then
      v_picked := -1;
      v_unanswered := v_unanswered + 1;
    end if;

    select k.correct_index into v_key
      from private.quiz_answer_keys k
     where k.quiz_id = v_item ->> 'quiz_id'
       and k.question_id = v_item ->> 'question_id';

    select coalesce(qq.value ->> 'explanation', '') into v_explanation
      from public.quizzes q
      cross join lateral jsonb_array_elements(
        case when jsonb_typeof(q.questions) = 'array' then q.questions else '[]'::jsonb end
      ) as qq(value)
     where q.id = v_item ->> 'quiz_id'
       and qq.value ->> 'id' = v_item ->> 'question_id'
     limit 1;

    v_is_correct := v_key is not null and v_picked = v_key;
    if v_is_correct then
      v_correct := v_correct + 1;
    end if;

    v_review := v_review || jsonb_build_object(
      'correct', v_is_correct,
      'picked_index', v_picked,
      'correct_index', v_key,
      'explanation', coalesce(v_explanation, '')
    );
  end loop;

  update private.mock_exam_sessions
     set scored_at = now()
   where id = v_session.id;

  return jsonb_build_object(
    'total', v_total,
    'correct', v_correct,
    'wrong', v_total - v_correct - v_unanswered,
    'unanswered', v_unanswered,
    'percent', case when v_total = 0 then 0
                    else round(v_correct::numeric * 100 / v_total)::integer end,
    'review', v_review
  );
end;
$$;

revoke all on function public.mock_exam_start_for(text, text, integer) from public, anon, authenticated;
revoke all on function public.mock_exam_score_for(text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.mock_exam_start_for(text, text, integer) to service_role;
grant execute on function public.mock_exam_score_for(text, uuid, jsonb) to service_role;

notify pgrst, 'reload schema';
