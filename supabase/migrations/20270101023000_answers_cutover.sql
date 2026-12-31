-- ANSWERS CUTOVER (Youssef, 31 Dec 2026: half-hour fixes + full
-- manager/developer; rollback plan in docs/answers-cutover-rollback.md,
-- written before this ran).
--
-- Census 2027-01-01 (run 53051879556, read-only): 119 quizzes, 5,247
-- questions, every stored question still carrying its answer fields in
-- public.quizzes.questions, and `authenticated` holding SELECT on that
-- column under a quizzes_read policy of "any signed-in member". So any
-- registered member could read every quiz's questions AND answers in one
-- PostgREST call (GET /rest/v1/quizzes?select=questions). Anon already
-- could not. private.quiz_answer_keys already holds all 5,247 keys.
--
-- This closes that read while keeping the answers-once-at-entry design
-- (Youssef, 20 + 28 Dec): the solver still gets the entered quiz's
-- answers once, in the offline pack, for instant local verdicts and
-- offline solving, and the server still re-grades the stored attempt.
-- What changes is scope: one entered quiz through a visibility-checked
-- RPC, never the whole table through the column.
--
--   1. get_quiz_entry(p_quiz_id): one quiz, keyless, for whoever may
--      enter it (public for anyone incl. guests; classroom for its
--      students/creator; private for owner/admin). Owner/admin receive
--      their key merged from the private table, as the edit path needs.
--   2. get_quiz_offline_pack: same visibility rule (classroom members
--      and admins were refused before, so a class quiz could not be
--      packed or solved offline), actor guard from 31 Dec kept.
--   3. get_owned_quiz_with_answers: admin as well as owner.
--   4. get_quiz_play: same public-only keyless payload, now stripping
--      answerExplanation too.
--   5. Web mock exam: mock_exam_subjects/start/score wrap the app's
--      server-dealt session (mock_exam_*_for), so the web stops reading
--      every public quiz's questions to build its pool. The dealt pool
--      also gains the catalog rule (visibility public, no classroom),
--      and scoring reads the explanation from the private key.
--   6. quizzes_read tightens to public / owner / admin / classroom
--      member, so a private or classroom row's metadata stops leaking
--      to every member too.
--   7. SELECT on the questions column is revoked from authenticated
--      (anon never had it); every other column is granted explicitly,
--      including visibility/cover_url which anon was missing (the guest
--      catalog filters on visibility). INSERT/UPDATE stay: creating and
--      editing your own quiz still writes the payload, and the capture
--      trigger still moves the key into the private table.
--   8. Block A of 20261213100000 finally lands: the strip marker plus a
--      rewrite of every row, so the stored payload itself no longer
--      carries answers (defense in depth behind the grant). Its Block C
--      blockers are gone: classroom members have an entry RPC (1) and
--      the mock exam no longer bulk-reads (5). The web/app clients in
--      the same commit as this file no longer select the column.
--
-- One transaction with pre/post counts: if anything does not add up the
-- whole cutover rolls back and nothing changes. Idempotent: re-running
-- re-asserts the same state (the strip rewrite is a no-op once the
-- stored payloads are clean, via the capture trigger's early return).

BEGIN;

-- Who may enter a quiz. Public, non-classroom quizzes are open to
-- everyone (guests included, as today). Everything else is the maker,
-- an admin, or a member of the quiz's classroom.
CREATE OR REPLACE FUNCTION private.quiz_can_enter(
  p_creator_id text,
  p_distribution_routing text,
  p_classroom_id text,
  p_actor_uid text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
  SELECT CASE
    WHEN coalesce(p_distribution_routing, 'public') = 'public'
         AND p_classroom_id IS NULL THEN true
    WHEN p_actor_uid IS NULL OR btrim(p_actor_uid) = '' THEN false
    WHEN p_creator_id = p_actor_uid THEN true
    WHEN EXISTS (SELECT 1 FROM public.users u
                  WHERE u.uid = p_actor_uid AND u.is_admin) THEN true
    WHEN p_classroom_id IS NOT NULL AND (
           EXISTS (SELECT 1 FROM public.classroom_students s
                    WHERE s.class_id = p_classroom_id
                      AND s.student_id = p_actor_uid)
           OR EXISTS (SELECT 1 FROM public.classrooms c
                       WHERE c.id = p_classroom_id
                         AND c.created_by = p_actor_uid)
         ) THEN true
    ELSE false
  END;
$$;
REVOKE ALL ON FUNCTION private.quiz_can_enter(text, text, text, text)
  FROM PUBLIC, anon, authenticated;

-- The same rule for the RLS policy, keyed off the caller's own uid.
-- It only ever answers about the caller, so it leaks nothing about
-- anyone else.
CREATE OR REPLACE FUNCTION public.quiz_row_visible(
  p_creator_id text,
  p_distribution_routing text,
  p_classroom_id text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
  SELECT private.quiz_can_enter(
    p_creator_id, p_distribution_routing, p_classroom_id, auth.uid()::text);
$$;
REVOKE ALL ON FUNCTION public.quiz_row_visible(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.quiz_row_visible(text, text, text)
  TO anon, authenticated;

-- One quiz's questions, with the key merged from the private table or
-- stripped out entirely. The stored payload is never trusted to be
-- keyless: answer fields are removed first, then the key (if asked
-- for) comes only from private.quiz_answer_keys.
CREATE OR REPLACE FUNCTION private.quiz_questions_payload(
  p_quiz_id text,
  p_with_answers boolean
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
  SELECT coalesce(jsonb_agg(
           (e.value
              - 'correctIndex' - 'correct_index'
              - 'correctAnswer' - 'correct_answer'
              - 'explanation' - 'answerExplanation' - 'answer_explanation')
           || CASE WHEN p_with_answers
                   THEN jsonb_strip_nulls(jsonb_build_object(
                          'correctIndex', k.correct_index,
                          'correctAnswer', k.correct_answer,
                          'explanation', k.explanation))
                   ELSE '{}'::jsonb END
           ORDER BY e.ordinality), '[]'::jsonb)
    FROM public.quizzes q
    CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(q.questions) = 'array'
           THEN q.questions ELSE '[]'::jsonb END
    ) WITH ORDINALITY AS e(value, ordinality)
    LEFT JOIN private.quiz_answer_keys k
      ON k.quiz_id = q.id
     AND k.question_id = e.value ->> 'id'
   WHERE q.id = p_quiz_id;
$$;
REVOKE ALL ON FUNCTION private.quiz_questions_payload(text, boolean)
  FROM PUBLIC, anon, authenticated;

-- The entry payload: one quiz for whoever may enter it. Keyless for a
-- solver; the maker and admins get their key (edit/export). A quiz the
-- caller may not enter answers exactly like a missing one.
CREATE OR REPLACE FUNCTION public.get_quiz_entry(p_quiz_id text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_row public.quizzes%ROWTYPE;
  v_actor text := auth.uid()::text;
  v_with_answers boolean;
BEGIN
  IF p_quiz_id IS NULL OR btrim(p_quiz_id) = '' OR p_quiz_id LIKE 'daily-%' THEN
    RETURN NULL;
  END IF;
  SELECT * INTO v_row FROM public.quizzes q WHERE q.id = p_quiz_id;
  IF NOT FOUND
     OR NOT private.quiz_can_enter(
          v_row.creator_id, v_row.distribution_routing,
          v_row.classroom_id, v_actor) THEN
    RETURN NULL;
  END IF;
  v_with_answers := v_actor IS NOT NULL AND (
    v_row.creator_id = v_actor
    OR EXISTS (SELECT 1 FROM public.users u
                WHERE u.uid = v_actor AND u.is_admin));
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'questions', private.quiz_questions_payload(v_row.id, v_with_answers));
END;
$function$;
REVOKE ALL ON FUNCTION public.get_quiz_entry(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_quiz_entry(text) TO anon, authenticated;

-- Public-only keyless payload, unchanged contract, fuller strip.
CREATE OR REPLACE FUNCTION public.get_quiz_play(p_quiz_id text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_row public.quizzes%ROWTYPE;
BEGIN
  IF p_quiz_id IS NULL OR btrim(p_quiz_id) = '' OR p_quiz_id LIKE 'daily-%' THEN
    RETURN NULL;
  END IF;
  SELECT * INTO v_row FROM public.quizzes q WHERE q.id = p_quiz_id;
  IF NOT FOUND
     OR coalesce(v_row.distribution_routing, 'public') <> 'public'
     OR v_row.classroom_id IS NOT NULL THEN
    RETURN NULL;
  END IF;
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'questions', private.quiz_questions_payload(v_row.id, false));
END;
$function$;
REVOKE ALL ON FUNCTION public.get_quiz_play(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_quiz_play(text) TO anon, authenticated;

-- The answers-once pack: the entered quiz with its key, for a member
-- who may enter it. Same actor guard as 31 Dec (only the service role
-- may name the actor, for the app's edge function).
CREATE OR REPLACE FUNCTION public.get_quiz_offline_pack(
  p_quiz_id text,
  p_actor_uid text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_row public.quizzes%ROWTYPE;
  v_actor text;
BEGIN
  IF p_quiz_id IS NULL OR btrim(p_quiz_id) = '' OR p_quiz_id LIKE 'daily-%' THEN
    RETURN NULL;
  END IF;
  IF coalesce(auth.role(), '') = 'service_role' THEN
    v_actor := coalesce(nullif(btrim(coalesce(p_actor_uid, '')), ''),
                        auth.uid()::text);
  ELSE
    IF p_actor_uid IS NOT NULL THEN
      RAISE EXCEPTION 'actor_not_allowed' USING ERRCODE = '42501';
    END IF;
    v_actor := auth.uid()::text;
  END IF;
  IF v_actor IS NULL THEN
    RETURN NULL;
  END IF;
  SELECT * INTO v_row FROM public.quizzes q WHERE q.id = p_quiz_id;
  IF NOT FOUND
     OR NOT private.quiz_can_enter(
          v_row.creator_id, v_row.distribution_routing,
          v_row.classroom_id, v_actor) THEN
    RETURN NULL;
  END IF;
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'questions', private.quiz_questions_payload(v_row.id, true));
END;
$function$;
REVOKE ALL ON FUNCTION public.get_quiz_offline_pack(text, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_quiz_offline_pack(text, text)
  TO authenticated, service_role;

-- Owner (now also admin) edit/export payload with the key.
CREATE OR REPLACE FUNCTION public.get_owned_quiz_with_answers(p_quiz_id text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_row public.quizzes%ROWTYPE;
  v_actor text := auth.uid()::text;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_row FROM public.quizzes q WHERE q.id = p_quiz_id;
  IF NOT FOUND
     OR (v_row.creator_id IS DISTINCT FROM v_actor
         AND NOT EXISTS (SELECT 1 FROM public.users u
                          WHERE u.uid = v_actor AND u.is_admin)) THEN
    RAISE EXCEPTION 'Quiz not found or not owned' USING ERRCODE = '42501';
  END IF;
  RETURN to_jsonb(v_row) || jsonb_build_object(
    'questions', private.quiz_questions_payload(v_row.id, true));
END;
$function$;
REVOKE ALL ON FUNCTION public.get_owned_quiz_with_answers(text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_owned_quiz_with_answers(text)
  TO authenticated;


-- The app's mock session functions, re-asserted with the catalog
-- pool rule and the private-key explanation (see header point 5).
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
      and q.visibility = 'public'
      and q.classroom_id is null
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

    select coalesce(k.explanation, '') into v_explanation
      from private.quiz_answer_keys k
     where k.quiz_id = v_item ->> 'quiz_id'
       and k.question_id = v_item ->> 'question_id';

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

-- Web mock exam, server-dealt like the app's. Subjects are counted
-- from the same pool the dealer draws from; start/score delegate to
-- the *_for session functions with the caller's own uid, capped at
-- the app's 30 starts an hour so the web door cannot be walked faster
-- than the phone's.
CREATE OR REPLACE FUNCTION public.mock_exam_subjects()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $$
  WITH pool AS (
    SELECT
      q.id AS quiz_id,
      coalesce(nullif(btrim(q.category), ''), '__none__') AS subject,
      lower(regexp_replace(
        btrim(coalesce(qq.value ->> 'text', qq.value ->> 'question', '')),
        '\s+', ' ', 'g')) AS fingerprint
    FROM public.quizzes q
    CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(q.questions) = 'array'
           THEN q.questions ELSE '[]'::jsonb END
    ) AS qq(value)
    WHERE coalesce(q.distribution_routing, 'public') = 'public'
      AND q.visibility = 'public'
      AND q.classroom_id IS NULL
      AND q.id NOT LIKE 'daily-%'
      AND coalesce(nullif(qq.value ->> 'type', ''), 'mcq') IN ('mcq', 'tf')
      AND btrim(coalesce(qq.value ->> 'text', qq.value ->> 'question', '')) <> ''
      AND jsonb_typeof(qq.value -> 'options') = 'array'
      AND jsonb_array_length(qq.value -> 'options') BETWEEN 2 AND 8
      AND NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements(qq.value -> 'options') AS opt(value)
         WHERE jsonb_typeof(opt.value) <> 'string'
            OR btrim(opt.value #>> '{}') = '')
      AND EXISTS (
        SELECT 1 FROM private.quiz_answer_keys k
         WHERE k.quiz_id = q.id
           AND k.question_id = qq.value ->> 'id'
           AND k.correct_index IS NOT NULL
           AND k.correct_index < jsonb_array_length(qq.value -> 'options'))
  ),
  per_subject AS (
    SELECT subject,
           count(DISTINCT quiz_id) AS quiz_count,
           count(DISTINCT fingerprint) AS question_count
      FROM pool GROUP BY subject
  )
  SELECT jsonb_build_object(
    'subjects', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
               'subject', subject,
               'quiz_count', quiz_count,
               'question_count', question_count)
             ORDER BY question_count DESC)
        FROM per_subject WHERE question_count > 0), '[]'::jsonb),
    'all_question_count', (SELECT count(DISTINCT fingerprint) FROM pool));
$$;
REVOKE ALL ON FUNCTION public.mock_exam_subjects() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mock_exam_subjects() TO authenticated;

CREATE OR REPLACE FUNCTION public.mock_exam_start(
  p_subject text DEFAULT '__all__',
  p_count integer DEFAULT 10
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_actor text := auth.uid()::text;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  IF (SELECT count(*) FROM private.mock_exam_sessions s
       WHERE s.user_id = v_actor
         AND s.created_at > now() - interval '1 hour') >= 30 THEN
    RAISE EXCEPTION 'mock_rate_limited' USING ERRCODE = '42900';
  END IF;
  RETURN public.mock_exam_start_for(v_actor, p_subject, p_count);
END;
$function$;
REVOKE ALL ON FUNCTION public.mock_exam_start(text, integer)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mock_exam_start(text, integer)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.mock_exam_score(
  p_session_id uuid,
  p_answers jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, private, pg_temp
AS $function$
DECLARE
  v_actor text := auth.uid()::text;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'not_signed_in' USING ERRCODE = '42501';
  END IF;
  RETURN public.mock_exam_score_for(v_actor, p_session_id, p_answers);
END;
$function$;
REVOKE ALL ON FUNCTION public.mock_exam_score(uuid, jsonb)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mock_exam_score(uuid, jsonb)
  TO authenticated;

-- Row visibility: public, or the maker's, an admin's, or a classroom
-- member's. The guest exclusion of one legacy row is kept as it was.
DROP POLICY IF EXISTS quizzes_read ON public.quizzes;
CREATE POLICY quizzes_read ON public.quizzes
  FOR SELECT TO public
  USING (
    public.quiz_row_visible(creator_id, distribution_routing, classroom_id)
    AND (auth.uid() IS NOT NULL OR id <> 'quiz-k34qk2edw'::text)
  );

-- The column close. Table-level SELECT goes; every column except
-- questions is granted back explicitly. INSERT/UPDATE/DELETE are
-- untouched (own-row RLS still governs them).
REVOKE SELECT ON TABLE public.quizzes FROM PUBLIC, anon, authenticated;
REVOKE SELECT (questions) ON TABLE public.quizzes
  FROM PUBLIC, anon, authenticated;
GRANT SELECT (
  id, title, description, creator_id, creator_name, total_plays,
  avg_rating, ratings_count, time_limit, category, distribution_routing,
  classroom_id, created_at, creator_badge_tier, creator_badge_color,
  creator_name_color, essay_grading_mode, question_count, tags,
  category_source, classified_at, classification_attempts,
  classification_error, visibility, cover_url
) ON TABLE public.quizzes TO anon, authenticated;

-- Pre-strip counts, and the two shapes that would make the strip lossy.
CREATE TEMP TABLE answers_cutover_before ON COMMIT DROP AS
SELECT
  (SELECT count(*) FROM public.quizzes q,
     jsonb_array_elements(q.questions) e) AS questions_total,
  (SELECT count(*) FROM private.quiz_answer_keys) AS keys_total,
  (SELECT count(*) FROM private.quiz_answer_keys k
    WHERE k.correct_index IS NOT NULL) AS objective_keyed,
  (SELECT count(*) FROM private.quiz_answer_keys k
    WHERE coalesce(btrim(k.correct_answer), '') <> '') AS with_model_answer,
  (SELECT count(*) FROM public.quizzes q,
     jsonb_array_elements(q.questions) e
    WHERE coalesce(e.value ->> 'id', '') = '') AS missing_ids,
  (SELECT count(*) FROM (
     SELECT q.id, e.value ->> 'id' AS qid
       FROM public.quizzes q, jsonb_array_elements(q.questions) e
      GROUP BY 1, 2 HAVING count(*) > 1) d) AS duplicate_ids;

DO $do$
DECLARE
  v_before answers_cutover_before%ROWTYPE;
BEGIN
  SELECT * INTO v_before FROM answers_cutover_before;
  IF v_before.missing_ids > 0 OR v_before.duplicate_ids > 0 THEN
    RAISE EXCEPTION
      'answers cutover refused: % questions without id, % duplicate ids',
      v_before.missing_ids, v_before.duplicate_ids;
  END IF;
  IF v_before.keys_total < v_before.questions_total THEN
    RAISE EXCEPTION
      'answers cutover refused: % private keys for % questions',
      v_before.keys_total, v_before.questions_total;
  END IF;
END;
$do$;

-- Block A: the marker and the rewrite land together. The capture
-- trigger writes each key into the private table (already there) and
-- only then takes the answer fields out of the stored payload.
CREATE TABLE IF NOT EXISTS private.quiz_answer_key_cutover (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  created_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO private.quiz_answer_key_cutover (id) VALUES (true)
  ON CONFLICT DO NOTHING;
REVOKE ALL ON TABLE private.quiz_answer_key_cutover
  FROM PUBLIC, anon, authenticated;

UPDATE public.quizzes SET questions = questions;

DO $do$
DECLARE
  v_before answers_cutover_before%ROWTYPE;
  v_stored integer;
  v_questions integer;
  v_keys integer;
  v_objective integer;
  v_model integer;
BEGIN
  SELECT * INTO v_before FROM answers_cutover_before;
  SELECT count(*) INTO v_stored
    FROM public.quizzes q, jsonb_array_elements(q.questions) e
   WHERE e.value ?| ARRAY['correctIndex','correct_index','correctAnswer',
                          'correct_answer','explanation',
                          'answerExplanation','answer_explanation'];
  SELECT count(*) INTO v_questions
    FROM public.quizzes q, jsonb_array_elements(q.questions) e;
  SELECT count(*) INTO v_keys FROM private.quiz_answer_keys;
  SELECT count(*) INTO v_objective FROM private.quiz_answer_keys k
   WHERE k.correct_index IS NOT NULL;
  SELECT count(*) INTO v_model FROM private.quiz_answer_keys k
   WHERE coalesce(btrim(k.correct_answer), '') <> '';

  IF v_stored <> 0 THEN
    RAISE EXCEPTION 'answers cutover incomplete: % answer fields still stored',
      v_stored;
  END IF;
  IF v_questions <> v_before.questions_total
     OR v_keys <> v_before.keys_total
     OR v_objective < v_before.objective_keyed
     OR v_model < v_before.with_model_answer THEN
    RAISE EXCEPTION
      'answers cutover changed the key set: questions % -> %, keys % -> %, objective % -> %, model % -> %',
      v_before.questions_total, v_questions, v_before.keys_total, v_keys,
      v_before.objective_keyed, v_objective,
      v_before.with_model_answer, v_model;
  END IF;
  IF has_column_privilege('authenticated', 'public.quizzes',
                          'questions', 'select')
     OR has_column_privilege('anon', 'public.quizzes',
                             'questions', 'select') THEN
    RAISE EXCEPTION 'answers cutover incomplete: questions column still readable';
  END IF;
  RAISE NOTICE
    'answers cutover ok: % questions, 0 stored answer fields, % private keys',
    v_questions, v_keys;
END;
$do$;

NOTIFY pgrst, 'reload schema';

COMMIT;
