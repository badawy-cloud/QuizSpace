import React from 'react';
import {
  Archive, BookOpen, Calculator, Code2, Dumbbell, FileText, FlaskConical,
  Globe2, HeartPulse, Languages, Leaf, Link2, ListChecks, Loader2, MoreHorizontal,
  Music, NotebookPen, Palette, Pencil, Play, Plus, Scale, Sparkles, Trash2, X,
} from 'lucide-react';
import { askAI } from '../../services/aiWorkerClient';
import {
  addStudyExplanation, addStudyMaterial, clearPendingQuizLink, deleteStudyExplanation,
  deleteStudyMaterial, deleteStudySubject, fetchStudyHub, isLimitError,
  readPendingQuizLink, rememberPendingQuizLink, setStudyMonthFocus,
  STUDY_COLORS, STUDY_ICON_KEYS, StudyHubError, studyErrorMessage,
  subjectProgress, TIER_LABEL, upsertStudySubject,
  type StudyHubData, type StudyMaterial, type StudyMaterialKind, type StudySubject,
} from '../../lib/studyHubV2';
import type { Quiz, QuizCompletion } from '../../types';

const ICONS: Record<string, React.ComponentType<{ className?: string }>> = {
  book: BookOpen, flask: FlaskConical, calculator: Calculator, languages: Languages,
  globe: Globe2, heart: HeartPulse, scale: Scale, code: Code2, palette: Palette,
  music: Music, dumbbell: Dumbbell, leaf: Leaf,
};

const KIND_META: Record<StudyMaterialKind, { label: string; Icon: React.ComponentType<{ className?: string }> }> = {
  file: { label: 'ملف', Icon: FileText },
  quiz: { label: 'اختبار', Icon: ListChecks },
  note: { label: 'ملاحظة', Icon: NotebookPen },
  link: { label: 'رابط', Icon: Link2 },
};

const SUGGESTIONS = ['تشريح', 'فسيولوجي', 'باثولوجي', 'فارماكولوجي', 'ميكروبيولوجي', 'تغذية'];

function fmtDate(iso: string): string {
  return new Intl.DateTimeFormat('ar-EG', { day: 'numeric', month: 'long' }).format(new Date(iso));
}

interface Props {
  userId: string;
  quizzes: Quiz[];
  completions: QuizCompletion[];
  onStartQuiz: (quizId: string) => void;
  onNavigate: (tab: string) => void;
}

export default function StudySubjects({ userId, quizzes, completions, onStartQuiz, onNavigate }: Props) {
  const [hub, setHub] = React.useState<StudyHubData | null>(null);
  const [loadError, setLoadError] = React.useState('');
  const [notice, setNotice] = React.useState<{ text: string; upgrade: boolean } | null>(null);
  const [openId, setOpenId] = React.useState<string | null>(null);
  const [detailTab, setDetailTab] = React.useState<'materials' | 'explanations' | 'quizzes'>('materials');
  const [menuId, setMenuId] = React.useState<string | null>(null);
  const [subjectForm, setSubjectForm] = React.useState<null | {
    id: string | null; name: string; examDate: string; colorKey: string; iconKey: string;
  }>(null);
  const [materialForm, setMaterialForm] = React.useState<null | {
    subjectId: string; editingId: string | null; kind: StudyMaterialKind;
    title: string; sourceRef: string; note: string;
  }>(null);
  const [focusDraft, setFocusDraft] = React.useState<string | null>(null);
  const [explain, setExplain] = React.useState<null | {
    subject: StudySubject; material: StudyMaterial | null;
    state: 'asking' | 'done' | 'failed'; text: string; saved: boolean;
  }>(null);
  const [busy, setBusy] = React.useState(false);

  const ownQuizzes = React.useMemo(() => quizzes.filter((q) => q.creatorId === userId), [quizzes, userId]);
  const solvedIds = React.useMemo(
    () => new Set(completions.filter((c) => c.takerId === userId).map((c) => c.quizId)),
    [completions, userId],
  );

  const reload = React.useCallback(async () => {
    try {
      const data = await fetchStudyHub();
      setHub(data);
      setLoadError('');
    } catch (err) {
      setLoadError(err instanceof StudyHubError
        ? studyErrorMessage(err.code, null)
        : 'مش قادرين نجيب مواد الشهر دلوقتي. اتأكد من الاتصال وجرّب تاني.');
    }
  }, []);

  React.useEffect(() => { void reload(); }, [reload]);

  const fail = (err: unknown) => {
    const code = err instanceof StudyHubError ? err.code : 'unknown';
    setNotice({ text: studyErrorMessage(code, hub?.limits ?? null), upgrade: isLimitError(code) });
  };

  const run = async (action: () => Promise<void>, success?: string) => {
    setBusy(true);
    setNotice(null);
    try {
      await action();
      await reload();
      if (success) setNotice({ text: success, upgrade: false });
    } catch (err) {
      fail(err);
    } finally {
      setBusy(false);
    }
  };

  // «اعملّي اختبار» returns here: offer linking the newest own quiz created
  // after the member left for the create flow (user path, never a DB insert).
  const pending = readPendingQuizLink();
  const pendingQuiz = pending
    ? [...ownQuizzes]
      .filter((q) => String((q as { createdAt?: string }).createdAt ?? '') >= pending.startedAt)
      .sort((a, b) => String((b as { createdAt?: string }).createdAt ?? '')
        .localeCompare(String((a as { createdAt?: string }).createdAt ?? '')))[0]
    : undefined;

  if (!hub) {
    return (
      <section className="rounded-3xl border border-[#E7DDCE] bg-[#FCF6EE] p-6 dark:border-slate-800 dark:bg-slate-900/40" aria-label="مواد الشهر">
        {loadError ? (
          <div className="text-center">
            <p className="text-sm font-bold leading-7 text-slate-600 dark:text-slate-300" role="alert">{loadError}</p>
            <button type="button" onClick={() => void reload()} className="mt-4 min-h-11 rounded-xl bg-[#007472] px-5 text-sm font-black text-white hover:bg-[#005E5C]">
              جرّب تاني
            </button>
          </div>
        ) : (
          <p className="flex items-center justify-center gap-2 py-10 text-sm font-bold text-slate-500">
            <Loader2 className="h-5 w-5 animate-spin" /> بنجيب مواد شهرك…
          </p>
        )}
      </section>
    );
  }

  const { limits } = hub;
  const activeSubjects = hub.subjects.filter((s) => !s.archived);
  const archivedSubjects = hub.subjects.filter((s) => s.archived);
  const monthName = new Intl.DateTimeFormat('ar-EG', { month: 'long', year: 'numeric', timeZone: 'UTC' })
    .format(new Date(`${hub.month}-01T00:00:00Z`));
  const usagePercent = Math.min(100, Math.round((hub.usage.subjects / limits.subjects_per_month) * 100));
  const openSubject = hub.subjects.find((s) => s.id === openId) ?? null;

  const materialsOf = (subjectId: string) => hub.materials.filter((m) => m.subject_id === subjectId);
  const explanationsOf = (subjectId: string) => hub.explanations.filter((e) => e.subject_id === subjectId);

  const askExplain = async (subject: StudySubject, material: StudyMaterial | null) => {
    setExplain({ subject, material, state: 'asking', text: '', saved: false });
    const topic = material ? `«${material.title}» من مادة «${subject.name}»` : `مادة «${subject.name}»`;
    try {
      const { text } = await askAI(
        `اشرحلي ${topic} شرح مذاكرة واضح بالمصري: الفكرة الأساسية، أهم النقط اللي بتيجي في الامتحان، ومثال سريع. لو الموضوع عام، ابدأ بأهم محاور المادة واسألني أحدد جزء.`,
        { currentPage: 'study-hub' },
      );
      if (!text?.trim()) throw new Error('empty');
      setExplain({ subject, material, state: 'done', text: text.trim(), saved: false });
    } catch {
      setExplain({ subject, material, state: 'failed', text: '', saved: false });
    }
  };

  const startCreateQuiz = (subject: StudySubject) => {
    rememberPendingQuizLink({ subjectId: subject.id, subjectName: subject.name, startedAt: new Date().toISOString() });
    try { localStorage.setItem('quiz_prefill_topic', subject.name); } catch { /* blocked */ }
    onNavigate('create');
  };

  const subjectCard = (subject: StudySubject) => {
    const colors = STUDY_COLORS[subject.color_key] ?? STUDY_COLORS.turquoise;
    const Icon = ICONS[subject.icon_key] ?? BookOpen;
    const mats = materialsOf(subject.id);
    const exps = explanationsOf(subject.id);
    const progress = subjectProgress(mats, solvedIds);
    const examSoon = subject.exam_date
      && (new Date(`${subject.exam_date}T00:00:00`).getTime() - Date.now()) < 14 * 86400000
      && new Date(`${subject.exam_date}T00:00:00`).getTime() > Date.now() - 86400000;
    return (
      <article key={subject.id} className="relative rounded-3xl border border-[#E7DDCE] bg-white p-4 shadow-sm dark:border-slate-800 dark:bg-slate-900/60">
        <div className="flex items-start gap-3">
          <span className={`flex h-12 w-12 shrink-0 items-center justify-center rounded-xl ${colors.soft} ${colors.text}`}>
            <Icon className="h-6 w-6" />
          </span>
          <div className="min-w-0 flex-1">
            <h3 className="flex items-center gap-2 truncate text-base font-black text-slate-900 dark:text-white">
              <span className={`h-2.5 w-2.5 shrink-0 rounded-full ${colors.chip}`} aria-hidden />
              {subject.name}
            </h3>
            <p className="mt-1 text-xs font-bold text-slate-500 dark:text-slate-400">
              {mats.length}/{limits.materials_per_subject} عنصر · {exps.length}/{limits.explanations_per_subject} شرح
              {subject.exam_date && (
                <span className={examSoon ? 'font-black text-[#c85a38] dark:text-[#EE8361]' : ''}>
                  {' '}· الامتحان {fmtDate(`${subject.exam_date}T00:00:00`)}
                </span>
              )}
              {subject.archived && ' · مؤرشفة'}
            </p>
          </div>
          <div className="relative">
            <button
              type="button" aria-label={`إدارة مادة ${subject.name}`} aria-expanded={menuId === subject.id}
              onClick={() => setMenuId(menuId === subject.id ? null : subject.id)}
              className="flex h-11 w-11 items-center justify-center rounded-xl text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800"
            >
              <MoreHorizontal className="h-5 w-5" />
            </button>
            {menuId === subject.id && (
              <div className="absolute end-0 top-12 z-20 w-44 rounded-2xl border border-[#E7DDCE] bg-white p-1.5 shadow-lg dark:border-slate-700 dark:bg-slate-900">
                <button type="button" className="flex min-h-11 w-full items-center gap-2 rounded-xl px-3 text-sm font-bold hover:bg-slate-100 dark:hover:bg-slate-800"
                  onClick={() => { setMenuId(null); setSubjectForm({ id: subject.id, name: subject.name, examDate: subject.exam_date ?? '', colorKey: subject.color_key, iconKey: subject.icon_key }); }}>
                  <Pencil className="h-4 w-4" /> تعديل
                </button>
                <button type="button" className="flex min-h-11 w-full items-center gap-2 rounded-xl px-3 text-sm font-bold hover:bg-slate-100 dark:hover:bg-slate-800"
                  onClick={() => { setMenuId(null); void run(() => upsertStudySubject({ id: subject.id, name: subject.name, month: subject.target_month, examDate: subject.exam_date, colorKey: subject.color_key, iconKey: subject.icon_key, sortOrder: subject.sort_order, archived: !subject.archived })); }}>
                  <Archive className="h-4 w-4" /> {subject.archived ? 'إلغاء الأرشفة' : 'أرشفة'}
                </button>
                <button type="button" className="flex min-h-11 w-full items-center gap-2 rounded-xl px-3 text-sm font-bold text-rose-600 hover:bg-rose-50 dark:hover:bg-rose-500/10"
                  onClick={() => {
                    setMenuId(null);
                    if (window.confirm(`تمسح مادة «${subject.name}»؟ هيتمسح معاها ${mats.length} عنصر و${exps.length} شرح، ومش هينفع ترجعهم.`)) {
                      void run(() => deleteStudySubject(subject.id), 'اتمسحت المادة.');
                      if (openId === subject.id) setOpenId(null);
                    }
                  }}>
                  <Trash2 className="h-4 w-4" /> حذف
                </button>
              </div>
            )}
          </div>
        </div>
        <div className="mt-3" aria-label={`تقدم ${subject.name}: ${progress.percent}%`}>
          <div className="h-2 overflow-hidden rounded-full bg-slate-100 dark:bg-slate-800">
            <div className="h-full rounded-full bg-[#007472] transition-all dark:bg-[#2AC3BB]" style={{ width: `${progress.percent}%` }} />
          </div>
          <p className="mt-1 text-[11px] font-bold text-slate-400">
            {progress.linkedQuizzes
              ? `حليت ${progress.solvedQuizzes} من ${progress.linkedQuizzes} اختبار مرتبط (${progress.percent}%)`
              : 'اربط اختبار بالمادة عشان تقدمك يتحسب هنا'}
          </p>
        </div>
        <button
          type="button"
          onClick={() => { setOpenId(openId === subject.id ? null : subject.id); setDetailTab('materials'); }}
          className="mt-3 min-h-11 w-full rounded-xl bg-[#007472]/10 text-sm font-black text-[#007472] transition hover:bg-[#007472]/20 dark:text-[#2AC3BB]"
          aria-expanded={openId === subject.id}
        >
          {openId === subject.id ? 'اقفل المادة' : 'افتح المادة'}
        </button>
      </article>
    );
  };

  const materialRow = (subject: StudySubject, material: StudyMaterial) => {
    const { label, Icon } = KIND_META[material.kind];
    return (
      <li key={material.id} className="flex items-center gap-3 rounded-2xl border border-[#E7DDCE] bg-white p-3 dark:border-slate-800 dark:bg-slate-900/60">
        <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-[#007472]/10 text-[#007472] dark:text-[#2AC3BB]">
          <Icon className="h-5 w-5" />
        </span>
        <div className="min-w-0 flex-1">
          <p className="truncate text-sm font-black text-slate-900 dark:text-white">{material.title}</p>
          <p className="mt-0.5 text-xs font-bold text-slate-500 dark:text-slate-400">
            {label} · محفوظ حتى {fmtDate(material.visible_until)}
            {material.note && ` · ${material.note}`}
          </p>
        </div>
        {material.kind === 'quiz' && material.source_ref && (
          <button type="button" onClick={() => onStartQuiz(material.source_ref as string)}
            className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-xl bg-[#007472] px-3.5 text-xs font-black text-white hover:bg-[#005E5C]">
            <Play className="h-4 w-4" /> حل
          </button>
        )}
        {material.kind === 'link' && material.source_ref && (
          <a href={material.source_ref} target="_blank" rel="noreferrer"
            className="inline-flex min-h-11 shrink-0 items-center rounded-xl bg-[#007472] px-3.5 text-xs font-black text-white hover:bg-[#005E5C]">
            افتح
          </a>
        )}
        <button type="button" aria-label={`اشرحلي ${material.title}`} onClick={() => void askExplain(subject, material)}
          className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-violet-600 hover:bg-violet-500/10 dark:text-violet-300">
          <Sparkles className="h-5 w-5" />
        </button>
        <button type="button" aria-label={`تعديل ${material.title}`}
          onClick={() => setMaterialForm({ subjectId: subject.id, editingId: material.id, kind: material.kind, title: material.title, sourceRef: material.source_ref ?? '', note: material.note ?? '' })}
          className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800">
          <Pencil className="h-4 w-4" />
        </button>
        <button type="button" aria-label={`حذف ${material.title}`}
          onClick={() => { if (window.confirm(`تمسح «${material.title}» من المادة؟`)) void run(() => deleteStudyMaterial(material.id), 'اتمسح العنصر.'); }}
          className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-rose-600 hover:bg-rose-50 dark:hover:bg-rose-500/10">
          <Trash2 className="h-4 w-4" />
        </button>
      </li>
    );
  };

  const subjectDetail = (subject: StudySubject) => {
    const mats = materialsOf(subject.id);
    const exps = explanationsOf(subject.id);
    const quizMats = mats.filter((m) => m.kind === 'quiz');
    const tabs = [
      { id: 'materials' as const, label: `المواد (${mats.length}/${limits.materials_per_subject})` },
      { id: 'explanations' as const, label: `الشروحات (${exps.length}/${limits.explanations_per_subject})` },
      { id: 'quizzes' as const, label: `اختباراتي (${quizMats.length})` },
    ];
    return (
      <section className="rounded-3xl border border-[#007472]/30 bg-white/80 p-4 dark:border-slate-700 dark:bg-slate-900/60 sm:p-5" aria-label={`تفاصيل مادة ${subject.name}`}>
        <div className="flex flex-wrap items-center gap-2">
          <h3 className="flex-1 text-lg font-black text-slate-900 dark:text-white">{subject.name}</h3>
          <button type="button" onClick={() => void askExplain(subject, null)}
            className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-violet-400/50 px-4 text-sm font-black text-violet-700 hover:bg-violet-500/10 dark:text-violet-300">
            <Sparkles className="h-4 w-4" /> اشرحلي بالAI
          </button>
          <button type="button" onClick={() => startCreateQuiz(subject)}
            className="inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#EE8361] px-4 text-sm font-black text-[#14100c] hover:brightness-110">
            <ListChecks className="h-4 w-4" /> اعملّي اختبار
          </button>
        </div>
        <p className="mt-2 text-xs font-bold leading-6 text-slate-500 dark:text-slate-400">
          «اشرحلي» بيتحسب طلب كوزمو من حدّك اليومي ({limits.cosmo_per_day} في باقة {TIER_LABEL[limits.tier]})،
          و«اعملّي اختبار» بيروح لمسار الإنشاء العادي بنفس حدود الملفات اليومية ({limits.files_per_day} مرة).
          الشروحات والعناصر محفوظة {limits.retention_days} يوم في باقتك.
        </p>
        <div className="mt-4 flex gap-2" role="tablist" aria-label="أقسام المادة">
          {tabs.map((tab) => (
            <button key={tab.id} type="button" role="tab" aria-selected={detailTab === tab.id}
              onClick={() => setDetailTab(tab.id)}
              className={`min-h-11 flex-1 rounded-xl px-2 text-sm font-black transition ${detailTab === tab.id ? 'bg-[#007472] text-white' : 'border border-[#E7DDCE] text-slate-600 hover:border-[#007472] dark:border-slate-700 dark:text-slate-300'}`}>
              {tab.label}
            </button>
          ))}
        </div>

        {detailTab === 'materials' && (
          <div className="mt-4">
            {mats.length ? (
              <ul className="space-y-2">{mats.map((m) => materialRow(subject, m))}</ul>
            ) : (
              <div className="grid gap-3 sm:grid-cols-3">
                {[
                  { title: 'ضيف أول عنصر', body: 'ملف أو ملاحظة أو رابط تلخيص — كل حاجة تخص المادة تتجمع هنا.', action: () => setMaterialForm({ subjectId: subject.id, editingId: null, kind: 'note', title: '', sourceRef: '', note: '' }) },
                  { title: 'اشرحلي المادة', body: 'كوزمو يشرحلك أهم محاور المادة، وتحفظ الشرح جواها.', action: () => void askExplain(subject, null) },
                  { title: 'اعمل اختبار', body: 'اختبار على المادة من مسار الإنشاء، ويتربط بيها بعد ما يخلص.', action: () => startCreateQuiz(subject) },
                ].map((card) => (
                  <button key={card.title} type="button" onClick={card.action}
                    className="rounded-2xl border border-dashed border-[#007472]/40 p-4 text-start transition hover:bg-[#007472]/5">
                    <span className="block text-sm font-black text-[#007472] dark:text-[#2AC3BB]">{card.title}</span>
                    <span className="mt-1 block text-xs font-bold leading-6 text-slate-500 dark:text-slate-400">{card.body}</span>
                  </button>
                ))}
              </div>
            )}
            <button type="button" disabled={busy}
              onClick={() => setMaterialForm({ subjectId: subject.id, editingId: null, kind: 'note', title: '', sourceRef: '', note: '' })}
              className="mt-4 inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#007472] px-5 text-sm font-black text-white hover:bg-[#005E5C] disabled:opacity-50">
              <Plus className="h-4 w-4" /> ضيف عنصر ({mats.length}/{limits.materials_per_subject})
            </button>
          </div>
        )}

        {detailTab === 'explanations' && (
          <div className="mt-4 space-y-3">
            {exps.length ? exps.map((exp) => (
              <article key={exp.id} className="rounded-2xl border border-[#E7DDCE] bg-[#FCF6EE] p-4 dark:border-slate-800 dark:bg-slate-900/60">
                <div className="flex items-start gap-2">
                  <h4 className="flex-1 text-sm font-black text-slate-900 dark:text-white">{exp.title}</h4>
                  <span className="shrink-0 rounded-full bg-violet-500/10 px-2.5 py-1 text-[11px] font-black text-violet-700 dark:text-violet-300">
                    {exp.source_kind === 'cosmo' ? 'شرح كوزمو' : 'ملاحظتي'}
                  </span>
                  <button type="button" aria-label={`حذف شرح ${exp.title}`}
                    onClick={() => { if (window.confirm(`تمسح شرح «${exp.title}»؟`)) void run(() => deleteStudyExplanation(exp.id), 'اتمسح الشرح.'); }}
                    className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-rose-600 hover:bg-rose-50 dark:hover:bg-rose-500/10">
                    <Trash2 className="h-4 w-4" />
                  </button>
                </div>
                <p className="whitespace-pre-wrap text-sm leading-7 text-slate-700 dark:text-slate-200">{exp.body_md}</p>
                <p className="mt-2 text-[11px] font-bold text-slate-400">محفوظ حتى {fmtDate(exp.visible_until)} — الترقية بتطوّل الاحتفاظ.</p>
              </article>
            )) : (
              <p className="rounded-2xl border border-dashed border-slate-300 p-5 text-sm font-bold leading-7 text-slate-500 dark:border-slate-700 dark:text-slate-400">
                لسه مفيش شروحات محفوظة في المادة دي. دوس «اشرحلي بالAI» فوق، وبعد ما الشرح يوصلك احفظه هنا عشان ترجعله أي وقت
                (لحد {limits.explanations_per_subject} شرح في باقتك، محفوظ {limits.retention_days} يوم).
              </p>
            )}
          </div>
        )}

        {detailTab === 'quizzes' && (
          <div className="mt-4">
            {quizMats.length ? (
              <ul className="space-y-2">{quizMats.map((m) => materialRow(subject, m))}</ul>
            ) : (
              <p className="rounded-2xl border border-dashed border-slate-300 p-5 text-sm font-bold leading-7 text-slate-500 dark:border-slate-700 dark:text-slate-400">
                مفيش اختبارات مرتبطة بالمادة دي لسه. «اعملّي اختبار» فوق بيوديك للإنشاء، ولما ترجع هنا هنعرض عليك تربطه بالمادة.
              </p>
            )}
          </div>
        )}
      </section>
    );
  };

  const inputCls = 'min-h-11 w-full rounded-xl border border-[#E7DDCE] bg-white px-3 text-sm font-bold text-slate-900 outline-none focus:border-[#007472] dark:border-slate-700 dark:bg-slate-900 dark:text-white';

  return (
    <section className="space-y-5 rounded-3xl border border-[#E7DDCE] bg-[#FCF6EE] p-4 dark:border-slate-800 dark:bg-slate-900/40 sm:p-6" aria-label="مواد الشهر">
      <header>
        <h2 className="text-2xl font-black text-slate-900 dark:text-white">هتذاكر إيه الشهر ده؟</h2>
        <p className="mt-1 text-sm font-bold text-slate-500 dark:text-slate-400">
          مواد {monthName} — اختار موادك، ضيف ملفاتك وشروحاتك، واعمل اختبارات عليها.
        </p>
        <div className="mt-4 rounded-2xl border border-[#E7DDCE] bg-white p-4 dark:border-slate-800 dark:bg-slate-900/60">
          <div className="flex flex-wrap items-center gap-2 text-sm font-black text-slate-900 dark:text-white">
            <span>باقة {TIER_LABEL[limits.tier]}</span>
            <span className="text-slate-400">·</span>
            <span>مواد الشهر {hub.usage.subjects}/{limits.subjects_per_month}</span>
            <span className="text-slate-400">·</span>
            <span>الاحتفاظ {limits.retention_days} يوم</span>
            <span className="text-slate-400">·</span>
            <span>كوزمو {limits.cosmo_per_day}/يوم</span>
            <button type="button" onClick={() => onNavigate('billing')}
              className="ms-auto min-h-11 rounded-xl bg-[#EE8361] px-4 text-sm font-black text-[#14100c] hover:brightness-110">
              رقّي باقتك
            </button>
          </div>
          <div className="mt-3 h-2.5 overflow-hidden rounded-full bg-slate-100 dark:bg-slate-800" role="progressbar"
            aria-valuenow={hub.usage.subjects} aria-valuemax={limits.subjects_per_month} aria-label="استخدام مواد الشهر">
            <div className={`h-full rounded-full transition-all ${usagePercent >= 100 ? 'bg-[#EE8361]' : 'bg-[#007472] dark:bg-[#2AC3BB]'}`} style={{ width: `${usagePercent}%` }} />
          </div>
          {focusDraft === null ? (
            <p className="mt-3 text-sm font-bold leading-7 text-slate-600 dark:text-slate-300">
              {hub.month_focus?.focus
                ? <>تركيز الشهر: <b>{hub.month_focus.focus}</b></>
                : 'لسه ما كتبتش تركيز الشهر — جملة واحدة بتقول هتركز على إيه بتفرق.'}
              <button type="button" onClick={() => setFocusDraft(hub.month_focus?.focus ?? '')}
                className="ms-2 min-h-11 font-black text-[#007472] dark:text-[#2AC3BB]">
                {hub.month_focus?.focus ? 'عدّل' : 'اكتب تركيز الشهر'}
              </button>
            </p>
          ) : (
            <form className="mt-3 flex flex-wrap gap-2" onSubmit={(e) => {
              e.preventDefault();
              void run(() => setStudyMonthFocus(hub.month, focusDraft.trim(), hub.month_focus?.goal_quizzes ?? null), 'اتحفظ تركيز الشهر.');
              setFocusDraft(null);
            }}>
              <input autoFocus value={focusDraft} onChange={(e) => setFocusDraft(e.target.value)} maxLength={500}
                placeholder="مثال: أخلّص التشريح والفسيولوجي قبل امتحان آخر الشهر" className={`${inputCls} flex-1`} aria-label="تركيز الشهر" />
              <button type="submit" disabled={busy} className="min-h-11 rounded-xl bg-[#007472] px-5 text-sm font-black text-white hover:bg-[#005E5C] disabled:opacity-50">احفظ</button>
              <button type="button" onClick={() => setFocusDraft(null)} className="min-h-11 rounded-xl border border-[#E7DDCE] px-4 text-sm font-black dark:border-slate-700">إلغاء</button>
            </form>
          )}
        </div>
      </header>

      {notice && (
        <div role="alert" className="flex flex-wrap items-center gap-3 rounded-2xl border border-amber-300/70 bg-amber-50 p-4 text-sm font-bold leading-7 text-amber-900 dark:border-amber-500/30 dark:bg-amber-500/10 dark:text-amber-200">
          <span className="flex-1">{notice.text}</span>
          {notice.upgrade && (
            <button type="button" onClick={() => onNavigate('billing')} className="min-h-11 rounded-xl bg-[#EE8361] px-4 font-black text-[#14100c] hover:brightness-110">
              شوف الباقات
            </button>
          )}
          <button type="button" aria-label="اقفل التنبيه" onClick={() => setNotice(null)} className="flex h-11 w-11 items-center justify-center rounded-xl hover:bg-amber-100 dark:hover:bg-amber-500/20">
            <X className="h-4 w-4" />
          </button>
        </div>
      )}

      {pending && pendingQuiz && hub.subjects.some((s) => s.id === pending.subjectId) && (
        <div className="flex flex-wrap items-center gap-3 rounded-2xl border border-[#007472]/40 bg-[#007472]/5 p-4 text-sm font-bold leading-7 text-slate-700 dark:text-slate-200" role="status">
          <span className="flex-1">
            عملت اختبار «{pendingQuiz.title}» — تربطه بمادة «{pending.subjectName}» عشان يظهر في اختباراتها وتقدمك يتحسب؟
          </span>
          <button type="button" disabled={busy} className="min-h-11 rounded-xl bg-[#007472] px-4 font-black text-white hover:bg-[#005E5C] disabled:opacity-50"
            onClick={() => void run(async () => {
              await addStudyMaterial({ subjectId: pending.subjectId, kind: 'quiz', title: pendingQuiz.title, sourceRef: pendingQuiz.id, note: null });
              clearPendingQuizLink();
            }, 'اتربط الاختبار بالمادة.')}>
            اربطه بالمادة
          </button>
          <button type="button" onClick={() => { clearPendingQuizLink(); void reload(); }}
            className="min-h-11 rounded-xl border border-[#E7DDCE] px-4 font-black dark:border-slate-700">
            لا، شكرًا
          </button>
        </div>
      )}

      {activeSubjects.length === 0 && !subjectForm ? (
        <div className="rounded-3xl border border-dashed border-[#007472]/40 bg-white/70 p-6 text-center dark:bg-slate-900/60">
          <BookOpen className="mx-auto h-10 w-10 text-[#007472] dark:text-[#2AC3BB]" />
          <h3 className="mt-3 text-lg font-black text-slate-900 dark:text-white">اختار أول مادة للشهر ده</h3>
          <p className="mx-auto mt-2 max-w-md text-sm font-bold leading-7 text-slate-500 dark:text-slate-400">
            المادة هي بيت كل حاجة: ملفاتك وملاحظاتك وشروحات كوزمو واختباراتك عليها.
            باقتك {TIER_LABEL[limits.tier]} بتسمح بـ{limits.subjects_per_month} مادة في الشهر،
            وكل مادة فيها لحد {limits.materials_per_subject} عنصر و{limits.explanations_per_subject} شرح محفوظ {limits.retention_days} يوم.
          </p>
          <div className="mt-4 flex flex-wrap justify-center gap-2">
            {SUGGESTIONS.map((name) => (
              <button key={name} type="button"
                onClick={() => setSubjectForm({ id: null, name, examDate: '', colorKey: 'turquoise', iconKey: 'book' })}
                className="min-h-11 rounded-full border border-[#007472]/40 px-4 text-sm font-black text-[#007472] hover:bg-[#007472]/10 dark:text-[#2AC3BB]">
                {name}
              </button>
            ))}
          </div>
          <button type="button"
            onClick={() => setSubjectForm({ id: null, name: '', examDate: '', colorKey: 'turquoise', iconKey: 'book' })}
            className="mt-5 inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#EE8361] px-6 text-sm font-black text-[#14100c] hover:brightness-110">
            <Plus className="h-4 w-4" /> ضيف مادة
          </button>
        </div>
      ) : (
        <>
          <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
            {activeSubjects.map(subjectCard)}
          </div>
          <button type="button" disabled={busy}
            onClick={() => setSubjectForm({ id: null, name: '', examDate: '', colorKey: 'turquoise', iconKey: 'book' })}
            className="inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#EE8361] px-6 text-sm font-black text-[#14100c] hover:brightness-110 disabled:opacity-50">
            <Plus className="h-4 w-4" /> ضيف مادة ({hub.usage.subjects}/{limits.subjects_per_month})
          </button>
          {archivedSubjects.length > 0 && (
            <details>
              <summary className="min-h-11 cursor-pointer py-2 text-sm font-black text-slate-500 dark:text-slate-400">
                مواد مؤرشفة ({archivedSubjects.length})
              </summary>
              <div className="mt-2 grid gap-4 md:grid-cols-2 xl:grid-cols-3">{archivedSubjects.map(subjectCard)}</div>
            </details>
          )}
        </>
      )}

      {openSubject && subjectDetail(openSubject)}

      {explain && (
        <section className="rounded-3xl border border-violet-300/60 bg-violet-50 p-5 dark:border-violet-500/30 dark:bg-violet-500/10" aria-label="شرح كوزمو">
          <div className="flex items-center gap-2">
            <Sparkles className="h-5 w-5 text-violet-600 dark:text-violet-300" />
            <h3 className="flex-1 text-base font-black text-slate-900 dark:text-white">
              شرح كوزمو — {explain.material ? explain.material.title : explain.subject.name}
            </h3>
            <button type="button" aria-label="اقفل الشرح" onClick={() => setExplain(null)}
              className="flex h-11 w-11 items-center justify-center rounded-xl hover:bg-violet-100 dark:hover:bg-violet-500/20">
              <X className="h-4 w-4" />
            </button>
          </div>
          {explain.state === 'asking' && (
            <p className="mt-3 flex items-center gap-2 text-sm font-bold text-slate-600 dark:text-slate-300">
              <Loader2 className="h-5 w-5 animate-spin" /> كوزمو بيجهز الشرح… ده بيتحسب طلب من حدّك اليومي ({limits.cosmo_per_day}).
            </p>
          )}
          {explain.state === 'failed' && (
            <div className="mt-3">
              <p className="text-sm font-bold leading-7 text-slate-600 dark:text-slate-300" role="alert">
                كوزمو ما قدرش يرد المرة دي — ممكن يكون حدّك اليومي ({limits.cosmo_per_day} طلب) خلص، أو الاتصال وقع.
                ما اتحفظش شرح فاضي، وموادك زي ما هي.
              </p>
              <button type="button" onClick={() => void askExplain(explain.subject, explain.material)}
                className="mt-3 min-h-11 rounded-xl bg-[#007472] px-5 text-sm font-black text-white hover:bg-[#005E5C]">
                جرّب تاني
              </button>
            </div>
          )}
          {explain.state === 'done' && (
            <>
              <p className="mt-3 whitespace-pre-wrap text-sm leading-8 text-slate-700 dark:text-slate-200">{explain.text}</p>
              {explain.saved ? (
                <p className="mt-4 text-sm font-black text-[#007472] dark:text-[#2AC3BB]" role="status">
                  اتحفظ الشرح في مادة «{explain.subject.name}» — هتلاقيه في تبويب الشروحات، محفوظ {limits.retention_days} يوم.
                </p>
              ) : (
                <button type="button" disabled={busy}
                  onClick={() => void run(async () => {
                    await addStudyExplanation({
                      subjectId: explain.subject.id,
                      title: `شرح ${explain.material ? explain.material.title : explain.subject.name}`,
                      bodyMd: explain.text.slice(0, 32768),
                      sourceKind: 'cosmo',
                      materialId: explain.material?.id ?? null,
                    });
                    setExplain({ ...explain, saved: true });
                  })}
                  className="mt-4 min-h-11 rounded-xl bg-[#007472] px-5 text-sm font-black text-white hover:bg-[#005E5C] disabled:opacity-50">
                  احفظ الشرح في المادة
                </button>
              )}
            </>
          )}
        </section>
      )}

      {subjectForm && (
        <form className="rounded-3xl border border-[#E7DDCE] bg-white p-5 dark:border-slate-800 dark:bg-slate-900/60"
          onSubmit={(e) => {
            e.preventDefault();
            const form = subjectForm;
            void run(async () => {
              await upsertStudySubject({
                id: form.id, name: form.name.trim(), month: hub.month,
                examDate: form.examDate || null, colorKey: form.colorKey, iconKey: form.iconKey,
                sortOrder: form.id ? (hub.subjects.find((s) => s.id === form.id)?.sort_order ?? 0) : hub.subjects.length,
                archived: form.id ? Boolean(hub.subjects.find((s) => s.id === form.id)?.archived) : false,
              });
              setSubjectForm(null);
            }, form.id ? 'اتعدلت المادة.' : 'اتضافت المادة — افتحها وضيف أول عنصر.');
          }}>
          <h3 className="text-base font-black text-slate-900 dark:text-white">{subjectForm.id ? 'تعديل المادة' : 'مادة جديدة للشهر ده'}</h3>
          <div className="mt-4 grid gap-4 sm:grid-cols-2">
            <label className="block">
              <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">اسم المادة</span>
              <input autoFocus required maxLength={120} value={subjectForm.name}
                onChange={(e) => setSubjectForm({ ...subjectForm, name: e.target.value })}
                placeholder="مثال: تشريح" className={inputCls} />
            </label>
            <label className="block">
              <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">تاريخ الامتحان (اختياري)</span>
              <input type="date" value={subjectForm.examDate}
                onChange={(e) => setSubjectForm({ ...subjectForm, examDate: e.target.value })} className={inputCls} />
            </label>
          </div>
          <span className="mb-1.5 mt-4 block text-xs font-black text-slate-500 dark:text-slate-400">لون المادة</span>
          <div className="flex flex-wrap gap-2" role="group" aria-label="لون المادة">
            {Object.entries(STUDY_COLORS).map(([key, colors]) => (
              <button key={key} type="button" aria-label={`لون ${key}`} aria-pressed={subjectForm.colorKey === key}
                onClick={() => setSubjectForm({ ...subjectForm, colorKey: key })}
                className={`h-11 w-11 rounded-xl ${colors.chip} ${subjectForm.colorKey === key ? 'ring-2 ring-slate-900 ring-offset-2 dark:ring-white' : ''}`} />
            ))}
          </div>
          <span className="mb-1.5 mt-4 block text-xs font-black text-slate-500 dark:text-slate-400">أيقونة المادة</span>
          <div className="flex flex-wrap gap-2" role="group" aria-label="أيقونة المادة">
            {STUDY_ICON_KEYS.map((key) => {
              const Icon = ICONS[key];
              return (
                <button key={key} type="button" aria-label={`أيقونة ${key}`} aria-pressed={subjectForm.iconKey === key}
                  onClick={() => setSubjectForm({ ...subjectForm, iconKey: key })}
                  className={`flex h-11 w-11 items-center justify-center rounded-xl border ${subjectForm.iconKey === key ? 'border-[#007472] bg-[#007472]/10 text-[#007472] dark:text-[#2AC3BB]' : 'border-[#E7DDCE] text-slate-500 dark:border-slate-700'}`}>
                  <Icon className="h-5 w-5" />
                </button>
              );
            })}
          </div>
          <div className="mt-5 flex gap-2">
            <button type="submit" disabled={busy || !subjectForm.name.trim()}
              className="min-h-11 rounded-xl bg-[#EE8361] px-6 text-sm font-black text-[#14100c] hover:brightness-110 disabled:opacity-50">
              {subjectForm.id ? 'احفظ التعديل' : `ضيف المادة (${hub.usage.subjects}/${limits.subjects_per_month})`}
            </button>
            <button type="button" onClick={() => setSubjectForm(null)}
              className="min-h-11 rounded-xl border border-[#E7DDCE] px-5 text-sm font-black dark:border-slate-700">إلغاء</button>
          </div>
        </form>
      )}

      {materialForm && (
        <form className="rounded-3xl border border-[#E7DDCE] bg-white p-5 dark:border-slate-800 dark:bg-slate-900/60"
          onSubmit={(e) => {
            e.preventDefault();
            const form = materialForm;
            void run(async () => {
              // No server update RPC: add the edited copy first, then delete
              // the old row, so a cap refusal never loses the original.
              await addStudyMaterial({
                subjectId: form.subjectId, kind: form.kind, title: form.title.trim(),
                sourceRef: form.sourceRef.trim() || null, note: form.note.trim() || null,
              });
              if (form.editingId) await deleteStudyMaterial(form.editingId);
              setMaterialForm(null);
            }, materialForm.editingId ? 'اتعدل العنصر.' : 'اتضاف العنصر للمادة.');
          }}>
          <h3 className="text-base font-black text-slate-900 dark:text-white">{materialForm.editingId ? 'تعديل العنصر' : 'عنصر جديد في المادة'}</h3>
          <div className="mt-4 flex flex-wrap gap-2" role="group" aria-label="نوع العنصر">
            {(Object.keys(KIND_META) as StudyMaterialKind[]).map((kind) => {
              const { label, Icon } = KIND_META[kind];
              return (
                <button key={kind} type="button" aria-pressed={materialForm.kind === kind}
                  onClick={() => setMaterialForm({ ...materialForm, kind, sourceRef: '' })}
                  className={`inline-flex min-h-11 items-center gap-2 rounded-xl px-4 text-sm font-black ${materialForm.kind === kind ? 'bg-[#007472] text-white' : 'border border-[#E7DDCE] text-slate-600 dark:border-slate-700 dark:text-slate-300'}`}>
                  <Icon className="h-4 w-4" /> {label}
                </button>
              );
            })}
          </div>
          <div className="mt-4 grid gap-4 sm:grid-cols-2">
            <label className="block">
              <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">العنوان</span>
              <input autoFocus required maxLength={200} value={materialForm.title}
                onChange={(e) => setMaterialForm({ ...materialForm, title: e.target.value })}
                placeholder={materialForm.kind === 'file' ? 'اسم الملف أو المحاضرة' : 'عنوان العنصر'} className={inputCls} />
            </label>
            {materialForm.kind === 'quiz' && (
              <label className="block">
                <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">اختر اختبار من اختباراتك</span>
                <select required value={materialForm.sourceRef}
                  onChange={(e) => {
                    const quiz = ownQuizzes.find((q) => q.id === e.target.value);
                    setMaterialForm({ ...materialForm, sourceRef: e.target.value, title: materialForm.title || quiz?.title || '' });
                  }} className={inputCls}>
                  <option value="">— اختر —</option>
                  {ownQuizzes.map((q) => <option key={q.id} value={q.id}>{q.title}</option>)}
                </select>
              </label>
            )}
            {materialForm.kind === 'link' && (
              <label className="block">
                <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">الرابط (https)</span>
                <input required type="url" pattern="https://.*" dir="ltr" value={materialForm.sourceRef}
                  onChange={(e) => setMaterialForm({ ...materialForm, sourceRef: e.target.value })}
                  placeholder="https://…" className={inputCls} />
              </label>
            )}
            {materialForm.kind === 'file' && (
              <p className="self-end text-xs font-bold leading-6 text-slate-500 dark:text-slate-400">
                الملف نفسه بيترفع من مسار الإنشاء أو كوزمو (بيتمسح بعد 3 ساعات/3 أيام)، وهنا بتحفظ اسمه وملاحظتك عنه عشان يفضل مربوط بالمادة.
              </p>
            )}
          </div>
          <label className="mt-4 block">
            <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">
              {materialForm.kind === 'note' ? 'نص الملاحظة' : 'ملاحظة (اختياري)'}
            </span>
            <textarea rows={3} maxLength={2000} value={materialForm.note}
              onChange={(e) => setMaterialForm({ ...materialForm, note: e.target.value })}
              placeholder="أهم ما في العنصر ده…" className={`${inputCls} py-2.5 leading-7`} />
          </label>
          <div className="mt-5 flex gap-2">
            <button type="submit" disabled={busy || !materialForm.title.trim()}
              className="min-h-11 rounded-xl bg-[#007472] px-6 text-sm font-black text-white hover:bg-[#005E5C] disabled:opacity-50">
              {materialForm.editingId ? 'احفظ التعديل' : 'ضيف العنصر'}
            </button>
            <button type="button" onClick={() => setMaterialForm(null)}
              className="min-h-11 rounded-xl border border-[#E7DDCE] px-5 text-sm font-black dark:border-slate-700">إلغاء</button>
          </div>
        </form>
      )}
    </section>
  );
}
