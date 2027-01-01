import { describe, expect, it } from 'vitest';
import {
  groupMaterialsByType, isLimitError, normalizeStudyHub, progressOf,
  studyErrorMessage,
  type StudyHubData, type StudyLimits, type StudyMaterial,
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
  created_at: '', visible_until: '', explanations: [], quizzes: [],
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
