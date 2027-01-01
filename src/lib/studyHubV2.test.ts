import { describe, expect, it } from 'vitest';
import {
  isLimitError, studyErrorMessage, subjectProgress,
  type StudyLimits, type StudyMaterial,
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

describe('subjectProgress', () => {
  const mat = (kind: StudyMaterial['kind'], ref: string | null): StudyMaterial => ({
    id: ref ?? kind, subject_id: 's', kind, title: 't', source_ref: ref,
    note: null, created_at: '', visible_until: '',
  });
  it('counts only solved linked quizzes', () => {
    const progress = subjectProgress(
      [mat('quiz', 'q1'), mat('quiz', 'q2'), mat('note', null)],
      new Set(['q1']),
    );
    expect(progress).toEqual({ linkedQuizzes: 2, solvedQuizzes: 1, percent: 50 });
  });
  it('is zero without linked quizzes', () => {
    expect(subjectProgress([mat('file', null)], new Set()).percent).toBe(0);
  });
});
