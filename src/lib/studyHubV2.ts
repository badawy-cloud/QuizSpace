/**
 * «مذاكرتي» v3 — subject مادة → lecture/section materials (محاضرة/سكشن),
 * each with its OWN explanations, its OWN linked quizzes, and a completion
 * toggle rolling up to the subject %. Server (migrations 20270101160000 +
 * 20270101180000) is the only source of truth for caps and retention; this
 * module only calls the RPCs and translates their stable error codes into
 * honest Arabic messages with the exact numbers.
 */
import { fetchWithAuth } from './authFetch';
import { getApiUrl } from './origin';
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

/** The real uploaded file behind a kind='file' material, when there is one. */
export interface StudyMaterialFile {
  name: string;
  mime: string;
  size: number;
  /** Bytes are stored and downloadable; false while an upload is pending. */
  ready: boolean;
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
  /**
   * Uploaded study file, or null. Legacy file materials (saved before direct
   * upload existed) have file=null and only the file NAME in source_ref —
   * there are no bytes behind them until the member uploads the file.
   */
  file: StudyMaterialFile | null;
  /** This material's own saved explanations (retention-visible). */
  explanations: StudyExplanation[];
  /** This material's own linked quizzes. */
  quizzes: StudyMaterialQuiz[];
}

export type StudyExplanationStatus = 'pending' | 'failed' | 'completed';

export interface StudyExplanation {
  id: string;
  subject_id: string;
  material_id: string | null;
  title: string;
  /** Null unless status is completed — a pending/failed row has no شرح yet. */
  body_md: string | null;
  source_kind: 'cosmo' | 'manual';
  status: StudyExplanationStatus;
  error_code: string | null;
  attempt_count: number;
  requested_at: string | null;
  completed_at: string | null;
  failed_at: string | null;
  created_at: string;
  visible_until: string;
}

/**
 * Status of one explanation, tolerant of pre-status payloads: a row
 * with a body is a finished شرح; a bodyless one never produced text
 * (the server marks those failed/ack_only once it sends status).
 */
export function explanationStatus(
  exp: Pick<StudyExplanation, 'status' | 'body_md'>,
): StudyExplanationStatus {
  if (exp.status === 'pending' || exp.status === 'failed' || exp.status === 'completed') {
    return exp.status;
  }
  return exp.body_md?.trim() ? 'completed' : 'failed';
}

export const isPendingExplanation = (exp: StudyExplanation): boolean =>
  explanationStatus(exp) === 'pending';
export const isFailedExplanation = (exp: StudyExplanation): boolean =>
  explanationStatus(exp) === 'failed';
export const isCompletedExplanation = (exp: StudyExplanation): boolean =>
  explanationStatus(exp) === 'completed';

/** «شروحات N» counts finished explanations only, never pending/failed. */
export function completedExplanationsCount(explanations: StudyExplanation[]): number {
  return explanations.filter(isCompletedExplanation).length;
}

export function hasPendingExplanation(explanations: StudyExplanation[]): boolean {
  return explanations.some(isPendingExplanation);
}

/** Arabic reason for a failed attempt, by the server's error_code. */
export function studyExplanationFailureMessage(errorCode: string | null | undefined): string {
  switch (errorCode) {
    case 'ack_only':
      return 'الشرح القديم ده كان مجرد تأكيد استلام، مش شرح فعلي. دوس «حاول تاني» وكوزمو هيشرح من الأول.';
    case 'timeout':
      return 'كوزمو أخد وقت أطول من المسموح والشرح ما كملش. دوس «حاول تاني».';
    case 'gateway_failed':
      return 'حصلت مشكلة عند كوزمو وهو بيجهز الشرح، فما كملش. دوس «حاول تاني».';
    case 'gateway_unavailable':
      return 'خدمة كوزمو مش متاحة دلوقتي، فالشرح ما اتعملش. جرّب تاني بعد شوية.';
    case 'daily_limit':
      return 'وصلت لحد طلبات كوزمو اليومي في باقتك، فالشرح ما اتعملش. جرّب بكرة أو رقّي باقتك.';
    case 'file_unavailable':
      return 'الملف المرتبط بالعنصر ده مش متاح دلوقتي — يمكن مدة حفظه خلصت. ارفعه تاني من تعديل العنصر وبعدين حاول.';
    default:
      return 'الشرح ما كملش المرة دي. دوس «حاول تاني».';
  }
}

/** Fill status fields defensively (pre-status payload / malformed row). */
export function normalizeStudyExplanation(raw: StudyExplanation): StudyExplanation {
  const status = explanationStatus(raw);
  return {
    ...raw,
    status,
    body_md: status === 'completed' ? (raw.body_md ?? '') : null,
    error_code: typeof raw.error_code === 'string' && raw.error_code ? raw.error_code : null,
    attempt_count: typeof raw.attempt_count === 'number' && Number.isFinite(raw.attempt_count)
      ? raw.attempt_count : 0,
    requested_at: raw.requested_at ?? null,
    completed_at: raw.completed_at ?? null,
    failed_at: raw.failed_at ?? null,
  };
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
  /** Server- or client-written Arabic message, when one exists verbatim. */
  arabicMessage: string | null;
  constructor(code: string, arabicMessage?: string | null) {
    super(code);
    this.code = code;
    this.arabicMessage = arabicMessage ?? null;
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
  return code.endsWith('_limit')
    || code === 'study_subject_over_plan'
    || code === 'study_file_quota_exceeded'
    || code === 'study_file_expired';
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
/** Defensive shape for material.file: anything malformed becomes null. */
export function normalizeStudyMaterialFile(raw: unknown): StudyMaterialFile | null {
  if (!raw || typeof raw !== 'object') return null;
  const file = raw as Partial<StudyMaterialFile>;
  if (typeof file.name !== 'string' || !file.name.trim()) return null;
  return {
    name: file.name,
    mime: typeof file.mime === 'string' ? file.mime : '',
    size: typeof file.size === 'number' && Number.isFinite(file.size) && file.size > 0 ? file.size : 0,
    ready: file.ready === true,
  };
}

export function normalizeStudyHub(raw: StudyHubData): StudyHubData {
  const explanations = (raw.explanations ?? []).map(normalizeStudyExplanation);
  const materials = (raw.materials ?? []).map((m) => ({
    ...m,
    material_type: m.material_type === 'section' ? 'section' as const : 'lecture' as const,
    completed: m.completed === true,
    completed_at: m.completed_at ?? null,
    // Legacy payloads have no file field at all: name-only, no bytes.
    file: normalizeStudyMaterialFile(m.file),
    explanations: (m.explanations ?? explanations.filter((e) => e.material_id === m.id))
      .map(normalizeStudyExplanation),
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
    file: normalizeStudyMaterialFile(row.file),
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

/* ------------------------------------------------------------------ */
/* Direct study-file upload (worker /api/ai/study-file/*)              */
/*                                                                     */
/* reserve (auth) -> PUT bytes to the signed upload_url (XHR, so the   */
/* progress % is the real bytes sent) -> finalize (auth). Any failure  */
/* after reserve cancels the pending material so no half-uploaded row  */
/* or orphan object is left behind. Auth is the same Bearer session    */
/* token askAI sends (fetchWithAuth); the signed PUT carries no auth,  */
/* only content-type + x-upsert:false per the server contract.         */
/* ------------------------------------------------------------------ */

export const STUDY_FILE_MAX_BYTES = 10 * 1024 * 1024;

/** Extension -> the one mime type the server is told about. */
export const STUDY_FILE_MIME_BY_EXTENSION: Record<string, string> = {
  pdf: 'application/pdf',
  doc: 'application/msword',
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xls: 'application/vnd.ms-excel',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  ppt: 'application/vnd.ms-powerpoint',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  txt: 'text/plain',
  md: 'text/markdown',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  png: 'image/png',
  webp: 'image/webp',
};

/** `accept` attribute for the picker: same list validateStudyFile enforces. */
export const STUDY_FILE_ACCEPT = Object.keys(STUDY_FILE_MIME_BY_EXTENSION)
  .map((ext) => `.${ext}`)
  .join(',');

const STUDY_FILE_TYPES_AR = 'PDF أو Word أو Excel أو PowerPoint أو نص (txt/md) أو صورة (jpg/png/webp)';

export type StudyFileValidation =
  | { ok: true; extension: string; mimeType: string; error?: never }
  | { ok: false; error: string; extension?: never; mimeType?: never };

/**
 * Client gate before reserve: type + 10MiB cap, Arabic refusal naming the
 * real limit. The extension decides (some browsers report no mime for
 * md/office files); a reported mime that contradicts the extension is
 * refused instead of being relabeled.
 */
export function validateStudyFile(file: { name: string; size: number; type?: string }): StudyFileValidation {
  const extension = file.name.split('.').pop()?.trim().toLowerCase() ?? '';
  const mimeType = STUDY_FILE_MIME_BY_EXTENSION[extension];
  if (!file.name.includes('.') || !mimeType) {
    return { ok: false, error: `نوع الملف ده مش مدعوم في ملفات المذاكرة. المسموح: ${STUDY_FILE_TYPES_AR}.` };
  }
  const reported = (file.type ?? '').trim().toLowerCase();
  if (reported && reported !== 'application/octet-stream' && reported !== mimeType) {
    // txt/md are reported interchangeably by some systems; both are plain text.
    const textPair = (extension === 'txt' || extension === 'md')
      && (reported === 'text/plain' || reported === 'text/markdown' || reported === 'text/x-markdown');
    if (!textPair) {
      return { ok: false, error: `الملف «${file.name}» امتداده .${extension} بس نوعه الحقيقي مش مطابق، فما اترفعش. اتأكد إنه ${STUDY_FILE_TYPES_AR} فعلًا.` };
    }
  }
  if (!Number.isFinite(file.size) || file.size <= 0) {
    return { ok: false, error: 'الملف فاضي (0 بايت)، فما اترفعش. اختر ملف فيه محتوى.' };
  }
  if (file.size > STUDY_FILE_MAX_BYTES) {
    return {
      ok: false,
      error: `الملف ${formatStudyFileSize(file.size)} والحد الأقصى لملف المذاكرة 10 ميجا. صغّره أو قسّمه وجرّب تاني.`,
    };
  }
  return { ok: true, extension, mimeType };
}

export function formatStudyFileSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 بايت';
  if (bytes < 1024) return `${bytes} بايت`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(bytes < 10 * 1024 ? 1 : 0)} كيلوبايت`;
  return `${(bytes / (1024 * 1024)).toFixed(bytes < 10 * 1024 * 1024 ? 1 : 0)} ميجا`;
}

/** Title prefill from a picked file: name without its extension. */
export function studyTitleFromFileName(fileName: string): string {
  return fileName.replace(/\.[^.]+$/, '').trim().slice(0, 200);
}

interface StudyFileWorkerError {
  error?: string;
  code?: string;
}

const STUDY_FILE_ERROR_AR: Record<string, string> = {
  study_file_too_large: 'الملف أكبر من الحد الأقصى لملف المذاكرة (10 ميجا)، فما اتحفظش.',
  study_file_type_not_allowed: `نوع الملف ده مش مدعوم في ملفات المذاكرة. المسموح: ${STUDY_FILE_TYPES_AR}.`,
  study_file_quota_exceeded: 'مساحة تخزين ملفات مذاكرتي على باقتك خلصت. امسح ملفات قديمة أو رقّي باقتك.',
  study_file_expired: 'مدة الاحتفاظ بالملف ده خلصت على باقتك الحالية — ارفعه من جديد لو لسه محتاجه.',
  study_material_limit: 'وصلت لحد العناصر داخل المادة في باقتك، فالملف ما اتحفظش.',
  study_subject_over_plan: 'المادة دي برّه حد باقتك الحالي، فهي للقراءة بس لحد ما ترقّي أو تحذف مواد.',
  invalid_file: 'بيانات الملف مش مظبوطة، اختار الملف من جديد وحاول تاني.',
  invalid_material: 'بيانات العنصر مش مظبوطة، راجع العنوان وحاول تاني.',
  not_authenticated: 'جلستك انتهت — سجّل الدخول تاني وارفع الملف من جديد.',
  not_found: 'المادة أو العنصر ده مش موجود أو مش بتاعك، فالملف ما اتحفظش.',
};

async function studyFileRequest<T>(path: string, body: unknown): Promise<T> {
  let response: Response;
  try {
    response = await fetchWithAuth(getApiUrl(path), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
  } catch {
    throw new StudyHubError('study_file_network', 'تعذّر الوصول لخدمة رفع الملفات. راجع الاتصال وجرّب تاني — ما اتحفظش حاجة.');
  }
  const payload = await response.json().catch(() => ({})) as T & StudyFileWorkerError;
  if (response.ok) return payload;
  const code = typeof payload.code === 'string' && payload.code
    ? payload.code
    : typeof payload.error === 'string' && STUDY_FILE_ERROR_AR[payload.error]
      ? payload.error
      : 'study_file_failed';
  // A server-written Arabic sentence wins; a bare English code never reaches
  // the member — the mapped Arabic (or the honest generic) does.
  const serverArabic = typeof payload.error === 'string' && /[؀-ۿ]/.test(payload.error)
    ? payload.error
    : null;
  throw new StudyHubError(
    code,
    serverArabic ?? STUDY_FILE_ERROR_AR[code]
      ?? 'حصلت مشكلة في رفع الملف وما اتحفظش. جرّب تاني، ولو استمرت كلّم الدعم.',
  );
}

export interface StudyFileReserveResult {
  material_id: string;
  upload_url: string;
  path: string;
}

export async function reserveStudyFile(input: {
  subjectId: string;
  materialType: StudyMaterialType;
  title: string;
  note: string | null;
  file: File;
  mimeType: string;
  /** Replace the file of this existing material instead of creating one. */
  materialId?: string | null;
}): Promise<StudyFileReserveResult> {
  return studyFileRequest<StudyFileReserveResult>('/api/ai/study-file/reserve', {
    subject_id: input.subjectId,
    material_type: input.materialType,
    title: input.title,
    note: input.note,
    file_name: input.file.name,
    mime_type: input.mimeType,
    size_bytes: input.file.size,
    ...(input.materialId ? { material_id: input.materialId } : {}),
  });
}

/**
 * PUT the bytes to the signed URL with XMLHttpRequest so onProgress reports
 * the real uploaded fraction (fetch cannot report upload progress).
 */
export function uploadStudyFileBytes(
  uploadUrl: string,
  file: File,
  mimeType: string,
  onProgress?: (percent: number) => void,
): Promise<void> {
  return new Promise((resolve, reject) => {
    const xhr = new XMLHttpRequest();
    xhr.open('PUT', uploadUrl);
    xhr.setRequestHeader('content-type', mimeType);
    xhr.setRequestHeader('x-upsert', 'false');
    xhr.upload.onprogress = (event) => {
      const total = event.lengthComputable && event.total > 0 ? event.total : file.size;
      if (total > 0) onProgress?.(Math.min(100, Math.round((event.loaded / total) * 100)));
    };
    xhr.onload = () => {
      if (xhr.status >= 200 && xhr.status < 300) {
        onProgress?.(100);
        resolve();
      } else {
        reject(new StudyHubError(
          'study_file_upload_failed',
          'رفع الملف نفسه فشل في النص، فما اتحفظش. جرّب تاني على اتصال أثبت.',
        ));
      }
    };
    xhr.onerror = () => reject(new StudyHubError(
      'study_file_network',
      'الاتصال وقع أثناء رفع الملف، فما اتحفظش. راجع الاتصال وجرّب تاني.',
    ));
    xhr.onabort = () => reject(new StudyHubError(
      'study_file_upload_failed',
      'رفع الملف اتلغى قبل ما يخلص، فما اتحفظش.',
    ));
    xhr.send(file);
  });
}

export interface StudyFileFinalizeResult {
  ok: boolean;
  file: { name: string; mime: string; size: number };
  visible_until: string;
}

export async function finalizeStudyFile(materialId: string): Promise<StudyFileFinalizeResult> {
  return studyFileRequest<StudyFileFinalizeResult>('/api/ai/study-file/finalize', {
    material_id: materialId,
  });
}

/** Cancel a pending (not finalized) upload. Best effort by design. */
export async function cancelStudyFile(materialId: string): Promise<void> {
  try {
    await studyFileRequest<{ ok: boolean }>('/api/ai/study-file/cancel', {
      material_id: materialId,
    });
  } catch {
    /* the server sweep owns whatever a failed cancel leaves pending */
  }
}

export interface StudyFileUploadResult {
  materialId: string;
  file: StudyMaterialFile;
  visibleUntil: string;
}

/**
 * The whole submit flow: validate -> reserve -> PUT with real progress ->
 * finalize. Any failure after reserve cancels the pending material first,
 * then rethrows the Arabic refusal.
 */
export async function uploadStudyMaterialFile(input: {
  subjectId: string;
  materialType: StudyMaterialType;
  title: string;
  note: string | null;
  file: File;
  materialId?: string | null;
}, onProgress?: (percent: number) => void): Promise<StudyFileUploadResult> {
  const validation = validateStudyFile(input.file);
  if (!validation.ok) throw new StudyHubError('study_file_invalid', validation.error);
  const reserved = await reserveStudyFile({ ...input, mimeType: validation.mimeType });
  try {
    await uploadStudyFileBytes(reserved.upload_url, input.file, validation.mimeType, onProgress);
    const finalized = await finalizeStudyFile(reserved.material_id);
    return {
      materialId: reserved.material_id,
      file: {
        name: finalized.file?.name || input.file.name,
        mime: finalized.file?.mime || validation.mimeType,
        size: finalized.file?.size || input.file.size,
        ready: true,
      },
      visibleUntil: finalized.visible_until,
    };
  } catch (err) {
    await cancelStudyFile(reserved.material_id);
    throw err;
  }
}

export interface StudyFileDownload {
  url: string;
  file_name: string;
  mime_type: string;
  size_bytes: number;
  visible_until: string;
}

export async function getStudyFileDownloadUrl(materialId: string): Promise<StudyFileDownload> {
  return studyFileRequest<StudyFileDownload>('/api/ai/study-file/download-url', {
    material_id: materialId,
  });
}

/* ------------------------------------------------------------------ */
/* Server-produced explanations (worker /api/ai/study-explain)         */
/*                                                                     */
/* «اشرحلي» no longer chats and saves the ack: the worker creates a    */
/* pending explanation row, Cosmo produces the شرح in the background */
/* from the material's saved file, and the hub payload carries the    */
/* row as pending -> completed (body_md) or failed (error_code,       */
/* retryable). Same auth door as the study-file routes.               */
/* ------------------------------------------------------------------ */

const STUDY_EXPLAIN_ERROR_AR: Record<string, string> = {
  daily_limit: 'وصلت لحد طلبات كوزمو اليومي في باقتك، فالشرح ما بدأش. جرّب بكرة أو رقّي باقتك.',
  gateway_unavailable: 'خدمة كوزمو مش متاحة دلوقتي، فالشرح ما بدأش. جرّب تاني بعد شوية.',
  gateway_failed: 'حصلت مشكلة عند كوزمو وهو بيبدأ الشرح. جرّب تاني.',
  timeout: 'بدء الشرح أخد وقت أطول من المسموح. جرّب تاني.',
  file_unavailable: 'الملف المرتبط بالعنصر ده مش متاح دلوقتي — يمكن مدة حفظه خلصت. ارفعه تاني من تعديل العنصر وبعدين حاول.',
  study_explanation_limit: 'وصلت لحد الشروحات المحفوظة داخل المادة في باقتك. رقّي باقتك أو امسح شرح قديم.',
  study_subject_over_plan: 'المادة دي برّه حد باقتك الحالي، فهي للقراءة بس لحد ما ترقّي أو تحذف مواد.',
  rate_limited: 'طلبات كتير في وقت قصير. استنى دقيقة وجرّب تاني.',
  study_explanation_attempts_exhausted: 'جرّبت شرح العنصر ده كذا مرة ورا بعض. استنى شوية وحاول تاني.',
  study_file_expired: 'مدة الاحتفاظ بالملف ده خلصت على باقتك الحالية، فمش هنقدر نشرح منه. ارفع الملف من جديد.',
  invalid_explanation: 'طلب الشرح مش مظبوط. حدّث الصفحة وحاول تاني.',
  not_authenticated: 'جلستك انتهت — سجّل الدخول تاني واطلب الشرح من جديد.',
  not_found: 'العنصر ده مش موجود أو مش بتاعك، فالشرح ما بدأش.',
};

async function studyExplainRequest<T>(path: string, body: unknown): Promise<T> {
  let response: Response;
  try {
    response = await fetchWithAuth(getApiUrl(path), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
  } catch {
    throw new StudyHubError('study_explain_network', 'تعذّر الوصول لخدمة الشرح. راجع الاتصال وجرّب تاني — ما بدأش شرح.');
  }
  const payload = await response.json().catch(() => ({})) as T & StudyFileWorkerError;
  if (response.ok) return payload;
  const code = typeof payload.code === 'string' && payload.code
    ? payload.code
    : typeof payload.error === 'string' && STUDY_EXPLAIN_ERROR_AR[payload.error]
      ? payload.error
      : 'study_explain_failed';
  const serverArabic = typeof payload.error === 'string' && /[؀-ۿ]/.test(payload.error)
    ? payload.error
    : null;
  throw new StudyHubError(
    code,
    serverArabic ?? STUDY_EXPLAIN_ERROR_AR[code]
      ?? 'حصلت مشكلة والشرح ما بدأش. جرّب تاني، ولو استمرت كلّم الدعم.',
  );
}

export interface StudyExplainResult {
  ok: boolean;
  explanation_id: string;
  status: StudyExplanationStatus;
  /** True when an already-pending row came back instead of a new one. */
  existing?: boolean;
}

/** Start producing the explanation for one material (pending row). */
export async function explainStudyMaterial(materialId: string): Promise<StudyExplainResult> {
  return studyExplainRequest<StudyExplainResult>('/api/ai/study-explain', {
    material_id: materialId,
  });
}

/** Re-run a failed explanation attempt (same row, back to pending). */
export async function retryStudyExplanation(explanationId: string): Promise<StudyExplainResult> {
  return studyExplainRequest<StudyExplainResult>('/api/ai/study-explain/retry', {
    explanation_id: explanationId,
  });
}

/**
 * The stored bytes as a real File (signed URL -> blob), for opening,
 * downloading, attaching to Cosmo, or handing to the create-from-file page.
 */
export async function fetchStudyFileBytes(
  materialId: string,
): Promise<{ file: File; visibleUntil: string }> {
  const download = await getStudyFileDownloadUrl(materialId);
  let response: Response;
  try {
    response = await fetch(download.url);
  } catch {
    throw new StudyHubError('study_file_network', 'تعذّر تنزيل الملف. راجع الاتصال وجرّب تاني.');
  }
  if (!response.ok) {
    throw new StudyHubError(
      'study_file_download_failed',
      'الملف مش متاح للتنزيل دلوقتي — ممكن تكون مدة حفظه خلصت. جرّب تاني أو ارفعه من جديد من تعديل.',
    );
  }
  const blob = await response.blob();
  const mimeType = download.mime_type || blob.type || 'application/octet-stream';
  return {
    file: new File([blob], download.file_name || 'study-file', { type: mimeType }),
    visibleUntil: download.visible_until,
  };
}

/** askAI/Cosmo attachment shape ({data: base64, mimeType, name, kind}). */
export async function studyFileToAttachment(file: File): Promise<{
  data: string; mimeType: string; name: string; kind: 'image' | 'file';
}> {
  const buffer = new Uint8Array(await file.arrayBuffer());
  let binary = '';
  const chunk = 0x8000;
  for (let offset = 0; offset < buffer.length; offset += chunk) {
    binary += String.fromCharCode(...buffer.subarray(offset, offset + chunk));
  }
  const mimeType = file.type || 'application/octet-stream';
  return {
    data: btoa(binary),
    mimeType,
    name: file.name,
    kind: mimeType.startsWith('image/') ? 'image' : 'file',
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

/**
 * «اعملّي اختبار» file handoff: the downloaded study File itself, held in
 * module memory (a File cannot ride localStorage/sessionStorage) until the
 * create-from-file page mounts in the same tab and takes it — the member
 * then picks count/types/instruction there, on the normal user path.
 * One-shot: taking clears it, and it expires so a stale file never
 * resurfaces on a later, unrelated visit to the create page.
 */
export interface StudyQuizFileHandoff {
  file: File;
  subjectName: string;
  materialTitle: string;
  stashedAt: number;
}

const HANDOFF_MAX_AGE_MS = 5 * 60 * 1000;
let studyQuizFileHandoff: StudyQuizFileHandoff | null = null;

export function stashStudyQuizFile(handoff: Omit<StudyQuizFileHandoff, 'stashedAt'>): void {
  studyQuizFileHandoff = { ...handoff, stashedAt: Date.now() };
}

export function peekStudyQuizFile(): StudyQuizFileHandoff | null {
  if (!studyQuizFileHandoff) return null;
  if (Date.now() - studyQuizFileHandoff.stashedAt > HANDOFF_MAX_AGE_MS) {
    studyQuizFileHandoff = null;
    return null;
  }
  return studyQuizFileHandoff;
}

export function takeStudyQuizFile(): StudyQuizFileHandoff | null {
  const handoff = peekStudyQuizFile();
  studyQuizFileHandoff = null;
  return handoff;
}

export function clearStudyQuizFile(): void {
  studyQuizFileHandoff = null;
}
