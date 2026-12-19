-- Institution owners/managers can see (read-only) every classroom and its roster that belongs
-- to their institution, not only the classes they created. Teachers still see only their own.
DROP POLICY IF EXISTS classrooms_read ON public.classrooms;
CREATE POLICY classrooms_read ON public.classrooms FOR SELECT USING (
  created_by = auth.uid()::text
  OR public.is_classroom_student_member(classrooms.id, auth.uid()::text)
  OR (classrooms.institution_id IS NOT NULL AND public.is_institution_manager(classrooms.institution_id))
  OR EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.uid = auth.uid()::text AND u.is_admin = true
  )
);

CREATE OR REPLACE FUNCTION public.is_institution_classroom_manager(p_class_id text)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.classrooms c
    WHERE c.id = p_class_id
      AND c.institution_id IS NOT NULL
      AND public.is_institution_manager(c.institution_id)
  );
$$;
REVOKE ALL ON FUNCTION public.is_institution_classroom_manager(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_institution_classroom_manager(text) TO authenticated;

DROP POLICY IF EXISTS classroom_students_read ON public.classroom_students;
CREATE POLICY classroom_students_read ON public.classroom_students FOR SELECT USING (
  student_id = auth.uid()::text
  OR public.is_classroom_owner(classroom_students.class_id, auth.uid()::text)
  OR public.is_institution_classroom_manager(classroom_students.class_id)
  OR EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.uid = auth.uid()::text AND u.is_admin = true
  )
);
