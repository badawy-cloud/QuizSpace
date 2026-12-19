import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('./ExploreSection.tsx', import.meta.url), 'utf8');
const appRoutes = readFileSync(new URL('../app/AppRoutes.tsx', import.meta.url), 'utf8');

describe('explore card actions', () => {
  // The card renders edit and delete only for its owner or an admin, and it reads that from these
  // props. Explore used to render the card without them, so the buttons existed and never showed.
  it('gives the explore card the owner, the admin flag and both handlers', () => {
    const cardStart = source.indexOf('<InteractiveQuizCard');
    expect(cardStart).toBeGreaterThan(-1);
    const card = source.slice(cardStart, source.indexOf('/>', cardStart));
    for (const prop of ['currentUserId={currentUserId}', 'isAdmin={isAdmin}', 'onEditQuiz={onEditQuiz}', 'onDeleteClick={onDeleteClick}']) {
      expect(card).toContain(prop);
    }
  });

  it('accepts the three props on ExploreSection itself', () => {
    for (const prop of ['isAdmin?: boolean', 'onEditQuiz?: (quiz: Quiz) => void', 'onDeleteClick?: (quizId: string) => void']) {
      expect(source).toContain(prop);
    }
  });

  // A prop that is declared and never supplied defaults to undefined, which is the same silent
  // failure as the one above one level up. AppRoutes is the only caller of ExploreSection.
  it('supplies them from AppRoutes', () => {
    const start = appRoutes.indexOf('<LazyExploreSection');
    expect(start).toBeGreaterThan(-1);
    const block = appRoutes.slice(start, appRoutes.indexOf('/>', start));
    for (const prop of ['isAdmin={isAdminUser}', 'onEditQuiz={', 'onDeleteClick={']) {
      expect(block).toContain(prop);
    }
  });
});

describe('Explore route payload', () => {
  it('loads the quiz feed separately from other feature tabs', () => {
    const explorer = appRoutes.split('const LazyExploreSection = ')[1]?.split('\n')[0];
    expect(explorer).toContain("import('../components/ExploreSection')");
    expect(explorer).not.toContain('ExtraFeatures');
    expect(source).not.toContain('ExtraFeatures');
    expect(source).toContain('data-guide-content-ready');
  });
});
