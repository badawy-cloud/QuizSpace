-- حزمة الاختبار للأوفلاين (طلب يوسف، 2026-12-20):
-- «الإجابات تتسحب من قاعدة البيانات أول ما المستخدم يدخل الاختبار،
-- عشان ممكن يحل بعدين أو أوفلاين».
--
-- تنبيه التطبيق اليدوي: ملفات supabase/migrations لا تُطبق تلقائياً عند
-- النشر. على يوسف فتح Supabase Dashboard ثم SQL Editor ولصق هذا الملف
-- كاملاً وتشغيله مرة واحدة. حتى يُطبق، العميل يفشل بهدوء: الاختبار
-- يُحفظ على الجهاز بدون مفتاح، فيُفتح ويُحل أوفلاين لكن التصحيح
-- الفوري ينتظر عودة الاتصال (والتطبيق يقرأ المفتاح من عمود الأسئلة
-- كبديل مؤقت للاختبارات القديمة).
--
-- المقايضة مذكورة بصراحة: مفتاح إجابة على جهاز المستخدم يمكن قراءته
-- ممن يمسك الجهاز. النطاق أضيق ما يمكن: اختبار واحد دخل عليه العضو
-- فعلاً، بنفس قاعدة ظهور get_quiz_play (عام، أو اختبار العضو نفسه)،
-- وللأعضاء المسجلين فقط — الزائر لا يأخذ حزمة. المحاولة المحفوظة
-- تُصحح هنا على السيرفر عند المزامنة كما هي؛ المفتاح على الجهاز
-- للتلوين الفوري والدرجة المؤقتة فقط. التشغيل مرتين آمن.

CREATE OR REPLACE FUNCTION public.get_quiz_offline_pack(
  p_quiz_id text,
  p_actor_uid text DEFAULT NULL
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private', 'pg_temp'
AS $function$
declare
  v_row public.quizzes%ROWTYPE;
  v_actor text;
  v_questions jsonb := '[]'::jsonb;
  v_question jsonb;
  v_key private.quiz_answer_keys%ROWTYPE;
begin
  if p_quiz_id is null or btrim(p_quiz_id) = '' or p_quiz_id like 'daily-%' then
    return null;
  end if;

  -- The web calls with its own session; the app's edge function calls
  -- with the service role and names the verified member explicitly.
  v_actor := coalesce(nullif(btrim(coalesce(p_actor_uid, '')), ''), auth.uid()::text);
  if v_actor is null then
    return null;
  end if;

  select * into v_row from public.quizzes q where q.id = p_quiz_id;

  -- Missing, non-public (for anyone but the maker) and classroom-only
  -- quizzes all answer the same way on purpose, like get_quiz_play.
  if not found
     or v_row.classroom_id is not null
     or (coalesce(v_row.distribution_routing, 'public') <> 'public'
         and v_row.creator_id is distinct from v_actor) then
    return null;
  end if;

  for v_question in
    select value from jsonb_array_elements(coalesce(v_row.questions, '[]'::jsonb))
  loop
    select * into v_key
      from private.quiz_answer_keys k
     where k.quiz_id = v_row.id
       and k.question_id = nullif(btrim(v_question->>'id'), '');
    if found then
      v_question := v_question
        || jsonb_build_object(
             'correctIndex', v_key.correct_index,
             'correctAnswer', coalesce(v_key.correct_answer, ''),
             'explanation', coalesce(v_key.explanation, '')
           );
    end if;
    v_questions := v_questions || jsonb_build_array(v_question);
  end loop;

  return to_jsonb(v_row) || jsonb_build_object('questions', v_questions);
end;
$function$;

REVOKE ALL ON FUNCTION public.get_quiz_offline_pack(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_quiz_offline_pack(text, text) TO authenticated, service_role;
