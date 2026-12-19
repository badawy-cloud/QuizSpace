import { useCallback, useEffect, useMemo, useState } from 'react';
import { AlertTriangle, CheckCircle2, Loader2, Save, Search, ShieldQuestion } from 'lucide-react';
import { supabase } from '../lib/supabaseClient';

type Props = { isAr: boolean };

type AuditQuestion = {
  question_id: string;
  position: number;
  type: string;
  text: string;
  options: string[];
  has_key: boolean;
  correct_index: number | null;
};

type Audit = {
  quiz_id: string;
  title: string;
  description: string | null;
  category: string | null;
  time_limit: number | null;
  questions: AuditQuestion[];
  problem_count: number;
};

type ProblemRow = {
  quiz_id: string;
  quiz_title: string;
  question_id: string;
  position: number;
  type: string;
  text: string;
  options: string[];
};

type QuizRow = { id: string; title: string; question_count: number | null };

type DraftQuestion = {
  question_id: string;
  text: string;
  type: string;
  options: string[];
  correctIndex: number;
};

/**
 * Super-admin quiz editor.
 *
 * Editing goes through the server function, never a direct table write, and
 * every save is checked against the server's own answer keys: a question whose
 * key the resolver could not find is shown as a problem to fix rather than
 * being saved silently.
 */
export default function AdminQuizEditorPanel({ isAr }: Props) {
  const [problems, setProblems] = useState<ProblemRow[]>([]);
  const [quizzes, setQuizzes] = useState<QuizRow[]>([]);
  const [query, setQuery] = useState('');
  const [loading, setLoading] = useState(true);
  const [audit, setAudit] = useState<Audit | null>(null);
  const [auditBusy, setAuditBusy] = useState(false);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState<{ ok: boolean; text: string } | null>(null);

  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [category, setCategory] = useState('');
  const [timeLimit, setTimeLimit] = useState('0');
  const [draft, setDraft] = useState<DraftQuestion[]>([]);

  const loadProblems = useCallback(async () => {
    const { data, error } = await supabase.rpc('admin_quiz_key_problems', { p_limit: 50 });
    if (error) throw error;
    const rows = Array.isArray(data) ? (data as ProblemRow[]) : [];
    setProblems(rows);
    return rows;
  }, []);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const [{ data: quizRows, error: quizError }] = await Promise.all([
        supabase.from('quizzes').select('id,title,question_count').order('created_at', { ascending: false }).limit(300),
      ]);
      if (quizError) throw quizError;
      setQuizzes((quizRows ?? []) as QuizRow[]);
      await loadProblems();
    } catch {
      setNotice({ ok: false, text: isAr ? 'تعذر تحميل قائمة الاختبارات.' : 'Unable to load the quiz list.' });
    } finally {
      setLoading(false);
    }
  }, [isAr, loadProblems]);

  useEffect(() => {
    void load();
  }, [load]);

  const openQuiz = useCallback(
    async (quizId: string) => {
      setAuditBusy(true);
      setNotice(null);
      try {
        const { data, error } = await supabase.rpc('admin_quiz_key_audit', { p_quiz_id: quizId });
        if (error) throw error;
        const next = data as Audit;
        setAudit(next);
        setTitle(next.title ?? '');
        setDescription(next.description ?? '');
        setCategory(next.category ?? '');
        setTimeLimit(String(next.time_limit ?? 0));
        setDraft(
          (next.questions ?? []).map((question) => ({
            question_id: question.question_id,
            text: question.text ?? '',
            type: question.type ?? 'mcq',
            options: Array.isArray(question.options) ? question.options.map((option) => String(option ?? '')) : [],
            correctIndex: question.correct_index ?? -1,
          })),
        );
      } catch {
        setNotice({ ok: false, text: isAr ? 'تعذر قراءة أسئلة الاختبار.' : 'Unable to read this quiz.' });
      } finally {
        setAuditBusy(false);
      }
    },
    [isAr],
  );

  const filtered = useMemo(() => {
    const needle = query.trim().toLowerCase();
    if (!needle) return quizzes.slice(0, 12);
    return quizzes.filter((quiz) => (quiz.title ?? '').toLowerCase().includes(needle)).slice(0, 12);
  }, [quizzes, query]);

  const setOption = (questionIndex: number, optionIndex: number, value: string) => {
    setDraft((current) =>
      current.map((question, index) =>
        index === questionIndex
          ? { ...question, options: question.options.map((option, at) => (at === optionIndex ? value : option)) }
          : question,
      ),
    );
  };

  const save = async () => {
    if (!audit) return;
    setSaving(true);
    setNotice(null);
    try {
      const patch = {
        title: title.trim(),
        description,
        category: category.trim(),
        time_limit: Math.max(0, Number(timeLimit) || 0),
        questions: draft.map((question) => {
          const payload: Record<string, unknown> = {
            id: question.question_id,
            text: question.text,
            type: question.type,
            options: question.options,
          };
          if (question.type !== 'essay' && question.correctIndex >= 0) {
            payload.correctIndex = question.correctIndex;
            payload.correctAnswer = question.options[question.correctIndex] ?? '';
          }
          return payload;
        }),
      };
      const { error } = await supabase.rpc('admin_update_quiz', { p_quiz_id: audit.quiz_id, p_patch: patch });
      if (error) throw error;
      await loadProblems();
      await openQuiz(audit.quiz_id);
      setNotice({ ok: true, text: isAr ? 'تم الحفظ. راجع تحذيرات المفاتيح تحت.' : 'Saved. Check the key warnings below.' });
    } catch (error) {
      const message = error instanceof Error ? error.message : '';
      const friendly = message.includes('field_not_editable')
        ? isAr ? 'فيه حقل مش مسموح بتعديله.' : 'A field in this form is not editable.'
        : isAr ? 'تعذر حفظ التعديل.' : 'Unable to save the change.';
      setNotice({ ok: false, text: friendly });
    } finally {
      setSaving(false);
    }
  };

  const unresolved = draft.filter((question) => question.type !== 'essay' && question.correctIndex < 0).length;

  return (
    <section className="space-y-5 rounded-2xl border border-slate-200 bg-white p-5 dark:border-slate-800 dark:bg-slate-900/60">
      <div className="flex items-start justify-between gap-4">
        <div>
          <h3 className="text-base font-black text-slate-900 dark:text-white">{isAr ? 'محرر الاختبارات ومفاتيح الإجابات' : 'Quiz editor and answer keys'}</h3>
          <p className="mt-1 text-xs font-semibold text-slate-600 dark:text-slate-400">
            {isAr
              ? 'التعديل بيمر على السيرفر، وأي سؤال مفتاحه مش معروف بيظهر هنا كمشكلة محتاجة تصحيح.'
              : 'Edits go through the server, and any question whose key the server cannot resolve shows here as a problem to fix.'}
          </p>
        </div>
        <span className={`shrink-0 rounded-xl px-3 py-1.5 text-xs font-black ${problems.length > 0 ? 'bg-rose-100 text-rose-700 dark:bg-rose-950/40 dark:text-rose-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-950/40 dark:text-emerald-300'}`}>
          {problems.length} {isAr ? 'سؤال بلا مفتاح' : 'questions without a key'}
        </span>
      </div>

      {loading ? (
        <div className="flex items-center gap-2 text-xs font-bold text-slate-500"><Loader2 className="h-4 w-4 animate-spin" /> {isAr ? 'بيتم التحميل...' : 'Loading...'}</div>
      ) : (
        <>
          {problems.length > 0 && (
            <div className="space-y-2 rounded-xl border border-rose-200 bg-rose-50/70 p-3 dark:border-rose-900/60 dark:bg-rose-950/20">
              <div className="flex items-center gap-2 text-xs font-black text-rose-700 dark:text-rose-300">
                <AlertTriangle className="h-4 w-4" />
                {isAr ? 'أسئلة السيرفر مش لاقي لها إجابة صح' : 'The server has no answer key for these'}
              </div>
              {problems.slice(0, 8).map((problem) => (
                <button
                  key={`${problem.quiz_id}-${problem.question_id}`}
                  type="button"
                  onClick={() => void openQuiz(problem.quiz_id)}
                  className="block w-full rounded-lg bg-white/70 px-3 py-2 text-start text-xs font-semibold text-slate-700 transition hover:bg-white dark:bg-slate-900/40 dark:text-slate-200 dark:hover:bg-slate-900"
                >
                  <span className="font-black">{problem.quiz_title}</span>
                  <span className="mx-1 text-slate-400">·</span>
                  <span>{problem.text || problem.question_id}</span>
                </button>
              ))}
            </div>
          )}

          <div className="flex items-center gap-2 rounded-xl border border-slate-200 px-3 py-2 dark:border-slate-800">
            <Search className="h-4 w-4 text-slate-400" />
            <input
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder={isAr ? 'ابحث باسم الاختبار' : 'Search a quiz by title'}
              className="w-full bg-transparent text-xs font-bold text-slate-800 outline-none placeholder:text-slate-400 dark:text-slate-100"
            />
          </div>

          <div className="flex flex-wrap gap-2">
            {filtered.map((quiz) => (
              <button
                key={quiz.id}
                type="button"
                onClick={() => void openQuiz(quiz.id)}
                className={`rounded-xl border px-3 py-2 text-xs font-black transition ${audit?.quiz_id === quiz.id ? 'border-[#007472] bg-[#007472]/10 text-[#007472] dark:border-[#2AC3BB] dark:text-[#2AC3BB]' : 'border-slate-200 text-slate-700 hover:border-[#007472]/40 dark:border-slate-800 dark:text-slate-200'}`}
              >
                {quiz.title}
              </button>
            ))}
          </div>

          {auditBusy && (
            <div className="flex items-center gap-2 text-xs font-bold text-slate-500"><Loader2 className="h-4 w-4 animate-spin" /> {isAr ? 'بيتم قراءة الاختبار...' : 'Reading the quiz...'}</div>
          )}

          {audit && !auditBusy && (
            <div className="space-y-4 border-t border-slate-100 pt-4 dark:border-slate-800">
              <div className="grid gap-3 sm:grid-cols-2">
                <label className="text-xs font-black text-slate-600 dark:text-slate-300">
                  {isAr ? 'اسم الاختبار' : 'Title'}
                  <input value={title} onChange={(event) => setTitle(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs font-bold text-slate-800 outline-none dark:border-slate-800 dark:bg-slate-950 dark:text-slate-100" />
                </label>
                <label className="text-xs font-black text-slate-600 dark:text-slate-300">
                  {isAr ? 'التصنيف' : 'Category'}
                  <input value={category} onChange={(event) => setCategory(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs font-bold text-slate-800 outline-none dark:border-slate-800 dark:bg-slate-950 dark:text-slate-100" />
                </label>
                <label className="text-xs font-black text-slate-600 dark:text-slate-300 sm:col-span-2">
                  {isAr ? 'الوصف' : 'Description'}
                  <textarea value={description} onChange={(event) => setDescription(event.target.value)} rows={2} className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs font-bold text-slate-800 outline-none dark:border-slate-800 dark:bg-slate-950 dark:text-slate-100" />
                </label>
                <label className="text-xs font-black text-slate-600 dark:text-slate-300">
                  {isAr ? 'الوقت (ثانية، 0 = بدون)' : 'Time limit (seconds, 0 = none)'}
                  <input value={timeLimit} onChange={(event) => setTimeLimit(event.target.value.replace(/[^0-9]/g, ''))} className="mt-1 w-full rounded-lg border border-slate-200 px-3 py-2 text-xs font-bold text-slate-800 outline-none dark:border-slate-800 dark:bg-slate-950 dark:text-slate-100" />
                </label>
              </div>

              <div className="space-y-3">
                {draft.map((question, questionIndex) => {
                  const broken = question.type !== 'essay' && question.correctIndex < 0;
                  return (
                    <div key={question.question_id || questionIndex} className={`rounded-xl border p-3 ${broken ? 'border-rose-300 bg-rose-50/60 dark:border-rose-900/60 dark:bg-rose-950/20' : 'border-slate-200 dark:border-slate-800'}`}>
                      <div className="mb-2 flex items-center justify-between gap-2">
                        <span className="text-xs font-black text-slate-500 dark:text-slate-400">
                          {questionIndex + 1} · {question.type}
                        </span>
                        {broken ? (
                          <span className="flex items-center gap-1 rounded-lg bg-rose-100 px-2 py-1 text-xs font-black text-rose-700 dark:bg-rose-950/50 dark:text-rose-300">
                            <ShieldQuestion className="h-3.5 w-3.5" />
                            {isAr ? 'مفيش مفتاح — اختر الإجابة الصح' : 'No key — pick the right answer'}
                          </span>
                        ) : question.type !== 'essay' ? (
                          <span className="flex items-center gap-1 rounded-lg bg-emerald-100 px-2 py-1 text-xs font-black text-emerald-700 dark:bg-emerald-950/40 dark:text-emerald-300">
                            <CheckCircle2 className="h-3.5 w-3.5" />
                            {isAr ? 'المفتاح محفوظ على السيرفر' : 'Key is on the server'}
                          </span>
                        ) : (
                          <span className="rounded-lg bg-slate-100 px-2 py-1 text-xs font-black text-slate-600 dark:bg-slate-800 dark:text-slate-300">
                            {isAr ? 'مقالي' : 'essay'}
                          </span>
                        )}
                      </div>
                      <textarea
                        value={question.text}
                        onChange={(event) =>
                          setDraft((current) => current.map((item, index) => (index === questionIndex ? { ...item, text: event.target.value } : item)))
                        }
                        rows={2}
                        className="w-full rounded-lg border border-slate-200 px-3 py-2 text-xs font-bold text-slate-800 outline-none dark:border-slate-800 dark:bg-slate-950 dark:text-slate-100"
                      />
                      {question.type !== 'essay' && (
                        <div className="mt-2 grid gap-2 sm:grid-cols-2">
                          {question.options.map((option, optionIndex) => (
                            <label key={optionIndex} className="flex items-center gap-2 rounded-lg border border-slate-200 px-2 py-1.5 dark:border-slate-800">
                              <input
                                type="radio"
                                name={`key-${question.question_id || questionIndex}`}
                                checked={question.correctIndex === optionIndex}
                                onChange={() =>
                                  setDraft((current) => current.map((item, index) => (index === questionIndex ? { ...item, correctIndex: optionIndex } : item)))
                                }
                              />
                              <input
                                value={option}
                                onChange={(event) => setOption(questionIndex, optionIndex, event.target.value)}
                                className="w-full bg-transparent text-xs font-bold text-slate-800 outline-none dark:text-slate-100"
                              />
                            </label>
                          ))}
                        </div>
                      )}
                    </div>
                  );
                })}
              </div>

              {notice && (
                <div className={`rounded-xl border px-3 py-2 text-xs font-black ${notice.ok ? 'border-emerald-200 bg-emerald-50 text-emerald-800 dark:border-emerald-900/60 dark:bg-emerald-950/30 dark:text-emerald-200' : 'border-rose-200 bg-rose-50 text-rose-800 dark:border-rose-900/60 dark:bg-rose-950/30 dark:text-rose-200'}`}>
                  {notice.text}
                </div>
              )}

              <div className="flex items-center justify-between gap-3">
                <span className={`text-xs font-black ${unresolved > 0 ? 'text-rose-700 dark:text-rose-300' : 'text-slate-500 dark:text-slate-400'}`}>
                  {unresolved > 0
                    ? isAr ? `${unresolved} سؤال لسه محتاج إجابة صح` : `${unresolved} question(s) still need a right answer`
                    : isAr ? 'كل الأسئلة الموضوعية لها مفتاح' : 'Every objective question has a key'}
                </span>
                <button
                  type="button"
                  onClick={() => void save()}
                  disabled={saving}
                  className="inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#007472] px-4 py-2.5 text-xs font-black text-white transition hover:bg-[#005e5c] disabled:opacity-60 dark:bg-[#2AC3BB] dark:text-slate-950"
                >
                  {saving ? <Loader2 className="h-4 w-4 animate-spin" /> : <Save className="h-4 w-4" />}
                  {isAr ? 'حفظ التعديل' : 'Save changes'}
                </button>
              </div>
            </div>
          )}
        </>
      )}
    </section>
  );
}
