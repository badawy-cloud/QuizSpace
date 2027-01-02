import { describe, expect, it } from 'vitest';
import {
  clearStudyQuizFile, completedExplanationsCount, explanationStatus,
  formatStudyFileSize, groupMaterialsByType, hasPendingExplanation,
  isLimitError, normalizeStudyExplanation, normalizeStudyHub,
  normalizeStudyMaterialFile, peekStudyQuizFile, progressOf,
  stashStudyQuizFile, STUDY_FILE_MAX_BYTES, studyErrorMessage,
  studyExplanationFailureMessage, studyTitleFromFileName, takeStudyQuizFile,
  validateStudyFile,
  type StudyExplanation, type StudyHubData, type StudyLimits, type StudyMaterial,
} from './studyHubV2';

const free: StudyLimits = {
  tier: 'free', subjects_per_month: 3, materials_per_subject: 10,
  explanations_per_subject: 20, retention_days: 7, cosmo_per_day: 10,
  files_per_day: 3, images_per_day: 5,
};

describe('studyErrorMessage', () => {
  it('names the exact cap and tier on limit errors', () => {
    expect(studyErrorMessage('study_subject_limit', free)).toContain('3');
    expect(studyErrorMessage('study_material_limit', free)).toContain('10');
    expect(studyErrorMessage('study_explanation_limit', free)).toContain('20');
    expect(studyErrorMessage('study_subject_limit', free)).toContain('البداية');
  });
  it('never blames silently: unknown still explains nothing was saved', () => {
    expect(studyErrorMessage('unknown', free)).toContain('ما اتحفظش');
  });
  it('flags upgrade-worthy errors', () => {
    expect(isLimitError('study_subject_limit')).toBe(true);
    expect(isLimitError('study_subject_over_plan')).toBe(true);
    expect(isLimitError('invalid_material')).toBe(false);
  });
});

const mat = (
  id: string,
  materialType: StudyMaterial['material_type'],
  completed: boolean,
): StudyMaterial => ({
  id, subject_id: 's', kind: 'note', material_type: materialType, title: id,
  source_ref: null, note: null, completed,
  completed_at: completed ? '2027-01-01T00:00:00Z' : null,
  created_at: '', visible_until: '', file: null, explanations: [], quizzes: [],
});

describe('progressOf (v3: completed materials / total)', () => {
  it('rolls completion up to the subject, split by lecture/section', () => {
    const progress = progressOf([
      mat('l1', 'lecture', true),
      mat('l2', 'lecture', false),
      mat('s1', 'section', true),
      mat('s2', 'section', true),
    ]);
    expect(progress).toEqual({
      materials_total: 4, materials_completed: 3,
      lectures_total: 2, lectures_completed: 1,
      sections_total: 2, sections_completed: 2,
      percent: 75,
    });
  });
  it('a lectures-only subject has zero sections and still computes', () => {
    const progress = progressOf([mat('l1', 'lecture', true), mat('l2', 'lecture', true)]);
    expect(progress.sections_total).toBe(0);
    expect(progress.percent).toBe(100);
  });
  it('is zero with no materials', () => {
    expect(progressOf([]).percent).toBe(0);
    expect(progressOf([]).materials_total).toBe(0);
  });
});

describe('groupMaterialsByType', () => {
  it('splits محاضرات from سكاشن keeping order', () => {
    const { lectures, sections } = groupMaterialsByType([
      mat('l1', 'lecture', false), mat('s1', 'section', false), mat('l2', 'lecture', true),
    ]);
    expect(lectures.map((m) => m.id)).toEqual(['l1', 'l2']);
    expect(sections.map((m) => m.id)).toEqual(['s1']);
  });
});

describe('normalizeStudyHub', () => {
  it('fills v3 fields from a pre-v3 payload instead of crashing', () => {
    const raw = {
      month: '2027-01', rank: 1, tier: 'free', limits: free, retention_days: 7,
      usage: { subjects: 1, materials: 1, explanations: 1 },
      month_focus: null,
      subjects: [{
        id: 's', name: 'تشريح', target_month: '2027-01', exam_date: null,
        color_key: 'turquoise', icon_key: 'book', sort_order: 0,
        archived: false, created_at: '',
      }],
      materials: [{
        id: 'm1', subject_id: 's', kind: 'note', title: 'محاضرة 1',
        source_ref: null, note: null, created_at: '', visible_until: '',
      }],
      explanations: [{
        id: 'e1', subject_id: 's', material_id: 'm1', title: 'شرح',
        body_md: 'x', source_kind: 'cosmo', created_at: '', visible_until: '',
      }],
    } as unknown as StudyHubData;
    const hub = normalizeStudyHub(raw);
    expect(hub.materials[0].material_type).toBe('lecture');
    expect(hub.materials[0].completed).toBe(false);
    expect(hub.materials[0].quizzes).toEqual([]);
    expect(hub.materials[0].explanations.map((e) => e.id)).toEqual(['e1']);
    expect(hub.subjects[0].progress.materials_total).toBe(1);
    expect(hub.usage.material_quizzes).toBe(0);
  });
});

describe('validateStudyFile (direct study upload gate)', () => {
  it('accepts every promised type and names its mime', () => {
    const cases: Array<[string, string, string]> = [
      ['lecture.pdf', 'application/pdf', 'application/pdf'],
      ['lecture.doc', 'application/msword', 'application/msword'],
      ['lecture.docx', '', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
      ['sheet.xls', 'application/vnd.ms-excel', 'application/vnd.ms-excel'],
      ['sheet.xlsx', '', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'],
      ['slides.ppt', 'application/vnd.ms-powerpoint', 'application/vnd.ms-powerpoint'],
      ['slides.pptx', '', 'application/vnd.openxmlformats-officedocument.presentationml.presentation'],
      ['notes.txt', 'text/plain', 'text/plain'],
      ['notes.md', '', 'text/markdown'],
      ['scan.jpg', 'image/jpeg', 'image/jpeg'],
      ['scan.png', 'image/png', 'image/png'],
      ['scan.webp', 'image/webp', 'image/webp'],
    ];
    for (const [name, type, mimeType] of cases) {
      expect(validateStudyFile({ name, size: 1024, type })).toMatchObject({ ok: true, mimeType });
    }
  });
  it('refuses other types in Arabic, naming what is allowed', () => {
    const result = validateStudyFile({ name: 'archive.zip', size: 1024, type: 'application/zip' });
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.error).toContain('مش مدعوم');
    expect(validateStudyFile({ name: 'noextension', size: 1024 }).ok).toBe(false);
  });
  it('refuses a mime that contradicts the extension instead of relabeling', () => {
    const result = validateStudyFile({ name: 'lecture.pdf', size: 1024, type: 'image/png' });
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.error).toContain('مش مطابق');
  });
  it('enforces the exact 10MiB cap and refuses empty files', () => {
    expect(validateStudyFile({ name: 'a.pdf', size: STUDY_FILE_MAX_BYTES, type: 'application/pdf' }).ok).toBe(true);
    const over = validateStudyFile({ name: 'a.pdf', size: STUDY_FILE_MAX_BYTES + 1, type: 'application/pdf' });
    expect(over.ok).toBe(false);
    if (!over.ok) expect(over.error).toContain('10 ميجا');
    expect(validateStudyFile({ name: 'a.pdf', size: 0, type: 'application/pdf' }).ok).toBe(false);
  });
});

describe('normalizeStudyMaterialFile + hub file field', () => {
  it('keeps a ready file and defaults malformed fields safely', () => {
    expect(normalizeStudyMaterialFile({ name: 'a.pdf', mime: 'application/pdf', size: 2048, ready: true }))
      .toEqual({ name: 'a.pdf', mime: 'application/pdf', size: 2048, ready: true });
    expect(normalizeStudyMaterialFile({ name: 'a.pdf' }))
      .toEqual({ name: 'a.pdf', mime: '', size: 0, ready: false });
  });
  it('legacy/absent/malformed file becomes null (name-only, no fake bytes)', () => {
    expect(normalizeStudyMaterialFile(null)).toBeNull();
    expect(normalizeStudyMaterialFile(undefined)).toBeNull();
    expect(normalizeStudyMaterialFile({ ready: true })).toBeNull();
    expect(normalizeStudyMaterialFile('a.pdf')).toBeNull();
  });
  it('normalizeStudyHub carries file through and nulls the legacy shape', () => {
    const raw = {
      month: '2027-01', rank: 1, tier: 'free', limits: free, retention_days: 7,
      usage: { subjects: 1, materials: 2, explanations: 0, material_quizzes: 0 },
      month_focus: null, subjects: [], explanations: [],
      materials: [
        {
          id: 'm1', subject_id: 's', kind: 'file', material_type: 'lecture', title: 'محاضرة 1',
          source_ref: null, note: null, completed: false, completed_at: null,
          created_at: '', visible_until: '2027-01-08T00:00:00Z',
          file: { name: 'lec1.pdf', mime: 'application/pdf', size: 4096, ready: true },
          explanations: [], quizzes: [],
        },
        {
          id: 'm2', subject_id: 's', kind: 'file', material_type: 'lecture', title: 'محاضرة قديمة',
          source_ref: 'old-lecture.pdf', note: null, completed: false, completed_at: null,
          created_at: '', visible_until: '2027-01-08T00:00:00Z',
          explanations: [], quizzes: [],
        },
      ],
    } as unknown as StudyHubData;
    const hub = normalizeStudyHub(raw);
    expect(hub.materials[0].file).toEqual({ name: 'lec1.pdf', mime: 'application/pdf', size: 4096, ready: true });
    expect(hub.materials[1].file).toBeNull();
    expect(hub.materials[1].source_ref).toBe('old-lecture.pdf');
  });
});

describe('study file helpers', () => {
  it('formats sizes in Arabic units', () => {
    expect(formatStudyFileSize(512)).toContain('بايت');
    expect(formatStudyFileSize(2048)).toContain('كيلوبايت');
    expect(formatStudyFileSize(3 * 1024 * 1024)).toContain('ميجا');
  });
  it('prefills the title from the file name without its extension', () => {
    expect(studyTitleFromFileName('محاضرة التشريح 3.pdf')).toBe('محاضرة التشريح 3');
    expect(studyTitleFromFileName('archive.tar.gz')).toBe('archive.tar');
  });
  it('hands the actual File over exactly once', () => {
    clearStudyQuizFile();
    const file = new File(['bytes'], 'lec.pdf', { type: 'application/pdf' });
    stashStudyQuizFile({ file, subjectName: 'تشريح', materialTitle: 'محاضرة 1' });
    expect(peekStudyQuizFile()?.file).toBe(file);
    expect(takeStudyQuizFile()?.file).toBe(file);
    expect(takeStudyQuizFile()).toBeNull();
    expect(peekStudyQuizFile()).toBeNull();
  });
});

describe('explanation status (server-produced شرح)', () => {
  const exp = (patch: Partial<StudyExplanation>): StudyExplanation => ({
    id: 'e', subject_id: 's', material_id: 'm', title: 'شرح', body_md: null,
    source_kind: 'cosmo', status: 'pending', error_code: null, attempt_count: 1,
    requested_at: null, completed_at: null, failed_at: null,
    created_at: '', visible_until: '', ...patch,
  });

  it('counts completed only; pending is detectable for polling', () => {
    const rows = [
      exp({ id: 'done', status: 'completed', body_md: 'النص' }),
      exp({ id: 'wait', status: 'pending' }),
      exp({ id: 'ack', status: 'failed', error_code: 'ack_only' }),
    ];
    expect(completedExplanationsCount(rows)).toBe(1);
    expect(hasPendingExplanation(rows)).toBe(true);
    expect(hasPendingExplanation(rows.filter((r) => r.id !== 'wait'))).toBe(false);
  });

  it('pre-status rows: body reads completed, bodyless reads failed', () => {
    const legacy = { status: undefined, body_md: 'شرح قديم' } as unknown as StudyExplanation;
    const ack = { status: undefined, body_md: null } as unknown as StudyExplanation;
    expect(explanationStatus(legacy)).toBe('completed');
    expect(explanationStatus(ack)).toBe('failed');
  });

  it('normalize nulls body unless completed and fills attempt fields', () => {
    const pending = normalizeStudyExplanation(exp({ body_md: 'تأكيد استلام بس' }));
    expect(pending.body_md).toBeNull();
    expect(pending.attempt_count).toBe(1);
    const done = normalizeStudyExplanation(
      exp({ status: 'completed', body_md: 'الشرح الكامل', attempt_count: undefined as never }),
    );
    expect(done.body_md).toBe('الشرح الكامل');
    expect(done.attempt_count).toBe(0);
  });

  it('failure copy covers every server error_code in Arabic', () => {
    expect(studyExplanationFailureMessage('ack_only')).toContain('تأكيد استلام');
    expect(studyExplanationFailureMessage('timeout')).toContain('حاول تاني');
    expect(studyExplanationFailureMessage('gateway_failed')).toContain('حاول تاني');
    expect(studyExplanationFailureMessage('gateway_unavailable')).toContain('مش متاحة');
    expect(studyExplanationFailureMessage('daily_limit')).toContain('حد طلبات');
    expect(studyExplanationFailureMessage('file_unavailable')).toContain('الملف');
    expect(studyExplanationFailureMessage('nope')).toContain('حاول تاني');
    expect(studyExplanationFailureMessage(null)).toContain('حاول تاني');
  });

  it('normalizeStudyHub carries status into nested material explanations', () => {
    const raw = {
      month: '2027-01', rank: 1, tier: 'free', limits: free, retention_days: 7,
      usage: { subjects: 1, materials: 1, explanations: 2, material_quizzes: 0 },
      month_focus: null, subjects: [],
      materials: [{
        id: 'm1', subject_id: 's', kind: 'file', material_type: 'lecture', title: 'محاضرة 1',
        source_ref: null, note: null, completed: false, completed_at: null,
        created_at: '', visible_until: '', file: null, quizzes: [],
        explanations: [
          {
            id: 'e1', subject_id: 's', material_id: 'm1', title: 'شرح', body_md: null,
            source_kind: 'cosmo', status: 'pending', error_code: null, attempt_count: 1,
            requested_at: '2027-01-01T00:00:00Z', completed_at: null, failed_at: null,
            created_at: '', visible_until: '',
          },
          {
            id: 'e2', subject_id: 's', material_id: 'm1', title: 'شرح قديم', body_md: 'نص',
            source_kind: 'cosmo', created_at: '', visible_until: '',
          },
        ],
      }],
      explanations: [],
    } as unknown as StudyHubData;
    const hub = normalizeStudyHub(raw);
    expect(hub.materials[0].explanations.map((e) => e.status)).toEqual(['pending', 'completed']);
    expect(completedExplanationsCount(hub.materials[0].explanations)).toBe(1);
    expect(hasPendingExplanation(hub.materials[0].explanations)).toBe(true);
  });
});
