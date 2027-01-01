import React from 'react';
import {
  Archive, BookOpen, Calculator, Check, ChevronDown, Code2, Download, Dumbbell, FileText,
  FlaskConical, Globe2, HeartPulse, Languages, Leaf, Link2, ListChecks, Loader2,
  MoreHorizontal, Music, NotebookPen, Palette, Pencil, Play, Plus, Scale,
  Sparkles, Trash2, Upload, X,
} from 'lucide-react';
import { askAI } from '../../services/aiWorkerClient';
import {
  addStudyExplanation, addStudyMaterial, clearPendingQuizLink, deleteStudyExplanation,
  deleteStudyMaterial, deleteStudySubject, fetchStudyFileBytes, fetchStudyHub,
  formatStudyFileSize, groupMaterialsByType,
  isLimitError, linkStudyMaterialQuiz, MATERIAL_TYPE_LABEL, progressOf,
  readPendingQuizLink, rememberPendingQuizLink, setStudyMaterialCompleted,
  setStudyMonthFocus, stashStudyQuizFile, STUDY_COLORS, STUDY_FILE_ACCEPT,
  STUDY_ICON_KEYS, StudyHubError, studyErrorMessage, studyFileToAttachment,
  studyTitleFromFileName, TIER_LABEL, unlinkStudyMaterialQuiz, updateStudyMaterial,
  uploadStudyMaterialFile, upsertStudySubject, validateStudyFile,
  type StudyHubData, type StudyMaterial, type StudyMaterialFile, type StudyMaterialKind,
  type StudyMaterialType, type StudySubject,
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

/** Kinds a new material can be; quizzes now live UNDER a material. */
const ADDABLE_KINDS: StudyMaterialKind[] = ['file', 'note', 'link'];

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

/**
 * «مذاكرتي» v3 structure (Youssef's model):
 *   مادة → محاضرات | سكاشن → كل محاضرة/سكشن ليه شرحه بالAI واختباراته
 *   وحالة إكماله (مكتمل/غير مكتمل)، وتقدم المادة = المكتمل من الكل.
 */
export default function StudySubjects({ userId, quizzes, completions, onStartQuiz, onNavigate }: Props) {
  const [hub, setHub] = React.useState<StudyHubData | null>(null);
  const [loadError, setLoadError] = React.useState('');
  const [notice, setNotice] = React.useState<{ text: string; upgrade: boolean } | null>(null);
  const [openId, setOpenId] = React.useState<string | null>(null);
  const [detailTab, setDetailTab] = React.useState<StudyMaterialType>('lecture');
  const [menuId, setMenuId] = React.useState<string | null>(null);
  const [expandedExpId, setExpandedExpId] = React.useState<string | null>(null);
  const [linkPicker, setLinkPicker] = React.useState<{ materialId: string; quizId: string } | null>(null);
  const [subjectForm, setSubjectForm] = React.useState<null | {
    id: string | null; name: string; examDate: string; colorKey: string; iconKey: string;
  }>(null);
  const [materialForm, setMaterialForm] = React.useState<null | {
    subjectId: string; editingId: string | null; materialType: StudyMaterialType;
    kind: StudyMaterialKind; title: string; sourceRef: string; note: string;
    /** Newly picked file to upload on submit (replace when editing). */
    pickedFile: File | null;
    fileError: string;
    uploading: boolean;
    uploadPercent: number | null;
    dragActive: boolean;
    /** The ready stored file of the material being edited, if any. */
    existingFile: StudyMaterialFile | null;
    existingVisibleUntil: string | null;
    /** Legacy name-only file (no bytes stored) awaiting a real upload. */
    legacyFileName: string | null;
  }>(null);
  const fileInputRef = React.useRef<HTMLInputElement | null>(null);
  const [fileAction, setFileAction] = React.useState<null | { materialId: string; action: 'open' | 'download' }>(null);
  const [quizPrepId, setQuizPrepId] = React.useState<string | null>(null);
  const [focusDraft, setFocusDraft] = React.useState<string | null>(null);
  const [explain, setExplain] = React.useState<null | {
    subject: StudySubject; material: StudyMaterial;
    state: 'asking' | 'done' | 'failed'; text: string; saved: boolean; errorText: string;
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
    const arabic = err instanceof StudyHubError ? err.arabicMessage : null;
    setNotice({
      text: arabic ?? studyErrorMessage(code, hub?.limits ?? null),
      upgrade: isLimitError(code),
    });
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
  // after the member left for the create flow, to THAT material (user path,
  // never a DB insert).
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
  /** Legacy subject-level explanations (saved before v3, no material). */
  const generalExplanationsOf = (subjectId: string) =>
    explanationsOf(subjectId).filter((e) => !e.material_id);

  const askExplain = async (subject: StudySubject, material: StudyMaterial) => {
    setExplain({ subject, material, state: 'asking', text: '', saved: false, errorText: '' });
    try {
      // A ready stored file is explained FROM ITS BYTES: download them and
      // attach to askAI in Cosmo's own attachment shape. If the download
      // fails we say so — never silently explain from the title alone.
      let attachment: Awaited<ReturnType<typeof studyFileToAttachment>> | undefined;
      let prompt = `اشرحلي ${MATERIAL_TYPE_LABEL[material.material_type]} «${material.title}» من مادة «${subject.name}» شرح مذاكرة واضح بالمصري: الفكرة الأساسية، أهم النقط اللي بتيجي في الامتحان، ومثال سريع.`;
      if (material.kind === 'file' && material.file?.ready) {
        const { file } = await fetchStudyFileBytes(material.id);
        attachment = await studyFileToAttachment(file);
        prompt = `اشرحلي من الملف المرفق «${file.name}» — ده ${MATERIAL_TYPE_LABEL[material.material_type]} «${material.title}» من مادة «${subject.name}». اقرأ الملف نفسه واشرح محتواه شرح مذاكرة واضح بالمصري: الفكرة الأساسية، أهم النقط اللي بتيجي في الامتحان، ومثال سريع من الملف.`;
      }
      const { text } = await askAI(prompt, {
        currentPage: 'study-hub',
        ...(attachment ? { attachment } : {}),
      });
      if (!text?.trim()) throw new Error('empty');
      setExplain({ subject, material, state: 'done', text: text.trim(), saved: false, errorText: '' });
    } catch (err) {
      setExplain({
        subject, material, state: 'failed', text: '', saved: false,
        errorText: err instanceof StudyHubError ? (err.arabicMessage ?? '') : '',
      });
    }
  };

  const startCreateQuiz = async (subject: StudySubject, material: StudyMaterial) => {
    rememberPendingQuizLink({
      subjectId: subject.id, subjectName: subject.name,
      materialId: material.id, materialTitle: material.title,
      startedAt: new Date().toISOString(),
    });
    if (material.kind === 'file' && material.file?.ready) {
      // The actual stored file goes to the create-from-file page (module
      // handoff; QuizCreator takes it on mount) so count/types/instruction
      // are still the member's own choices on the normal user path.
      setQuizPrepId(material.id);
      setNotice(null);
      try {
        const { file } = await fetchStudyFileBytes(material.id);
        stashStudyQuizFile({ file, subjectName: subject.name, materialTitle: material.title });
        try {
          // Existing one-shot hint QuizCreator reads: lands on generate-file
          // (it re-points image files to generate-image itself).
          localStorage.setItem('quizspace_create_mode', 'ocr');
          localStorage.removeItem('quiz_prefill_topic');
        } catch { /* blocked: chooser still opens, handoff still held */ }
        onNavigate('create');
      } catch (err) {
        clearPendingQuizLink();
        fail(err);
      } finally {
        setQuizPrepId(null);
      }
      return;
    }
    try { localStorage.setItem('quiz_prefill_topic', `${subject.name} — ${material.title}`); } catch { /* blocked */ }
    onNavigate('create');
  };

  /** افتح: signed URL -> blob -> object URL in a new tab (real bytes). */
  const openStudyFile = async (material: StudyMaterial) => {
    const win = window.open('', '_blank');
    setFileAction({ materialId: material.id, action: 'open' });
    setNotice(null);
    try {
      const { file } = await fetchStudyFileBytes(material.id);
      const url = URL.createObjectURL(file);
      if (win) {
        win.location.href = url;
      } else {
        const anchor = document.createElement('a');
        anchor.href = url;
        anchor.target = '_blank';
        anchor.rel = 'noreferrer';
        anchor.click();
      }
      window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch (err) {
      win?.close();
      fail(err);
    } finally {
      setFileAction(null);
    }
  };

  /** نزّل: same bytes, saved under the stored file name. */
  const downloadStudyFile = async (material: StudyMaterial) => {
    setFileAction({ materialId: material.id, action: 'download' });
    setNotice(null);
    try {
      const { file } = await fetchStudyFileBytes(material.id);
      const url = URL.createObjectURL(file);
      const anchor = document.createElement('a');
      anchor.href = url;
      anchor.download = file.name;
      anchor.click();
      window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch (err) {
      fail(err);
    } finally {
      setFileAction(null);
    }
  };

  const openMaterialForm = (subjectId: string, materialType: StudyMaterialType, material?: StudyMaterial) => {
    setMaterialForm({
      subjectId,
      editingId: material?.id ?? null,
      materialType: material?.material_type ?? materialType,
      kind: material?.kind ?? 'file',
      title: material?.title ?? '',
      sourceRef: material?.source_ref ?? '',
      note: material?.note ?? '',
      pickedFile: null,
      fileError: '',
      uploading: false,
      uploadPercent: null,
      dragActive: false,
      existingFile: material?.file?.ready ? material.file : null,
      existingVisibleUntil: material?.file?.ready ? material.visible_until : null,
      legacyFileName: material && material.kind === 'file' && !material.file?.ready
        ? (material.file?.name || material.source_ref || null)
        : null,
    });
  };

  const pickStudyFile = (picked: File | null) => {
    if (!picked) return;
    const validation = validateStudyFile(picked);
    setMaterialForm((current) => {
      if (!current) return current;
      if (!validation.ok) return { ...current, pickedFile: null, fileError: validation.error };
      return {
        ...current,
        pickedFile: picked,
        fileError: '',
        // Title autofill from the file name, only while the member hasn't
        // typed one of their own.
        title: current.title.trim() ? current.title : studyTitleFromFileName(picked.name),
      };
    });
  };

  /** Optimistic مكتمل/غير مكتمل: flip locally (progress rolls up at once),
   *  confirm on the server, roll back with an Arabic notice on refusal. */
  const toggleCompleted = async (material: StudyMaterial) => {
    const previous = hub;
    const nextCompleted = !material.completed;
    const materials = hub.materials.map((m) => (m.id === material.id
      ? { ...m, completed: nextCompleted, completed_at: nextCompleted ? new Date().toISOString() : null }
      : m));
    setHub({
      ...hub,
      materials,
      subjects: hub.subjects.map((s) => (s.id === material.subject_id
        ? { ...s, progress: progressOf(materials.filter((m) => m.subject_id === s.id)) }
        : s)),
    });
    setNotice(null);
    try {
      const saved = await setStudyMaterialCompleted(material.id, nextCompleted);
      setHub((current) => (current ? {
        ...current,
        materials: current.materials.map((m) => (m.id === material.id
          ? { ...m, completed: saved.completed, completed_at: saved.completed_at }
          : m)),
      } : current));
    } catch (err) {
      setHub(previous);
      fail(err);
    }
  };

  const subjectCard = (subject: StudySubject) => {
    const colors = STUDY_COLORS[subject.color_key] ?? STUDY_COLORS.turquoise;
    const Icon = ICONS[subject.icon_key] ?? BookOpen;
    const mats = materialsOf(subject.id);
    const exps = explanationsOf(subject.id);
    const { lectures, sections } = groupMaterialsByType(mats);
    const progress = subject.progress;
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
              {lectures.length} محاضرة{sections.length ? ` · ${sections.length} سكشن` : ''}
              {' '}· {mats.length}/{limits.materials_per_subject} عنصر · {exps.length}/{limits.explanations_per_subject} شرح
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
                    if (window.confirm(`تمسح مادة «${subject.name}»؟ هيتمسح معاها ${mats.length} عنصر (محاضرات وسكاشن) و${exps.length} شرح واختباراتهم المرتبطة، ومش هينفع ترجعهم.`)) {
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
            {progress.materials_total
              ? `خلصت ${progress.materials_completed} من ${progress.materials_total} (${progress.percent}%)`
              : 'ضيف أول محاضرة وعلّم عليها مكتملة عشان تقدمك يتحسب هنا'}
          </p>
        </div>
        <button
          type="button"
          onClick={() => { setOpenId(openId === subject.id ? null : subject.id); setDetailTab('lecture'); }}
          className="mt-3 min-h-11 w-full rounded-xl bg-[#007472]/10 text-sm font-black text-[#007472] transition hover:bg-[#007472]/20 dark:text-[#2AC3BB]"
          aria-expanded={openId === subject.id}
        >
          {openId === subject.id ? 'اقفل المادة' : 'افتح المادة'}
        </button>
      </article>
    );
  };

  const materialCard = (subject: StudySubject, material: StudyMaterial) => {
    const { label, Icon } = KIND_META[material.kind];
    const typeLabel = MATERIAL_TYPE_LABEL[material.material_type];
    const linkableQuizzes = ownQuizzes.filter(
      (q) => !material.quizzes.some((linked) => linked.quiz_id === q.id),
    );
    return (
      <li key={material.id} className={`rounded-2xl border bg-white p-3 dark:bg-slate-900/60 ${material.completed ? 'border-[#007472]/50 dark:border-[#2AC3BB]/40' : 'border-[#E7DDCE] dark:border-slate-800'}`}>
        <div className="flex items-center gap-3">
          <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-[#007472]/10 text-[#007472] dark:text-[#2AC3BB]">
            <Icon className="h-5 w-5" />
          </span>
          <div className="min-w-0 flex-1">
            <p className="truncate text-sm font-black text-slate-900 dark:text-white">{material.title}</p>
            <p className="mt-0.5 text-xs font-bold text-slate-500 dark:text-slate-400">
              {typeLabel} · {label} · محفوظ حتى {fmtDate(material.visible_until)}
              {material.note && ` · ${material.note}`}
            </p>
          </div>
          <button
            type="button" aria-pressed={material.completed}
            aria-label={`${material.title}: ${material.completed ? 'مكتمل، دوس عشان يرجع غير مكتمل' : 'غير مكتمل، دوس عشان تعلّمه مكتمل'}`}
            onClick={() => void toggleCompleted(material)}
            className={`inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-xl px-3.5 text-xs font-black transition ${material.completed
              ? 'bg-[#007472] text-white hover:bg-[#005E5C]'
              : 'border border-[#E7DDCE] text-slate-500 hover:border-[#007472] hover:text-[#007472] dark:border-slate-700 dark:text-slate-400 dark:hover:text-[#2AC3BB]'}`}
          >
            {material.completed && <Check className="h-4 w-4" />}
            {material.completed ? 'مكتمل' : 'غير مكتمل'}
          </button>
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
          <button type="button" aria-label={`تعديل ${material.title}`}
            onClick={() => openMaterialForm(subject.id, material.material_type, material)}
            className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800">
            <Pencil className="h-4 w-4" />
          </button>
          <button type="button" aria-label={`حذف ${material.title}`}
            onClick={() => {
              if (window.confirm(`تمسح ${typeLabel} «${material.title}»؟ هيتمسح معاها ${material.explanations.length} شرح و${material.quizzes.length} اختبار مرتبط.`)) {
                void run(() => deleteStudyMaterial(material.id), `اتمسحت ال${typeLabel}.`);
              }
            }}
            className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-rose-600 hover:bg-rose-50 dark:hover:bg-rose-500/10">
            <Trash2 className="h-4 w-4" />
          </button>
        </div>

        {material.kind === 'file' && (
          material.file?.ready ? (
            <div className="mt-3 flex flex-wrap items-center gap-2 rounded-xl bg-[#007472]/5 p-2.5 dark:bg-slate-900/60">
              <FileText className="h-4 w-4 shrink-0 text-[#007472] dark:text-[#2AC3BB]" />
              <span className="min-w-0 flex-1">
                <span className="block truncate text-sm font-black text-slate-900 dark:text-white" dir="auto">{material.file.name}</span>
                <span className="block text-[11px] font-bold text-slate-400">
                  {formatStudyFileSize(material.file.size)} · محفوظ حتى {fmtDate(material.visible_until)}
                </span>
              </span>
              <button type="button" disabled={fileAction?.materialId === material.id}
                onClick={() => void openStudyFile(material)}
                className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-xl bg-[#007472] px-3.5 text-xs font-black text-white hover:bg-[#005E5C] disabled:opacity-50">
                {fileAction?.materialId === material.id && fileAction.action === 'open'
                  ? <Loader2 className="h-4 w-4 animate-spin" /> : null}
                افتح
              </button>
              <button type="button" disabled={fileAction?.materialId === material.id}
                onClick={() => void downloadStudyFile(material)}
                className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-xl border border-[#007472]/40 px-3.5 text-xs font-black text-[#007472] hover:bg-[#007472]/10 disabled:opacity-50 dark:text-[#2AC3BB]">
                {fileAction?.materialId === material.id && fileAction.action === 'download'
                  ? <Loader2 className="h-4 w-4 animate-spin" /> : <Download className="h-4 w-4" />}
                نزّل
              </button>
            </div>
          ) : (
            <p className="mt-3 rounded-xl bg-amber-50 p-2.5 text-xs font-bold leading-6 text-amber-900 dark:bg-amber-500/10 dark:text-amber-200">
              {material.file
                ? `الملف «${material.file.name}» لسه مش جاهز عندنا — ارفع الملف من تعديل عشان يتحفظ هنا فعلًا.`
                : `الملف ده محفوظ بالاسم بس${material.source_ref ? ` («${material.source_ref}»)` : ''} من قبل ما الرفع المباشر يبقى موجود — ارفع الملف نفسه من تعديل عشان تقدر تفتحه وتنزّله وتشرحه وتعمل منه اختبار.`}
            </p>
          )
        )}

        {/* شروحات ال{typeLabel} دي */}
        <div className="mt-3 border-t border-dashed border-[#E7DDCE] pt-3 dark:border-slate-800">
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-xs font-black text-slate-500 dark:text-slate-400">
              شروحات ال{typeLabel} ({material.explanations.length})
            </span>
            <button type="button" onClick={() => void askExplain(subject, material)}
              className="ms-auto inline-flex min-h-11 items-center gap-1.5 rounded-xl border border-violet-400/50 px-3.5 text-xs font-black text-violet-700 hover:bg-violet-500/10 dark:text-violet-300">
              <Sparkles className="h-4 w-4" /> اشرحلي بالAI
            </button>
          </div>
          {material.explanations.length ? (
            <ul className="mt-2 space-y-2">
              {material.explanations.map((exp) => (
                <li key={exp.id} className="rounded-xl bg-[#FCF6EE] p-3 dark:bg-slate-900/60">
                  <div className="flex items-center gap-2">
                    <button type="button" aria-expanded={expandedExpId === exp.id}
                      onClick={() => setExpandedExpId(expandedExpId === exp.id ? null : exp.id)}
                      className="flex min-h-11 flex-1 items-center gap-1.5 text-start text-sm font-black text-slate-900 dark:text-white">
                      <ChevronDown className={`h-4 w-4 shrink-0 transition ${expandedExpId === exp.id ? 'rotate-180' : ''}`} />
                      <span className="min-w-0 flex-1 truncate">{exp.title}</span>
                    </button>
                    <span className="shrink-0 rounded-full bg-violet-500/10 px-2.5 py-1 text-[11px] font-black text-violet-700 dark:text-violet-300">
                      {exp.source_kind === 'cosmo' ? 'شرح كوزمو' : 'ملاحظتي'}
                    </span>
                    <button type="button" aria-label={`حذف شرح ${exp.title}`}
                      onClick={() => { if (window.confirm(`تمسح شرح «${exp.title}»؟`)) void run(() => deleteStudyExplanation(exp.id), 'اتمسح الشرح.'); }}
                      className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-rose-600 hover:bg-rose-50 dark:hover:bg-rose-500/10">
                      <Trash2 className="h-4 w-4" />
                    </button>
                  </div>
                  {expandedExpId === exp.id && (
                    <>
                      <p className="whitespace-pre-wrap text-sm leading-7 text-slate-700 dark:text-slate-200">{exp.body_md}</p>
                      <p className="mt-2 text-[11px] font-bold text-slate-400">محفوظ حتى {fmtDate(exp.visible_until)} — الترقية بتطوّل الاحتفاظ.</p>
                    </>
                  )}
                </li>
              ))}
            </ul>
          ) : (
            <p className="mt-1 text-xs font-bold leading-6 text-slate-400">
              لسه مفيش شرح محفوظ لل{typeLabel} دي — «اشرحلي بالAI» بيشرحها هي بالذات وبيتحفظ الشرح جواها.
            </p>
          )}
        </div>

        {/* اختبارات ال{typeLabel} دي */}
        <div className="mt-3 border-t border-dashed border-[#E7DDCE] pt-3 dark:border-slate-800">
          <div className="flex flex-wrap items-center gap-2">
            <span className="text-xs font-black text-slate-500 dark:text-slate-400">
              اختبارات ال{typeLabel} ({material.quizzes.length})
            </span>
            <span className="ms-auto flex flex-wrap gap-2">
              <button type="button" disabled={quizPrepId === material.id}
                onClick={() => void startCreateQuiz(subject, material)}
                className="inline-flex min-h-11 items-center gap-1.5 rounded-xl bg-[#EE8361] px-3.5 text-xs font-black text-[#14100c] hover:brightness-110 disabled:opacity-50">
                {quizPrepId === material.id
                  ? <><Loader2 className="h-4 w-4 animate-spin" /> بنجيب الملف…</>
                  : <><ListChecks className="h-4 w-4" /> اعملّي اختبار</>}
              </button>
              <button type="button" aria-expanded={linkPicker?.materialId === material.id}
                onClick={() => setLinkPicker(linkPicker?.materialId === material.id ? null : { materialId: material.id, quizId: '' })}
                className="inline-flex min-h-11 items-center gap-1.5 rounded-xl border border-[#007472]/40 px-3.5 text-xs font-black text-[#007472] hover:bg-[#007472]/10 dark:text-[#2AC3BB]">
                <Link2 className="h-4 w-4" /> اربط اختبار موجود
              </button>
            </span>
          </div>
          {material.quizzes.length ? (
            <ul className="mt-2 space-y-2">
              {material.quizzes.map((linked) => (
                <li key={linked.quiz_id} className="flex items-center gap-2 rounded-xl bg-[#007472]/5 p-2.5 dark:bg-slate-900/60">
                  <ListChecks className="h-4 w-4 shrink-0 text-[#007472] dark:text-[#2AC3BB]" />
                  <span className="min-w-0 flex-1 truncate text-sm font-black text-slate-900 dark:text-white">{linked.title}</span>
                  {solvedIds.has(linked.quiz_id) && (
                    <span className="shrink-0 rounded-full bg-[#007472]/10 px-2.5 py-1 text-[11px] font-black text-[#007472] dark:text-[#2AC3BB]">حليته ✓</span>
                  )}
                  <button type="button" onClick={() => onStartQuiz(linked.quiz_id)}
                    className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-xl bg-[#007472] px-3.5 text-xs font-black text-white hover:bg-[#005E5C]">
                    <Play className="h-4 w-4" /> حل
                  </button>
                  <button type="button" aria-label={`فك ربط اختبار ${linked.title} من ${material.title}`}
                    onClick={() => void run(() => unlinkStudyMaterialQuiz(material.id, linked.quiz_id), 'اتفك ربط الاختبار — الاختبار نفسه ما اتمسحش.')}
                    className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800">
                    <X className="h-4 w-4" />
                  </button>
                </li>
              ))}
            </ul>
          ) : (
            <p className="mt-1 text-xs font-bold leading-6 text-slate-400">
              مفيش اختبارات على ال{typeLabel} دي لسه — اعمل اختبار جديد عليها أو اربط اختبار عملته قبل كده.
            </p>
          )}
          {linkPicker?.materialId === material.id && (
            linkableQuizzes.length ? (
              <form className="mt-2 flex flex-wrap gap-2" onSubmit={(e) => {
                e.preventDefault();
                if (!linkPicker.quizId) return;
                void run(async () => {
                  await linkStudyMaterialQuiz(material.id, linkPicker.quizId);
                  setLinkPicker(null);
                }, `اتربط الاختبار بال${typeLabel}.`);
              }}>
                <select required value={linkPicker.quizId} aria-label="اختر اختبار من اختباراتك"
                  onChange={(e) => setLinkPicker({ materialId: material.id, quizId: e.target.value })}
                  className="min-h-11 flex-1 rounded-xl border border-[#E7DDCE] bg-white px-3 text-sm font-bold text-slate-900 outline-none focus:border-[#007472] dark:border-slate-700 dark:bg-slate-900 dark:text-white">
                  <option value="">— اختر اختبار من اختباراتك —</option>
                  {linkableQuizzes.map((q) => <option key={q.id} value={q.id}>{q.title}</option>)}
                </select>
                <button type="submit" disabled={busy || !linkPicker.quizId}
                  className="min-h-11 rounded-xl bg-[#007472] px-5 text-sm font-black text-white hover:bg-[#005E5C] disabled:opacity-50">
                  اربط
                </button>
              </form>
            ) : (
              <p className="mt-2 text-xs font-bold leading-6 text-slate-400">
                مفيش اختبارات من بتاعتك لسه مش مرتبطة بال{typeLabel} دي — «اعملّي اختبار» هيعمل واحد جديد عليها.
              </p>
            )
          )}
        </div>
      </li>
    );
  };

  const subjectDetail = (subject: StudySubject) => {
    const mats = materialsOf(subject.id);
    const { lectures, sections } = groupMaterialsByType(mats);
    const shown = detailTab === 'lecture' ? lectures : sections;
    const generalExps = generalExplanationsOf(subject.id);
    const tabs = [
      { id: 'lecture' as const, label: `محاضرات (${lectures.length})` },
      { id: 'section' as const, label: `سكاشن (${sections.length})` },
    ];
    return (
      <section className="rounded-3xl border border-[#007472]/30 bg-white/80 p-4 dark:border-slate-700 dark:bg-slate-900/60 sm:p-5" aria-label={`تفاصيل مادة ${subject.name}`}>
        <div className="flex flex-wrap items-center gap-2">
          <h3 className="flex-1 text-lg font-black text-slate-900 dark:text-white">{subject.name}</h3>
          <span className="rounded-full bg-[#007472]/10 px-3 py-1.5 text-xs font-black text-[#007472] dark:text-[#2AC3BB]">
            تقدمك {subject.progress.materials_completed}/{subject.progress.materials_total} ({subject.progress.percent}%)
          </span>
        </div>
        <p className="mt-2 text-xs font-bold leading-6 text-slate-500 dark:text-slate-400">
          المادة متقسمة محاضرات وسكاشن (وممكن تكون محاضرات بس). كل محاضرة/سكشن ليه شرحه بالAI واختباراته وحالة إكماله.
          «اشرحلي» بيتحسب طلب كوزمو من حدّك اليومي ({limits.cosmo_per_day} في باقة {TIER_LABEL[limits.tier]})،
          و«اعملّي اختبار» بيروح لمسار الإنشاء العادي بنفس حدود الملفات اليومية ({limits.files_per_day} مرة).
          الشروحات والعناصر محفوظة {limits.retention_days} يوم في باقتك، وحد المادة {limits.materials_per_subject} عنصر
          و{limits.explanations_per_subject} شرح. والملف اللي بترفعه جوّه المحاضرة/السكشن بيتحفظ فعلًا عندنا
          ومكتوب عليه «محفوظ حتى» تاريخه — تفتحه وتنزّله و«اشرحلي» بيقراه نفسه و«اعملّي اختبار» بيولّد منه.
        </p>
        <div className="mt-4 flex gap-2" role="tablist" aria-label="محاضرات وسكاشن المادة">
          {tabs.map((tab) => (
            <button key={tab.id} type="button" role="tab" aria-selected={detailTab === tab.id}
              onClick={() => setDetailTab(tab.id)}
              className={`min-h-11 flex-1 rounded-xl px-2 text-sm font-black transition ${detailTab === tab.id ? 'bg-[#007472] text-white' : 'border border-[#E7DDCE] text-slate-600 hover:border-[#007472] dark:border-slate-700 dark:text-slate-300'}`}>
              {tab.label}
            </button>
          ))}
        </div>

        <div className="mt-4">
          {shown.length ? (
            <ul className="space-y-3">{shown.map((m) => materialCard(subject, m))}</ul>
          ) : detailTab === 'lecture' ? (
            <div className="rounded-2xl border border-dashed border-[#007472]/40 p-5 text-sm font-bold leading-7 text-slate-500 dark:text-slate-400">
              لسه مفيش محاضرات في «{subject.name}». ضيف أول محاضرة (ملف أو ملاحظة أو رابط)، وبعدها هتلاقي جواها
              «اشرحلي بالAI» و«اعملّي اختبار» وزر مكتمل/غير مكتمل — وكل محاضرة تخلصها بتزوّد تقدم المادة.
            </div>
          ) : (
            <div className="rounded-2xl border border-dashed border-slate-300 p-5 text-sm font-bold leading-7 text-slate-500 dark:border-slate-700 dark:text-slate-400">
              مفيش سكاشن في «{subject.name}» — وده عادي، في مواد محاضرات بس. لو المادة ليها سكشن عملي أو تطبيقي، ضيفه هنا
              وهيبقى ليه شرحه واختباراته وحالة إكماله زي المحاضرة بالظبط.
            </div>
          )}
          <button type="button" disabled={busy}
            onClick={() => openMaterialForm(subject.id, detailTab)}
            className="mt-4 inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#007472] px-5 text-sm font-black text-white hover:bg-[#005E5C] disabled:opacity-50">
            <Plus className="h-4 w-4" /> ضيف {MATERIAL_TYPE_LABEL[detailTab]} ({mats.length}/{limits.materials_per_subject})
          </button>
        </div>

        {generalExps.length > 0 && (
          <div className="mt-5 border-t border-dashed border-[#E7DDCE] pt-4 dark:border-slate-800">
            <h4 className="text-sm font-black text-slate-500 dark:text-slate-400">
              شروحات عامة على المادة ({generalExps.length}) — اتحفظت قبل تقسيم المحاضرات والسكاشن
            </h4>
            <ul className="mt-2 space-y-2">
              {generalExps.map((exp) => (
                <li key={exp.id} className="rounded-xl bg-[#FCF6EE] p-3 dark:bg-slate-900/60">
                  <div className="flex items-center gap-2">
                    <button type="button" aria-expanded={expandedExpId === exp.id}
                      onClick={() => setExpandedExpId(expandedExpId === exp.id ? null : exp.id)}
                      className="flex min-h-11 flex-1 items-center gap-1.5 text-start text-sm font-black text-slate-900 dark:text-white">
                      <ChevronDown className={`h-4 w-4 shrink-0 transition ${expandedExpId === exp.id ? 'rotate-180' : ''}`} />
                      <span className="min-w-0 flex-1 truncate">{exp.title}</span>
                    </button>
                    <button type="button" aria-label={`حذف شرح ${exp.title}`}
                      onClick={() => { if (window.confirm(`تمسح شرح «${exp.title}»؟`)) void run(() => deleteStudyExplanation(exp.id), 'اتمسح الشرح.'); }}
                      className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-rose-600 hover:bg-rose-50 dark:hover:bg-rose-500/10">
                      <Trash2 className="h-4 w-4" />
                    </button>
                  </div>
                  {expandedExpId === exp.id && (
                    <p className="whitespace-pre-wrap text-sm leading-7 text-slate-700 dark:text-slate-200">{exp.body_md}</p>
                  )}
                </li>
              ))}
            </ul>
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
          مواد {monthName} — كل مادة متقسمة محاضرات وسكاشن، وكل محاضرة/سكشن ليه شرحه بالAI واختباراته وحالة إكماله.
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

      {pending && pendingQuiz && hub.materials.some((m) => m.id === pending.materialId) && (
        <div className="flex flex-wrap items-center gap-3 rounded-2xl border border-[#007472]/40 bg-[#007472]/5 p-4 text-sm font-bold leading-7 text-slate-700 dark:text-slate-200" role="status">
          <span className="flex-1">
            عملت اختبار «{pendingQuiz.title}» — تربطه بـ«{pending.materialTitle}» في مادة «{pending.subjectName}» عشان يظهر في اختباراتها؟
          </span>
          <button type="button" disabled={busy} className="min-h-11 rounded-xl bg-[#007472] px-4 font-black text-white hover:bg-[#005E5C] disabled:opacity-50"
            onClick={() => void run(async () => {
              await linkStudyMaterialQuiz(pending.materialId, pendingQuiz.id);
              clearPendingQuizLink();
            }, 'اتربط الاختبار بالمحاضرة/السكشن.')}>
            اربطه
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
            المادة بتتقسم محاضرات وسكاشن (وممكن محاضرات بس)، وكل محاضرة/سكشن ليه ملفه وشرحه بالAI واختباراته
            وحالة إكماله — وتقدم المادة بيتحسب من اللي خلصته.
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
              شرح كوزمو — {MATERIAL_TYPE_LABEL[explain.material.material_type]} «{explain.material.title}» ({explain.subject.name})
            </h3>
            <button type="button" aria-label="اقفل الشرح" onClick={() => setExplain(null)}
              className="flex h-11 w-11 items-center justify-center rounded-xl hover:bg-violet-100 dark:hover:bg-violet-500/20">
              <X className="h-4 w-4" />
            </button>
          </div>
          {explain.state === 'asking' && (
            <p className="mt-3 flex items-center gap-2 text-sm font-bold text-slate-600 dark:text-slate-300">
              <Loader2 className="h-5 w-5 animate-spin" />
              {explain.material.kind === 'file' && explain.material.file?.ready
                ? `بنبعت ملف «${explain.material.file.name}» لكوزمو يقراه ويشرح منه…`
                : 'كوزمو بيجهز الشرح…'}
              {' '}ده بيتحسب طلب من حدّك اليومي ({limits.cosmo_per_day}).
            </p>
          )}
          {explain.state === 'failed' && (
            <div className="mt-3">
              <p className="text-sm font-bold leading-7 text-slate-600 dark:text-slate-300" role="alert">
                {explain.errorText
                  ? `${explain.errorText} ما اتعملش شرح من العنوان بس — الشرح لازم يبقى من الملف نفسه.`
                  : `كوزمو ما قدرش يرد المرة دي — ممكن يكون حدّك اليومي (${limits.cosmo_per_day} طلب) خلص، أو الاتصال وقع. ما اتحفظش شرح فاضي، وموادك زي ما هي.`}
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
                  اتحفظ الشرح جوّه {MATERIAL_TYPE_LABEL[explain.material.material_type]} «{explain.material.title}» — محفوظ {limits.retention_days} يوم.
                </p>
              ) : (
                <button type="button" disabled={busy}
                  onClick={() => void run(async () => {
                    await addStudyExplanation({
                      subjectId: explain.subject.id,
                      title: `شرح ${explain.material.title}`,
                      bodyMd: explain.text.slice(0, 32768),
                      sourceKind: 'cosmo',
                      materialId: explain.material.id,
                    });
                    setExplain({ ...explain, saved: true });
                  })}
                  className="mt-4 min-h-11 rounded-xl bg-[#007472] px-5 text-sm font-black text-white hover:bg-[#005E5C] disabled:opacity-50">
                  احفظ الشرح في ال{MATERIAL_TYPE_LABEL[explain.material.material_type]}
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
            }, form.id ? 'اتعدلت المادة.' : 'اتضافت المادة — افتحها وضيف أول محاضرة.');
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
            if (form.uploading) return;
            if (form.kind === 'file' && !form.pickedFile && !form.existingFile && !form.legacyFileName) {
              setMaterialForm({ ...form, fileError: 'اختر ملف الأول — اسحبه هنا أو دوس على مكان الرفع.' });
              return;
            }
            setBusy(true);
            setNotice(null);
            void (async () => {
              try {
                if (form.kind === 'file' && form.pickedFile) {
                  // reserve -> PUT bytes (real %) -> finalize; failure cancels
                  // the pending upload server-side (see uploadStudyMaterialFile).
                  setMaterialForm((current) => (current
                    ? { ...current, uploading: true, uploadPercent: 0, fileError: '' }
                    : current));
                  await uploadStudyMaterialFile({
                    subjectId: form.subjectId,
                    materialType: form.materialType,
                    title: form.title.trim(),
                    note: form.note.trim() || null,
                    file: form.pickedFile,
                    materialId: form.editingId,
                  }, (percent) => setMaterialForm((current) => (current
                    ? { ...current, uploadPercent: percent }
                    : current)));
                } else if (form.editingId) {
                  // Metadata-only edit (incl. ready file kept as-is, legacy
                  // name kept): explanations, quiz links, completion stay.
                  await updateStudyMaterial({
                    materialId: form.editingId, kind: form.kind, materialType: form.materialType,
                    title: form.title.trim(),
                    // For kind=file this preserves the stored reference
                    // untouched; the file itself only changes via replace.
                    sourceRef: form.sourceRef.trim() || null,
                    note: form.note.trim() || null,
                  });
                } else {
                  await addStudyMaterial({
                    subjectId: form.subjectId, kind: form.kind, materialType: form.materialType,
                    title: form.title.trim(), sourceRef: form.sourceRef.trim() || null,
                    note: form.note.trim() || null,
                  });
                }
                setDetailTab(form.materialType);
                setMaterialForm(null);
                await reload();
                setNotice({
                  text: form.kind === 'file' && form.pickedFile
                    ? (form.editingId
                      ? 'اترفع الملف الجديد واستبدل القديم — هتلاقيه في الكارت محفوظ حتى تاريخه.'
                      : `اترفعت ال${MATERIAL_TYPE_LABEL[form.materialType]} بملفها — هتلاقي جواها الشرح والاختبارات وزر افتح/نزّل.`)
                    : form.editingId
                      ? `اتعدلت ال${MATERIAL_TYPE_LABEL[form.materialType]}.`
                      : `اتضافت ال${MATERIAL_TYPE_LABEL[form.materialType]} — هتلاقي جواها الشرح والاختبارات.`,
                  upgrade: false,
                });
              } catch (err) {
                setMaterialForm((current) => (current
                  ? {
                    ...current, uploading: false, uploadPercent: null,
                    fileError: err instanceof StudyHubError ? (err.arabicMessage ?? '') : '',
                  }
                  : current));
                fail(err);
              } finally {
                setBusy(false);
              }
            })();
          }}>
          <h3 className="text-base font-black text-slate-900 dark:text-white">
            {materialForm.editingId ? 'تعديل' : 'إضافة'} {MATERIAL_TYPE_LABEL[materialForm.materialType]} في المادة
          </h3>
          <span className="mb-1.5 mt-4 block text-xs font-black text-slate-500 dark:text-slate-400">دي محاضرة ولا سكشن؟</span>
          <div className="flex flex-wrap gap-2" role="group" aria-label="محاضرة ولا سكشن">
            {(['lecture', 'section'] as StudyMaterialType[]).map((type) => (
              <button key={type} type="button" disabled={materialForm.uploading} aria-pressed={materialForm.materialType === type}
                onClick={() => setMaterialForm({ ...materialForm, materialType: type })}
                className={`min-h-11 rounded-xl px-5 text-sm font-black disabled:opacity-50 ${materialForm.materialType === type ? 'bg-[#007472] text-white' : 'border border-[#E7DDCE] text-slate-600 dark:border-slate-700 dark:text-slate-300'}`}>
                {MATERIAL_TYPE_LABEL[type]}
              </button>
            ))}
          </div>
          <span className="mb-1.5 mt-4 block text-xs font-black text-slate-500 dark:text-slate-400">نوع العنصر</span>
          <div className="flex flex-wrap gap-2" role="group" aria-label="نوع العنصر">
            {(materialForm.kind === 'quiz' ? [...ADDABLE_KINDS, 'quiz' as StudyMaterialKind] : ADDABLE_KINDS).map((kind) => {
              const { label, Icon } = KIND_META[kind];
              return (
                <button key={kind} type="button" disabled={materialForm.uploading} aria-pressed={materialForm.kind === kind}
                  onClick={() => {
                    if (kind === materialForm.kind) return;
                    if (kind !== 'file' && materialForm.existingFile
                      && !window.confirm('العنصر ده ليه ملف محفوظ. لو غيّرت نوعه الملف هيتفك منه. تكمل؟')) return;
                    setMaterialForm({
                      ...materialForm, kind,
                      sourceRef: kind === 'file' ? materialForm.sourceRef : '',
                      pickedFile: kind === 'file' ? materialForm.pickedFile : null,
                      fileError: '',
                    });
                  }}
                  className={`inline-flex min-h-11 items-center gap-2 rounded-xl px-4 text-sm font-black disabled:opacity-50 ${materialForm.kind === kind ? 'bg-[#007472] text-white' : 'border border-[#E7DDCE] text-slate-600 dark:border-slate-700 dark:text-slate-300'}`}>
                  <Icon className="h-4 w-4" /> {label}
                </button>
              );
            })}
          </div>
          <p className="mt-2 text-xs font-bold leading-6 text-slate-400">
            الاختبارات ما بقتش عنصر لوحدها — بعد ما تضيف ال{MATERIAL_TYPE_LABEL[materialForm.materialType]} هتلاقي جواها «اعملّي اختبار» و«اربط اختبار موجود».
          </p>
          <div className="mt-4 grid gap-4 sm:grid-cols-2">
            <label className="block">
              <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">
                عنوان ال{MATERIAL_TYPE_LABEL[materialForm.materialType]}
              </span>
              <input autoFocus required maxLength={200} value={materialForm.title} disabled={materialForm.uploading}
                onChange={(e) => setMaterialForm({ ...materialForm, title: e.target.value })}
                placeholder={materialForm.materialType === 'lecture' ? 'مثال: محاضرة 3 — عضلات الطرف الأمامي' : 'مثال: سكشن 2 — تشريح عملي'} className={inputCls} />
            </label>
            {materialForm.kind === 'quiz' && (
              <label className="block">
                <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">الاختبار المرتبط (عنصر قديم)</span>
                <select required value={materialForm.sourceRef} disabled={materialForm.uploading}
                  onChange={(e) => setMaterialForm({ ...materialForm, sourceRef: e.target.value })} className={inputCls}>
                  <option value="">— اختر —</option>
                  {ownQuizzes.map((q) => <option key={q.id} value={q.id}>{q.title}</option>)}
                </select>
              </label>
            )}
            {materialForm.kind === 'link' && (
              <label className="block">
                <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">الرابط (https)</span>
                <input required type="url" pattern="https://.*" dir="ltr" value={materialForm.sourceRef} disabled={materialForm.uploading}
                  onChange={(e) => setMaterialForm({ ...materialForm, sourceRef: e.target.value })}
                  placeholder="https://…" className={inputCls} />
              </label>
            )}
          </div>

          {materialForm.kind === 'file' && (
            <div className="mt-4">
              <input ref={fileInputRef} type="file" accept={STUDY_FILE_ACCEPT} className="hidden"
                aria-label="اختر ملف المذاكرة"
                onChange={(e) => {
                  pickStudyFile(e.target.files?.[0] ?? null);
                  e.target.value = '';
                }} />
              {materialForm.legacyFileName && !materialForm.pickedFile && (
                <p className="mb-3 rounded-xl bg-amber-50 p-3 text-xs font-bold leading-6 text-amber-900 dark:bg-amber-500/10 dark:text-amber-200">
                  الملف ده كان محفوظ بالاسم بس («{materialForm.legacyFileName}») من قبل الرفع المباشر.
                  ارفع الملف نفسه هنا عشان يتحفظ عندنا فعلًا وتقدر تفتحه وتنزّله وتشرحه وتعمل منه اختبار.
                </p>
              )}
              {materialForm.pickedFile ? (
                <div className="rounded-2xl border border-[#007472]/40 bg-[#007472]/5 p-4 dark:bg-slate-900/60">
                  <div className="flex flex-wrap items-center gap-2">
                    <FileText className="h-5 w-5 shrink-0 text-[#007472] dark:text-[#2AC3BB]" />
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-sm font-black text-slate-900 dark:text-white" dir="auto">{materialForm.pickedFile.name}</span>
                      <span className="block text-[11px] font-bold text-slate-400">
                        {formatStudyFileSize(materialForm.pickedFile.size)}
                        {materialForm.existingFile
                          ? ' · هيستبدل الملف المحفوظ الحالي بعد ما الرفع يخلص'
                          : ` · هيتحفظ ${limits.retention_days} يوم في باقتك`}
                      </span>
                    </span>
                    <button type="button" disabled={materialForm.uploading}
                      onClick={() => fileInputRef.current?.click()}
                      className="min-h-11 shrink-0 rounded-xl border border-[#007472]/40 px-4 text-xs font-black text-[#007472] hover:bg-[#007472]/10 disabled:opacity-50 dark:text-[#2AC3BB]">
                      استبدال
                    </button>
                    <button type="button" disabled={materialForm.uploading}
                      onClick={() => setMaterialForm({ ...materialForm, pickedFile: null, fileError: '' })}
                      className="min-h-11 shrink-0 rounded-xl border border-[#E7DDCE] px-4 text-xs font-black text-slate-500 hover:bg-slate-100 disabled:opacity-50 dark:border-slate-700 dark:hover:bg-slate-800">
                      شيل الملف
                    </button>
                  </div>
                  {materialForm.uploading && (
                    <div className="mt-3">
                      <div className="h-2.5 overflow-hidden rounded-full bg-slate-100 dark:bg-slate-800" role="progressbar"
                        aria-valuenow={materialForm.uploadPercent ?? 0} aria-valuemin={0} aria-valuemax={100}
                        aria-label="تقدم رفع الملف">
                        <div className="h-full rounded-full bg-[#007472] transition-all dark:bg-[#2AC3BB]"
                          style={{ width: `${materialForm.uploadPercent ?? 0}%` }} />
                      </div>
                      <p className="mt-1.5 text-xs font-black text-[#007472] dark:text-[#2AC3BB]" role="status">
                        بيترفع… {materialForm.uploadPercent ?? 0}%
                      </p>
                    </div>
                  )}
                </div>
              ) : materialForm.existingFile ? (
                <div className="rounded-2xl border border-[#E7DDCE] bg-[#FCF6EE] p-4 dark:border-slate-800 dark:bg-slate-900/60">
                  <div className="flex flex-wrap items-center gap-2">
                    <FileText className="h-5 w-5 shrink-0 text-[#007472] dark:text-[#2AC3BB]" />
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-sm font-black text-slate-900 dark:text-white" dir="auto">{materialForm.existingFile.name}</span>
                      <span className="block text-[11px] font-bold text-slate-400">
                        {formatStudyFileSize(materialForm.existingFile.size)}
                        {materialForm.existingVisibleUntil && ` · محفوظ حتى ${fmtDate(materialForm.existingVisibleUntil)}`}
                      </span>
                    </span>
                    <button type="button" disabled={materialForm.uploading}
                      onClick={() => fileInputRef.current?.click()}
                      className="inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-xl border border-[#007472]/40 px-4 text-xs font-black text-[#007472] hover:bg-[#007472]/10 disabled:opacity-50 dark:text-[#2AC3BB]">
                      <Upload className="h-4 w-4" /> استبدال الملف
                    </button>
                  </div>
                  <p className="mt-2 text-[11px] font-bold leading-5 text-slate-400">
                    الملف المحفوظ ما بيتمسحش لوحده — استبدله بملف جديد، أو امسح العنصر كله من الكارت.
                  </p>
                </div>
              ) : (
                <button type="button" disabled={materialForm.uploading}
                  onClick={() => fileInputRef.current?.click()}
                  onDragOver={(e) => { e.preventDefault(); setMaterialForm({ ...materialForm, dragActive: true }); }}
                  onDragLeave={() => setMaterialForm({ ...materialForm, dragActive: false })}
                  onDrop={(e) => {
                    e.preventDefault();
                    setMaterialForm((current) => (current ? { ...current, dragActive: false } : current));
                    pickStudyFile(e.dataTransfer.files?.[0] ?? null);
                  }}
                  className={`flex min-h-32 w-full flex-col items-center justify-center gap-2 rounded-2xl border-2 border-dashed p-5 text-center transition disabled:opacity-50 ${materialForm.dragActive ? 'border-[#007472] bg-[#007472]/10' : 'border-[#007472]/40 bg-[#007472]/5 hover:bg-[#007472]/10'}`}>
                  <Upload className="h-8 w-8 text-[#007472] dark:text-[#2AC3BB]" />
                  <span className="text-sm font-black text-slate-900 dark:text-white">
                    اسحب ملف ال{MATERIAL_TYPE_LABEL[materialForm.materialType]} هنا أو دوس للاختيار
                  </span>
                  <span className="text-xs font-bold leading-6 text-slate-500 dark:text-slate-400">
                    PDF أو Word أو Excel أو PowerPoint أو نص (txt/md) أو صورة (jpg/png/webp) — لحد 10 ميجا.
                    الملف بيتحفظ عندنا {limits.retention_days} يوم في باقتك ومكتوب عليه «محفوظ حتى».
                  </span>
                </button>
              )}
              {materialForm.fileError && (
                <p className="mt-3 rounded-xl bg-rose-50 p-3 text-sm font-bold leading-7 text-rose-700 dark:bg-rose-500/10 dark:text-rose-300" role="alert">
                  {materialForm.fileError}
                </p>
              )}
            </div>
          )}

          <label className="mt-4 block">
            <span className="mb-1.5 block text-xs font-black text-slate-500 dark:text-slate-400">
              {materialForm.kind === 'note' ? 'نص الملاحظة' : 'ملاحظة (اختياري)'}
            </span>
            <textarea rows={3} maxLength={2000} value={materialForm.note} disabled={materialForm.uploading}
              onChange={(e) => setMaterialForm({ ...materialForm, note: e.target.value })}
              placeholder="أهم ما في المحاضرة/السكشن ده…" className={`${inputCls} py-2.5 leading-7`} />
          </label>
          <div className="mt-5 flex gap-2">
            <button type="submit"
              disabled={busy || materialForm.uploading || !materialForm.title.trim()
                || (materialForm.kind === 'file' && !materialForm.pickedFile
                  && !materialForm.existingFile && !materialForm.legacyFileName)}
              className="inline-flex min-h-11 items-center gap-2 rounded-xl bg-[#007472] px-6 text-sm font-black text-white hover:bg-[#005E5C] disabled:opacity-50">
              {materialForm.uploading
                ? <><Loader2 className="h-4 w-4 animate-spin" /> بيترفع… {materialForm.uploadPercent ?? 0}%</>
                : materialForm.kind === 'file' && materialForm.pickedFile
                  ? (materialForm.editingId ? 'ارفع واستبدل الملف' : `ارفع وضيف ال${MATERIAL_TYPE_LABEL[materialForm.materialType]}`)
                  : materialForm.editingId ? 'احفظ التعديل' : `ضيف ال${MATERIAL_TYPE_LABEL[materialForm.materialType]}`}
            </button>
            <button type="button" disabled={materialForm.uploading} onClick={() => setMaterialForm(null)}
              className="min-h-11 rounded-xl border border-[#E7DDCE] px-5 text-sm font-black disabled:opacity-50 dark:border-slate-700">إلغاء</button>
          </div>
        </form>
      )}
    </section>
  );
}
