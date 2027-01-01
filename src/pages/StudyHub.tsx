import React from 'react';
import {
  Bookmark, Bot, CalendarDays, CheckCircle2, Clock3, FileClock, FolderOpen,
  History, Loader2, Play, Sparkles,
} from 'lucide-react';
import ErrorBank from '../components/ErrorBank';
import StudySubjects from '../components/study/StudySubjects';
import { getBookmarkedQuizIds, getQuizErrorBank } from '../lib/db';
import { cairoDateKey } from '../lib/cairoDate';
import { quizQuestionCount } from '../lib/quizQuestionCount';
import {
  applyCosmoReorder,
  buildStudyPlan,
  buildStudyPlanAggregate,
  parseCosmoReorder,
  studyPlanAggregateHash,
  STUDY_MINUTES_OPTIONS,
  type StudyItemKind,
  type StudyMinutesPerDay,
  type StudyPlan,
  type StudyPlanInput,
  type StudyPlanItem,
} from '../lib/studyPlan';
import {
  cacheCosmoOrder,
  fetchStudyTimetable,
  flushStudyDoneQueue,
  readStudyHubCache,
  saveStudyTimetable,
  setStudyItemDone,
} from '../lib/studyTimetable';
import { askAI } from '../services/aiWorkerClient';
import type { Quiz, QuizCompletion } from '../types';

interface StudyHubProps {
  userId: string;
  lang: 'ar' | 'en';
  quizzes: Quiz[];
  completions: QuizCompletion[];
  isLoadingQuizzes: boolean;
  authIsAuthenticated: boolean;
  onStartQuiz: (quizId: string) => void;
  onNavigate: (tab: string) => void;
  onRequireSignIn: () => void;
}

const KIND_LABEL: Record<StudyItemKind, string> = {
  'error-review': 'مراجعة أخطاء',
  quiz: 'اختبار',
  mock: 'امتحان تجريبي',
  daily: 'تحدي اليوم',
};

function formatDay(dateKey: string): string {
  const parsed = new Date(`${dateKey}T00:00:00Z`);
  const weekday = new Intl.DateTimeFormat('ar-EG', { weekday: 'long', timeZone: 'UTC' }).format(parsed);
  const dayMonth = new Intl.DateTimeFormat('ar-EG', { day: 'numeric', month: 'long', timeZone: 'UTC' }).format(parsed);
  return `${weekday} ${dayMonth}`;
}

export default function StudyHub({
  userId, lang, quizzes, completions, isLoadingQuizzes, authIsAuthenticated,
  onStartQuiz, onNavigate, onRequireSignIn,
}: StudyHubProps) {
  const isAr = lang === 'ar';
  const isGuest = !authIsAuthenticated || !userId || userId.startsWith('user-guest');
  const today = cairoDateKey();

  const [bookmarkedIds, setBookmarkedIds] = React.useState<string[] | null>(null);
  const [errorCount, setErrorCount] = React.useState<number | null>(null);
  const [minutes, setMinutes] = React.useState<StudyMinutesPerDay>(60);
  const [examDate, setExamDate] = React.useState<string>('');
  const [plan, setPlan] = React.useState<StudyPlan | null>(null);
  const [done, setDone] = React.useState<Record<string, boolean>>({});
  const [syncNote, setSyncNote] = React.useState<string>('');
  const [cosmoBusy, setCosmoBusy] = React.useState(false);
  const [cosmoNote, setCosmoNote] = React.useState<string>('');
  const initializedRef = React.useRef(false);

  const ownQuizzes = React.useMemo(
    () => quizzes.filter((quiz) => quiz.creatorId === userId),
    [quizzes, userId],
  );
  const bookmarkedQuizzes = React.useMemo(
    () => quizzes.filter((quiz) => (bookmarkedIds ?? []).includes(quiz.id)),
    [quizzes, bookmarkedIds],
  );
  const recentResults = React.useMemo(
    () => [...completions]
      .filter((completion) => completion.takerId === userId)
      .sort((a, b) => String(b.createdAt).localeCompare(String(a.createdAt)))
      .slice(0, 10),
    [completions, userId],
  );

  const planInput = React.useCallback((nextMinutes: StudyMinutesPerDay, nextExam: string): StudyPlanInput => ({
    minutesPerDay: nextMinutes,
    startDate: today,
    examDate: nextExam || null,
    ownQuizzes: ownQuizzes.map((quiz) => ({ id: quiz.id, title: quiz.title, category: quiz.category })),
    bookmarkedQuizzes: bookmarkedQuizzes.map((quiz) => ({ id: quiz.id, title: quiz.title, category: quiz.category })),
    recentResults: recentResults.map((result) => ({
      quizId: result.quizId,
      quizTitle: result.quizTitle,
      score: result.score,
      totalQuestions: result.totalQuestions,
      createdAt: result.createdAt,
    })),
    errorCount: errorCount ?? 0,
  }), [today, ownQuizzes, bookmarkedQuizzes, recentResults, errorCount]);

  const buildAndSave = React.useCallback(async (nextMinutes: StudyMinutesPerDay, nextExam: string) => {
    const nextPlan = buildStudyPlan(planInput(nextMinutes, nextExam));
    setPlan(nextPlan);
    const { synced } = await saveStudyTimetable(userId, nextPlan);
    setSyncNote(synced
      ? 'الجدول محفوظ في حسابك وهيظهر في التطبيق كمان.'
      : 'الجدول محفوظ على الجهاز ده دلوقتي، وهيتزامن مع حسابك أول ما الاتصال يرجع.');
    return nextPlan;
  }, [planInput, userId]);

  // Bookmarks + error-bank size feed both «ملفاتي» and the planner.
  React.useEffect(() => {
    if (isGuest) return;
    let alive = true;
    getBookmarkedQuizIds(userId)
      .then((ids) => { if (alive) setBookmarkedIds(ids); })
      .catch(() => { if (alive) setBookmarkedIds([]); });
    getQuizErrorBank(userId)
      .then((items) => { if (alive) setErrorCount(items.length); })
      .catch(() => { if (alive) setErrorCount(0); });
    return () => { alive = false; };
  }, [isGuest, userId]);

  // First paint from the local cache, then the server copy; a plan from a
  // previous Cairo day is rebuilt for the new week with the same settings.
  React.useEffect(() => {
    if (isGuest || initializedRef.current) return;
    if (isLoadingQuizzes || bookmarkedIds === null || errorCount === null) return;
    initializedRef.current = true;
    const cache = readStudyHubCache(userId);
    setDone(cache.done);
    if (cache.timetable) {
      setMinutes((STUDY_MINUTES_OPTIONS.includes(cache.timetable.minutesPerDay as StudyMinutesPerDay)
        ? cache.timetable.minutesPerDay
        : 60) as StudyMinutesPerDay);
      setExamDate(cache.timetable.examDate ?? '');
      if (cache.timetable.startDate === today) setPlan(cache.timetable.plan);
    }
    void (async () => {
      const server = await fetchStudyTimetable(userId);
      const record = server?.timetable ?? cache.timetable;
      if (server) setDone(server.done);
      if (record && record.startDate === today) {
        setPlan(record.plan);
        setMinutes((STUDY_MINUTES_OPTIONS.includes(record.minutesPerDay as StudyMinutesPerDay)
          ? record.minutesPerDay
          : 60) as StudyMinutesPerDay);
        setExamDate(record.examDate ?? '');
        if (!server) setSyncNote('بنعرض آخر جدول محفوظ على الجهاز — السيرفر مش واصل دلوقتي.');
      } else {
        const nextMinutes = (record && STUDY_MINUTES_OPTIONS.includes(record.minutesPerDay as StudyMinutesPerDay)
          ? record.minutesPerDay
          : 60) as StudyMinutesPerDay;
        await buildAndSave(nextMinutes, record?.examDate ?? '');
      }
      const flushed = await flushStudyDoneQueue(userId);
      if (!flushed) setSyncNote('في علامات «خلصت» مستنية الاتصال عشان تتزامن.');
      else setDone(readStudyHubCache(userId).done);
    })();
  }, [isGuest, isLoadingQuizzes, bookmarkedIds, errorCount, userId, today, buildAndSave]);

  // Queued done-toggles sync the moment the connection comes back.
  React.useEffect(() => {
    if (isGuest) return;
    const onOnline = () => {
      void flushStudyDoneQueue(userId).then((flushed) => {
        setDone(readStudyHubCache(userId).done);
        if (flushed) setSyncNote('اتزامن كل حاجة مع حسابك.');
      });
    };
    window.addEventListener('online', onOnline);
    return () => window.removeEventListener('online', onOnline);
  }, [isGuest, userId]);

  const toggleDone = async (item: StudyPlanItem) => {
    const nextDone = !done[item.id];
    setDone((prev) => ({ ...prev, [item.id]: nextDone }));
    const { cache, synced } = await setStudyItemDone(userId, item.id, nextDone);
    setDone(cache.done);
    if (!synced) setSyncNote('اتحفظت على الجهاز وهتتزامن أول ما الاتصال يرجع.');
  };

  const openItem = (item: StudyPlanItem) => {
    if (item.quizId) { onStartQuiz(item.quizId); return; }
    if (item.kind === 'error-review') {
      document.getElementById('study-hub-error-bank')?.scrollIntoView({ behavior: 'smooth', block: 'start' });
      return;
    }
    onNavigate(item.kind === 'daily' ? 'landing' : 'explore');
  };

  const askCosmoToReorder = async () => {
    if (!plan || cosmoBusy) return;
    const aggregate = buildStudyPlanAggregate(planInput(minutes, examDate), plan);
    const hash = studyPlanAggregateHash(aggregate);
    const cached = readStudyHubCache(userId).cosmoOrder;
    if (cached?.hash === hash) {
      const reordered = applyCosmoReorder(plan, cached.order);
      if (reordered) {
        setPlan(reordered);
        setCosmoNote('ده ترتيب كوزمو المحفوظ لنفس الجدول — ما اتحسبش طلب جديد.');
        return;
      }
    }
    setCosmoBusy(true);
    setCosmoNote('');
    try {
      const prompt = [
        'رتب عناصر جدول مذاكرة طالب داخل كل يوم من الأهم للأقل أهمية.',
        'البيانات اللي جايالك أرقام وأنواع ودقائق بس، من غير أسئلة ولا إجابات.',
        'رد بـ JSON صارم فقط بالشكل ده ومن غير أي كلام تاني: {"order":["<id>", ...]}',
        'لازم الـ order يحتوي كل الـ ids اللي في items مرة واحدة بالظبط، من غير إضافة ولا حذف ولا تكرار.',
        JSON.stringify(aggregate),
      ].join('\n');
      const { text } = await askAI(prompt, { currentPage: 'study-hub', noStore: true });
      const order = parseCosmoReorder(text);
      const reordered = order ? applyCosmoReorder(plan, order) : null;
      if (!order || !reordered) {
        setCosmoNote('كوزمو ما ردش بترتيب صالح المرة دي، فسبنا جدولك زي ما هو من غير تغيير.');
        return;
      }
      setPlan(reordered);
      cacheCosmoOrder(userId, hash, order);
      await saveStudyTimetable(userId, reordered);
      setCosmoNote('كوزمو ظبط ترتيب كل يوم. العناصر والدقائق زي ما هي، الترتيب بس اللي اتغير.');
    } catch {
      setCosmoNote('كوزمو مش واصل دلوقتي، فسبنا جدولك زي ما هو من غير تغيير.');
    } finally {
      setCosmoBusy(false);
    }
  };

  if (isGuest) {
    return (
      <section className="mx-auto flex min-h-[60vh] w-full max-w-xl flex-col items-center justify-center px-4 py-16 text-center" dir={isAr ? 'rtl' : 'ltr'}>
        <div className="mb-5 flex h-16 w-16 items-center justify-center rounded-2xl bg-[#007472]/10 text-[#007472] dark:text-[#2AC3BB]">
          <CalendarDays className="h-8 w-8" />
        </div>
        <h1 className="text-2xl font-black text-slate-900 dark:text-white">{isAr ? 'مذاكرتي' : 'My study hub'}</h1>
        <p className="mt-3 text-sm leading-7 text-slate-500 dark:text-slate-400">
          {isAr
            ? 'سجّل الدخول عشان جدول مذاكرتك وملفاتك وبنك أخطائك يتحفظوا في حسابك ويتزامنوا مع التطبيق.'
            : 'Sign in so your study timetable, files and error bank are saved to your account and sync with the app.'}
        </p>
        <button
          type="button"
          onClick={onRequireSignIn}
          className="mt-7 min-h-11 rounded-2xl bg-[#EE8361] px-6 py-3 text-sm font-black text-[#14100c] shadow-lg shadow-[#EE8361]/20 transition hover:brightness-110"
        >
          {isAr ? 'تسجيل الدخول' : 'Sign in'}
        </button>
      </section>
    );
  }

  const todayDay = plan?.days.find((day) => day.date === today) ?? plan?.days[0];

  const renderItem = (item: StudyPlanItem) => (
    <li key={item.id} className="flex items-center gap-3 rounded-2xl border border-slate-200/80 bg-white/70 p-3 dark:border-slate-800 dark:bg-slate-900/60">
      <button
        type="button"
        role="checkbox"
        aria-checked={Boolean(done[item.id])}
        aria-label={done[item.id] ? `«${item.title}» خلصت، دوس للإلغاء` : `علّم «${item.title}» إنها خلصت`}
        onClick={() => void toggleDone(item)}
        className={`flex h-11 w-11 shrink-0 items-center justify-center rounded-xl border transition ${done[item.id] ? 'border-emerald-500 bg-emerald-500/15 text-emerald-600 dark:text-emerald-300' : 'border-slate-300 text-slate-400 hover:border-[#007472] hover:text-[#007472] dark:border-slate-700'}`}
      >
        <CheckCircle2 className="h-5 w-5" />
      </button>
      <div className="min-w-0 flex-1">
        <p className={`truncate text-sm font-black text-slate-900 dark:text-white ${done[item.id] ? 'line-through opacity-60' : ''}`}>{item.title}</p>
        <p className="mt-0.5 flex items-center gap-2 text-xs font-bold text-slate-500 dark:text-slate-400">
          <span>{KIND_LABEL[item.kind]}</span>
          <span className="inline-flex items-center gap-1"><Clock3 className="h-3.5 w-3.5" />{item.minutes} دقيقة</span>
        </p>
      </div>
      <button
        type="button"
        onClick={() => openItem(item)}
        className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-xl bg-[#007472] px-3.5 text-xs font-black text-white transition hover:brightness-110"
      >
        <Play className="h-4 w-4" />
        {item.kind === 'error-review' ? 'راجع' : 'افتح'}
      </button>
    </li>
  );

  const quizRow = (quiz: Quiz) => (
    <li key={quiz.id}>
      <button
        type="button"
        onClick={() => onStartQuiz(quiz.id)}
        className="flex min-h-11 w-full items-center gap-3 rounded-2xl border border-slate-200/80 bg-white/70 p-3 text-start transition hover:border-[#007472]/50 dark:border-slate-800 dark:bg-slate-900/60"
      >
        <span className="min-w-0 flex-1">
          <span className="block truncate text-sm font-black text-slate-900 dark:text-white">{quiz.title}</span>
          <span className="mt-0.5 block text-xs font-bold text-slate-500 dark:text-slate-400">
            {quizQuestionCount(quiz)} سؤال · اتلعب {quiz.totalPlays} مرة
          </span>
        </span>
        <Play className="h-4 w-4 shrink-0 text-[#007472] dark:text-[#2AC3BB]" />
      </button>
    </li>
  );

  return (
    <div className="mx-auto w-full max-w-5xl space-y-10 px-4 py-8 sm:px-6" dir={isAr ? 'rtl' : 'ltr'}>
      <header>
        <h1 className="flex items-center gap-2 text-3xl font-black text-slate-900 dark:text-white">
          <CalendarDays className="h-8 w-8 text-[#007472] dark:text-[#2AC3BB]" />
          مذاكرتي
        </h1>
        <p className="mt-2 text-sm leading-7 text-slate-500 dark:text-slate-400">
          مواد شهرك وملفاتها وشروحات كوزمو واختباراتها، وبعدها جدول مذاكرة الأسبوع وملفاتك وبنك أخطائك — كل مذاكرتك في مكان واحد.
        </p>
      </header>

      {/* ---------- مواد الشهر (v2) ---------- */}
      <StudySubjects
        userId={userId}
        quizzes={quizzes}
        completions={completions}
        onStartQuiz={onStartQuiz}
        onNavigate={onNavigate}
      />

      {/* ---------- جدول المذاكرة ---------- */}
      <section aria-labelledby="study-hub-timetable">
        <h2 id="study-hub-timetable" className="text-xl font-black text-slate-900 dark:text-white">جدول المذاكرة</h2>

        <div className="mt-4 flex flex-wrap items-end gap-3 rounded-3xl border border-slate-200/80 bg-white/70 p-4 dark:border-slate-800 dark:bg-slate-900/60">
          <div>
            <span className="mb-2 block text-xs font-black text-slate-500 dark:text-slate-400">هتذاكر قد إيه في اليوم؟</span>
            <div className="flex gap-2" role="group" aria-label="دقائق المذاكرة في اليوم">
              {STUDY_MINUTES_OPTIONS.map((option) => (
                <button
                  key={option}
                  type="button"
                  aria-pressed={minutes === option}
                  onClick={() => setMinutes(option)}
                  className={`min-h-11 rounded-xl px-4 text-sm font-black transition ${minutes === option ? 'bg-[#007472] text-white' : 'border border-slate-300 text-slate-600 hover:border-[#007472] dark:border-slate-700 dark:text-slate-300'}`}
                >
                  {option} دقيقة
                </button>
              ))}
            </div>
          </div>
          <label className="block">
            <span className="mb-2 block text-xs font-black text-slate-500 dark:text-slate-400">تاريخ الامتحان (اختياري)</span>
            <input
              type="date"
              value={examDate}
              min={today}
              onChange={(event) => setExamDate(event.target.value)}
              className="min-h-11 rounded-xl border border-slate-300 bg-transparent px-3 text-sm font-bold text-slate-900 dark:border-slate-700 dark:text-white"
            />
          </label>
          <button
            type="button"
            onClick={() => void buildAndSave(minutes, examDate)}
            className="inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#EE8361] px-5 text-sm font-black text-[#14100c] transition hover:brightness-110"
          >
            <Sparkles className="h-4 w-4" />
            اعمل الجدول
          </button>
          <button
            type="button"
            disabled={!plan || cosmoBusy}
            onClick={() => void askCosmoToReorder()}
            className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-violet-400/50 px-5 text-sm font-black text-violet-700 transition hover:bg-violet-500/10 disabled:cursor-not-allowed disabled:opacity-50 dark:text-violet-300"
          >
            {cosmoBusy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Bot className="h-4 w-4" />}
            خلي كوزمو يظبط الجدول
          </button>
          <p className="w-full text-xs font-bold leading-6 text-slate-500 dark:text-slate-400">
            كل ضغطة على زرار كوزمو بتتحسب طلب كوزمو من حدّك اليومي، وبيتبعتله أرقام مجمعة بس (عدد الأخطاء والنتائج ودقائق كل عنصر) — من غير أسئلة ولا إجابات. لو نفس الجدول اتظبط قبل كده بنستخدم الترتيب المحفوظ من غير طلب جديد.
          </p>
          {cosmoNote && <p className="w-full text-xs font-black leading-6 text-violet-700 dark:text-violet-300" role="status">{cosmoNote}</p>}
          {syncNote && <p className="w-full text-xs font-bold leading-6 text-slate-500 dark:text-slate-400" role="status">{syncNote}</p>}
        </div>

        {!plan ? (
          <div className="flex items-center justify-center gap-2 py-14 text-sm font-bold text-slate-500">
            <Loader2 className="h-5 w-5 animate-spin" /> بنجهز جدولك…
          </div>
        ) : (
          <>
            {todayDay && (
              <div className="mt-6 rounded-3xl border border-[#007472]/30 bg-[#007472]/5 p-4 dark:bg-[#007472]/10">
                <h3 className="text-base font-black text-slate-900 dark:text-white">
                  النهاردة هتذاكر — {formatDay(todayDay.date)} ({todayDay.totalMinutes} دقيقة)
                </h3>
                <ul className="mt-3 space-y-2">{todayDay.items.map(renderItem)}</ul>
              </div>
            )}
            <div className="mt-6 grid gap-4 md:grid-cols-2">
              {plan.days.filter((day) => day.date !== todayDay?.date).map((day) => (
                <div key={day.date} className="rounded-3xl border border-slate-200/80 bg-white/50 p-4 dark:border-slate-800 dark:bg-slate-900/40">
                  <h3 className="text-sm font-black text-slate-900 dark:text-white">
                    {formatDay(day.date)} <span className="font-bold text-slate-500">· {day.totalMinutes} دقيقة</span>
                  </h3>
                  <ul className="mt-3 space-y-2">{day.items.map(renderItem)}</ul>
                </div>
              ))}
            </div>
          </>
        )}
      </section>

      {/* ---------- ملفاتي ---------- */}
      <section aria-labelledby="study-hub-files">
        <h2 id="study-hub-files" className="flex items-center gap-2 text-xl font-black text-slate-900 dark:text-white">
          <FolderOpen className="h-6 w-6 text-[#007472] dark:text-[#2AC3BB]" />
          ملفاتي
        </h2>

        <div className="mt-4 flex items-start gap-3 rounded-3xl border border-amber-300/60 bg-amber-50 p-4 text-sm leading-7 text-amber-900 dark:border-amber-500/30 dark:bg-amber-500/10 dark:text-amber-200">
          <FileClock className="mt-1 h-5 w-5 shrink-0" />
          <p>
            ملفات المذاكرة اللي بترفعها جوّه موادك فوق محفوظة فعلًا في حسابك حسب باقتك:
            البداية <b>7 أيام</b>، الفضية <b>30 يوم</b>، الذهبية <b>90 يوم</b>، والماسية <b>365 يوم</b> —
            وكل ملف مكتوب عليه «محفوظ حتى» تاريخه، وتقدر تفتحه وتنزّله وتشرحه بالAI وتعمل منه اختبار من كارت المحاضرة/السكشن.
            ده غير الملفات المؤقتة: ملف إنشاء الاختبار بيتمسح بعد <b>3 ساعات</b> وملف كوزمو بعد <b>3 أيام</b>.
            واللي تحت ده كمان محفوظ في حسابك: اختباراتك، المحفوظة، نتائجك، وبنك أخطائك.
          </p>
        </div>

        <div className="mt-6 grid gap-6 lg:grid-cols-2">
          <div>
            <h3 className="text-base font-black text-slate-900 dark:text-white">اختباراتي ({ownQuizzes.length})</h3>
            {ownQuizzes.length ? (
              <ul className="mt-3 space-y-2">{ownQuizzes.slice(0, 10).map(quizRow)}</ul>
            ) : (
              <p className="mt-3 rounded-2xl border border-dashed border-slate-300 p-5 text-sm font-bold leading-7 text-slate-500 dark:border-slate-700 dark:text-slate-400">
                لسه ما عملتش اختبارات. اعمل أول اختبار من ملف أو موضوع وهيظهر هنا على طول.
              </p>
            )}
            {ownQuizzes.length > 10 && (
              <button type="button" onClick={() => onNavigate('my-quizzes')} className="mt-3 min-h-11 text-sm font-black text-[#007472] dark:text-[#2AC3BB]">
                شوف كل اختباراتي
              </button>
            )}
          </div>

          <div>
            <h3 className="flex items-center gap-2 text-base font-black text-slate-900 dark:text-white">
              <Bookmark className="h-5 w-5 text-[#EE8361]" /> المحفوظة ({bookmarkedQuizzes.length})
            </h3>
            {bookmarkedIds === null ? (
              <p className="mt-3 flex items-center gap-2 text-sm font-bold text-slate-500"><Loader2 className="h-4 w-4 animate-spin" /> بنجيب المحفوظة…</p>
            ) : bookmarkedQuizzes.length ? (
              <ul className="mt-3 space-y-2">{bookmarkedQuizzes.slice(0, 10).map(quizRow)}</ul>
            ) : (
              <p className="mt-3 rounded-2xl border border-dashed border-slate-300 p-5 text-sm font-bold leading-7 text-slate-500 dark:border-slate-700 dark:text-slate-400">
                مفيش اختبارات محفوظة لسه. علّم على أي اختبار يعجبك وهيتجمع هنا.
              </p>
            )}
            {bookmarkedQuizzes.length > 10 && (
              <button type="button" onClick={() => onNavigate('bookmarks')} className="mt-3 min-h-11 text-sm font-black text-[#007472] dark:text-[#2AC3BB]">
                شوف كل المحفوظة
              </button>
            )}
          </div>
        </div>

        <div className="mt-8">
          <h3 className="flex items-center gap-2 text-base font-black text-slate-900 dark:text-white">
            <History className="h-5 w-5 text-[#007472] dark:text-[#2AC3BB]" /> آخر نتائجي
          </h3>
          {recentResults.length ? (
            <ul className="mt-3 space-y-2">
              {recentResults.map((result) => (
                <li key={result.id}>
                  <button
                    type="button"
                    onClick={() => onStartQuiz(result.quizId)}
                    className="flex min-h-11 w-full items-center gap-3 rounded-2xl border border-slate-200/80 bg-white/70 p-3 text-start transition hover:border-[#007472]/50 dark:border-slate-800 dark:bg-slate-900/60"
                  >
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-sm font-black text-slate-900 dark:text-white">{result.quizTitle}</span>
                      <span className="mt-0.5 block text-xs font-bold text-slate-500 dark:text-slate-400">
                        {new Intl.DateTimeFormat('ar-EG', { day: 'numeric', month: 'long' }).format(new Date(result.createdAt))}
                      </span>
                    </span>
                    <span className="shrink-0 rounded-full bg-[#007472]/10 px-3 py-1 text-xs font-black text-[#007472] dark:text-[#2AC3BB]" dir="ltr">
                      {result.score} / {result.totalQuestions}
                    </span>
                    <Play className="h-4 w-4 shrink-0 text-[#007472] dark:text-[#2AC3BB]" />
                  </button>
                </li>
              ))}
            </ul>
          ) : (
            <p className="mt-3 rounded-2xl border border-dashed border-slate-300 p-5 text-sm font-bold leading-7 text-slate-500 dark:border-slate-700 dark:text-slate-400">
              لسه ما حلتش اختبارات. أول نتيجة هتظهر هنا وتدخل في جدول مذاكرتك.
            </p>
          )}
        </div>

        <div id="study-hub-error-bank" className="mt-8 scroll-mt-24">
          <ErrorBank userId={userId} isAr={isAr} />
        </div>
      </section>
    </div>
  );
}
