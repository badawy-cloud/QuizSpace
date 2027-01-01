/**
 * «مذاكرتي» v3 — subject مادة → lecture/section materials (محاضرة/سكشن),
 * each with its OWN explanations, its OWN linked quizzes, and a completion
 * toggle rolling up to the subject %. Server (migrations 20270101160000 +
 * 20270101180000) is the only source of truth for caps and retention; this
 * module only calls the RPCs and translates their stable error codes into
 * honest Arabic messages with the exact numbers.
 */
import { supabase } from './supabaseClient';

export type StudyTier = 'free' | 'silver' | 'gold' | 'diamond';
export type StudyMaterialKind = 'file' | 'quiz' | 'note' | 'link';
/** محاضرة | سكشن — a subject may have lectures only. */
export type StudyMaterialType = 'lecture' | 'section';

export const MATERIAL_TYPE_LABEL: Record<StudyMaterialType, string> = {
  lecture: 'محاضرة',
  section: 'سكشن',
};

export interface StudyLimits {
  tier: StudyTier;
  subjects_per_month: number;
  materials_per_subject: number;
  explanations_per_subject: number;
  retention_days: number;
  cosmo_per_day: number;
  files_per_day: number;
  images_per_day: number;
}

export interface StudySubjectProgress {
  materials_total: number;
  materials_completed: number;
  lectures_total: number;
  lectures_completed: number;
  sections_total: number;
  sections_completed: number;
  percent: number;
}

export interface StudySubject {
  id: string;
  name: string;
  target_month: string;
  exam_date: string | null;
  color_key: string;
  icon_key: string;
  sort_order: number;
  archived: boolean;
  created_at: string;
  progress: StudySubjectProgress;
}

/** A quiz linked under one material (study_material_quizzes). */
export interface StudyMaterialQuiz {
  quiz_id: string;
  title: string;
  is_own: boolean;
  linked_at: string;
}

export interface StudyMaterial {
  id: string;
  subject_id: string;
  kind: StudyMaterialKind;
  material_type: StudyMaterialType;
  title: string;
  source_ref: string | null;
  note: string | null;
  completed: boolean;
  completed_at: string | null;
  created_at: string;
  visible_until: string;
  /** This material's own saved explanations (retention-visible). */
  explanations: StudyExplanation[];
  /** This material's own linked quizzes. */
  quizzes: StudyMaterialQuiz[];
}

export interface StudyExplanation {
  id: string;
  subject_id: string;
  material_id: string | null;
  title: string;
  body_md: string;
  source_kind: 'cosmo' | 'manual';
  created_at: string;
  visible_until: string;
}

export interface StudyHubData {
  month: string;
  rank: number;
  tier: StudyTier;
  limits: StudyLimits;
  retention_days: number;
  usage: { subjects: number; materials: number; explanations: number; material_quizzes: number };
  month_focus: { focus: string; goal_quizzes: number | null } | null;
  subjects: StudySubject[];
  materials: StudyMaterial[];
  explanations: StudyExplanation[];
}

export const TIER_LABEL: Record<StudyTier, string> = {
  free: 'البداية (مجانية)',
  silver: 'الفضية',
  gold: 'الذهبية',
  diamond: 'الماسية',
};

export const STUDY_COLORS: Record<string, { chip: string; soft: string; text: string }> = {
  turquoise: { chip: 'bg-[#007472]', soft: 'bg-[#007472]/10', text: 'text-[#007472] dark:text-[#2AC3BB]' },
  orange: { chip: 'bg-[#EE8361]', soft: 'bg-[#EE8361]/15', text: 'text-[#c85a38] dark:text-[#EE8361]' },
  amber: { chip: 'bg-amber-500', soft: 'bg-amber-500/15', text: 'text-amber-700 dark:text-amber-300' },
  rose: { chip: 'bg-rose-500', soft: 'bg-rose-500/10', text: 'text-rose-700 dark:text-rose-300' },
  violet: { chip: 'bg-violet-500', soft: 'bg-violet-500/10', text: 'text-violet-700 dark:text-violet-300' },
  sky: { chip: 'bg-sky-500', soft: 'bg-sky-500/10', text: 'text-sky-700 dark:text-sky-300' },
  emerald: { chip: 'bg-emerald-500', soft: 'bg-emerald-500/10', text: 'text-emerald-700 dark:text-emerald-300' },
  slate: { chip: 'bg-slate-500', soft: 'bg-slate-500/10', text: 'text-slate-600 dark:text-slate-300' },
};

export const STUDY_ICON_KEYS = [
  'book', 'flask', 'calculator', 'languages', 'globe', 'heart',
  'scale', 'code', 'palette', 'music', 'dumbbell', 'leaf',
] as const;

export class StudyHubError extends Error {
  code: string;
  constructor(code: string) {
    super(code);
    this.code = code;
  }
}

function throwIfError(error: { message?: string } | null): void {
  if (!error) return;
  const message = error.message ?? '';
  const known = [
    'study_subject_limit', 'study_material_limit', 'study_explanation_limit',
    'study_subject_over_plan', 'invalid_subject', 'invalid_material',
    'invalid_explanation', 'invalid_month', 'not_found', 'not_authenticated',
  ].find((code) => message.includes(code));
  throw new StudyHubError(known ?? 'unknown');
}

/** Arabic message for a server error code, with the exact cap when known. */
export function studyErrorMessage(code: string, limits: StudyLimits | null): string {
  const tier = limits ? TIER_LABEL[limits.tier] : 'باقتك';
  switch (code) {
    case 'study_subject_limit':
      return `وصلت لحد مواد الشهر في باقة ${tier}: ${limits?.subjects_per_month ?? ''} مادة. رقّي باقتك عشان تضيف مواد أكتر، أو أرشف مادة خلصتها.`;
    case 'study_material_limit':
      return `وصلت لحد العناصر داخل المادة في باقة ${tier}: ${limits?.materials_per_subject ?? ''} عنصر. رقّي باقتك أو امسح عنصر قديم.`;
    case 'study_explanation_limit':
      return `وصلت لحد الشروحات المحفوظة داخل المادة في باقة ${tier}: ${limits?.explanations_per_subject ?? ''} شرح. رقّي باقتك أو امسح شرح قديم.`;
    case 'study_subject_over_plan':
      return `المادة دي برّه أول ${limits?.subjects_per_month ?? ''} مادة في باقة ${tier} الحالية، فهي للقراءة بس دلوقتي. رقّي باقتك عشان ترجع تضيف فيها.`;
    case 'invalid_material':
      return 'بيانات العنصر مش مظبوطة: العنوان مطلوب، والرابط لازم يبدأ بـ https://';
    case 'invalid_subject':
      return 'بيانات المادة مش مظبوطة: الاسم مطلوب (لحد 120 حرف).';
    case 'invalid_explanation':
      return 'الشرح طويل زيادة عن الحد المسموح (32768 حرف) أو فاضي.';
    case 'not_found':
      return 'الحاجة دي مش موجودة أو مش بتاعتك، فما اتربطتش.';
    case 'not_authenticated':
      return 'جلستك انتهت — سجّل الدخول تاني.';
    default:
      return 'حصلت مشكلة وما اتحفظش حاجة. جرّب تاني، ولو استمرت كلّم الدعم.';
  }
}

export function isLimitError(code: string): boolean {
  return code.endsWith('_limit') || code === 'study_subject_over_plan';
}

export async function fetchStudyHub(month?: string): Promise<StudyHubData> {
  const { data, error } = await supabase.rpc('study_hub_get', { p_month: month ?? null });
  throwIfError(error);
  return normalizeStudyHub(data as StudyHubData);
}

/**
 * Fill v3 fields defensively so the UI never crashes if it loads against a
 * pre-v3 payload (rollout order): materials default to lecture/incomplete,
 * nested explanations derive from the top-level list, subject progress
 * derives from the materials themselves.
 */
export function normalizeStudyHub(raw: StudyHubData): StudyHubData {
  const explanations = raw.explanations ?? [];
  const materials = (raw.materials ?? []).map((m) => ({
    ...m,
    material_type: m.material_type === 'section' ? 'section' as const : 'lecture' as const,
    completed: m.completed === true,
    completed_at: m.completed_at ?? null,
    explanations: m.explanations ?? explanations.filter((e) => e.material_id === m.id),
    quizzes: m.quizzes ?? [],
  }));
  const subjects = (raw.subjects ?? []).map((s) => ({
    ...s,
    progress: s.progress ?? progressOf(materials.filter((m) => m.subject_id === s.id)),
  }));
  return {
    ...raw,
    subjects,
    materials,
    explanations,
    usage: { ...raw.usage, material_quizzes: raw.usage?.material_quizzes ?? 0 },
  };
}

export async function upsertStudySubject(input: {
  id: string | null;
  name: string;
  month: string;
  examDate: string | null;
  colorKey: string;
  iconKey: string;
  sortOrder: number;
  archived: boolean;
}): Promise<void> {
  const { error } = await supabase.rpc('study_subject_upsert', {
    p_subject_id: input.id,
    p_name: input.name,
    p_target_month: input.month,
    p_exam_date: input.examDate,
    p_color_key: input.colorKey,
    p_icon_key: input.iconKey,
    p_sort_order: input.sortOrder,
    p_archived: input.archived,
  });
  throwIfError(error);
}

export async function deleteStudySubject(id: string): Promise<void> {
  const { error } = await supabase.rpc('study_subject_delete', { p_subject_id: id });
  throwIfError(error);
}

export async function addStudyMaterial(input: {
  subjectId: string;
  kind: StudyMaterialKind;
  materialType: StudyMaterialType;
  title: string;
  sourceRef: string | null;
  note: string | null;
}): Promise<StudyMaterial> {
  const { data, error } = await supabase.rpc('study_material_add', {
    p_subject_id: input.subjectId,
    p_kind: input.kind,
    p_title: input.title,
    p_source_ref: input.sourceRef,
    p_note: input.note,
    p_material_type: input.materialType,
  });
  throwIfError(error);
  const row = data as StudyMaterial;
  return {
    ...row,
    material_type: row.material_type === 'section' ? 'section' : 'lecture',
    completed: row.completed === true,
    completed_at: row.completed_at ?? null,
    explanations: row.explanations ?? [],
    quizzes: row.quizzes ?? [],
  };
}

/** In-place edit — keeps the material's explanations, quiz links, completion. */
export async function updateStudyMaterial(input: {
  materialId: string;
  kind: StudyMaterialKind;
  materialType: StudyMaterialType;
  title: string;
  sourceRef: string | null;
  note: string | null;
}): Promise<void> {
  const { error } = await supabase.rpc('study_material_update', {
    p_material_id: input.materialId,
    p_kind: input.kind,
    p_title: input.title,
    p_source_ref: input.sourceRef,
    p_note: input.note,
    p_material_type: input.materialType,
  });
  throwIfError(error);
}

/** مكتمل/غير مكتمل toggle for one material; returns the server row. */
export async function setStudyMaterialCompleted(
  materialId: string,
  completed: boolean,
): Promise<{ completed: boolean; completed_at: string | null }> {
  const { data, error } = await supabase.rpc('study_material_set_completed', {
    p_material_id: materialId,
    p_completed: completed,
  });
  throwIfError(error);
  const row = data as { completed?: boolean; completed_at?: string | null };
  return { completed: row.completed === true, completed_at: row.completed_at ?? null };
}

/** Link an existing quiz (own or public — server-validated) to a material. */
export async function linkStudyMaterialQuiz(
  materialId: string,
  quizId: string,
): Promise<{ linked: boolean; alreadyLinked: boolean; title: string }> {
  const { data, error } = await supabase.rpc('study_material_quiz_link', {
    p_material_id: materialId,
    p_quiz_id: quizId,
  });
  throwIfError(error);
  const row = data as { linked?: boolean; already_linked?: boolean; title?: string };
  return { linked: row.linked === true, alreadyLinked: row.already_linked === true, title: row.title ?? '' };
}

export async function unlinkStudyMaterialQuiz(materialId: string, quizId: string): Promise<void> {
  const { error } = await supabase.rpc('study_material_quiz_unlink', {
    p_material_id: materialId,
    p_quiz_id: quizId,
  });
  throwIfError(error);
}

export async function deleteStudyMaterial(id: string): Promise<void> {
  const { error } = await supabase.rpc('study_material_delete', { p_material_id: id });
  throwIfError(error);
}

export async function addStudyExplanation(input: {
  subjectId: string;
  title: string;
  bodyMd: string;
  sourceKind: 'cosmo' | 'manual';
  materialId: string | null;
}): Promise<void> {
  const { error } = await supabase.rpc('study_explanation_add', {
    p_subject_id: input.subjectId,
    p_title: input.title,
    p_body_md: input.bodyMd,
    p_source_kind: input.sourceKind,
    p_cosmo_job_ref: null,
    p_material_id: input.materialId,
  });
  throwIfError(error);
}

export async function deleteStudyExplanation(id: string): Promise<void> {
  const { error } = await supabase.rpc('study_explanation_delete', { p_explanation_id: id });
  throwIfError(error);
}

export async function setStudyMonthFocus(month: string, focus: string, goalQuizzes: number | null): Promise<void> {
  const { error } = await supabase.rpc('study_month_focus_set', {
    p_month: month,
    p_focus: focus,
    p_goal_quizzes: goalQuizzes,
  });
  throwIfError(error);
}

/**
 * Subject progress = completed materials / total materials (the v3 model),
 * split by محاضرات/سكاشن. The server sends the same counts in
 * subject.progress; this derives them from a material list when needed
 * (optimistic completion toggles, pre-v3 payloads).
 */
export function progressOf(materials: StudyMaterial[]): StudySubjectProgress {
  const count = (type: StudyMaterialType | null, doneOnly: boolean) => materials.filter(
    (m) => (type === null || m.material_type === type) && (!doneOnly || m.completed),
  ).length;
  const total = count(null, false);
  const done = count(null, true);
  return {
    materials_total: total,
    materials_completed: done,
    lectures_total: count('lecture', false),
    lectures_completed: count('lecture', true),
    sections_total: count('section', false),
    sections_completed: count('section', true),
    percent: total ? Math.round((done / total) * 100) : 0,
  };
}

/** Materials of one subject split into محاضرات / سكاشن, newest first kept. */
export function groupMaterialsByType(materials: StudyMaterial[]): {
  lectures: StudyMaterial[];
  sections: StudyMaterial[];
} {
  return {
    lectures: materials.filter((m) => m.material_type !== 'section'),
    sections: materials.filter((m) => m.material_type === 'section'),
  };
}

/** Pending «اعملّي اختبار» link: remembered across the create flow. */
const PENDING_KEY = 'quiz_study_pending_quiz_link';

export interface PendingQuizLink {
  subjectId: string;
  subjectName: string;
  /** The material the new quiz belongs to (v3: quizzes live under a material). */
  materialId: string;
  materialTitle: string;
  startedAt: string;
}

export function rememberPendingQuizLink(link: PendingQuizLink): void {
  try { localStorage.setItem(PENDING_KEY, JSON.stringify(link)); } catch { /* storage blocked */ }
}

export function readPendingQuizLink(): PendingQuizLink | null {
  try {
    const raw = localStorage.getItem(PENDING_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as PendingQuizLink;
    return parsed.subjectId && parsed.materialId && parsed.startedAt ? parsed : null;
  } catch {
    return null;
  }
}

export function clearPendingQuizLink(): void {
  try { localStorage.removeItem(PENDING_KEY); } catch { /* storage blocked */ }
}
