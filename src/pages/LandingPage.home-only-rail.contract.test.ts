import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const landing = readFileSync(new URL('./LandingPage.tsx', import.meta.url), 'utf8');

/**
 * The home page carries one quiz surface: the rotating row of the newest quizzes. The full
 * listing, its search box, its subject chips and its header all belong to Explore, so a
 * regression that puts the grid back on the home page fails here.
 */
describe('home page quiz surfaces', () => {
  it('keeps the rotating newest-quizzes row and the way to Explore', () => {
    expect(landing).toContain('<LatestQuizzesRail');
    expect(landing).toContain('onExplore={onExplore}');
    expect(landing).toContain('<HomeStorySections');
  });

  it('lists no quizzes of its own', () => {
    expect(landing).not.toContain('dashboard-quiz-search');
    expect(landing).not.toContain('ابحث باسم الاختبار');
    expect(landing).not.toContain('filteredQuizzes');
    expect(landing).not.toContain('onStartQuiz(quiz.id)');
  });

  it('keeps the guide anchor on the row that is left', () => {
    expect(landing).toContain('<div data-guide="home-start">');
  });
});
