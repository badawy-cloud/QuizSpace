-- The payload a player is served: the quiz row the site already shows, with every answer taken out.
--
-- public.quizzes.questions is one jsonb column that holds the question text and its answer
-- together, so a caller who may read the column gets the answer key with it. Column grants are
-- the only lever Postgres offers here, and revoking the column also takes the questions away.
-- This function is the way to serve a player without the answers: it returns the same row with
-- correctIndex, correctAnswer and explanation removed from every question.
--
-- Public quizzes only. A private or classroom quiz answers exactly like a quiz that does not
-- exist, so a stranger cannot use it to discover that one exists. Signed-in users keep their
-- current read path until the strip lands; this is for the guest path and for that cutover.
--
-- Additive: nothing calls it until the client is deployed, and the client falls back to the
-- table read when it is absent, so deploy order does not matter.

CREATE OR REPLACE FUNCTION public.get_quiz_play(p_quiz_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
  v_row public.quizzes%ROWTYPE;
  v_stripped jsonb := '[]'::jsonb;
  v_question jsonb;
begin
  if p_quiz_id is null or btrim(p_quiz_id) = '' or p_quiz_id like 'daily-%' then
    return null;
  end if;

  select * into v_row from public.quizzes q where q.id = p_quiz_id;

  -- Missing, non-public and classroom-only quizzes all answer the same way on purpose.
  if not found
     or coalesce(v_row.distribution_routing, 'public') <> 'public'
     or v_row.classroom_id is not null then
    return null;
  end if;

  for v_question in
    select value from jsonb_array_elements(coalesce(v_row.questions, '[]'::jsonb))
  loop
    v_stripped := v_stripped || jsonb_build_array(
      v_question - 'correctIndex' - 'correctAnswer' - 'correct_answer' - 'explanation'
    );
  end loop;

  return to_jsonb(v_row) || jsonb_build_object('questions', v_stripped);
end;
$function$;

REVOKE ALL ON FUNCTION public.get_quiz_play(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_quiz_play(text) TO anon, authenticated;
