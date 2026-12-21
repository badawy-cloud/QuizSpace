import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
const read = (f: string) => readFileSync(resolve(process.cwd(), f), 'utf8');
describe('quiz share links and guest landing', () => {
  it('shares the quiz itself, not the current page', () => {
    for (const f of ['src/components/ExploreSection.tsx', 'src/components/ExtraFeatures.tsx']) {
      const s = read(f);
      expect(s).toContain('getPublicQuizShareUrl(id, title, false, lang)');
      expect(s).not.toContain('navigator.share({ title, text: desc, url: window.location.href })');
    }
    expect(read('src/components/StoryCardModal.tsx')).toContain('?quizId=${quizId');
  });
  it('shows the guest landing only to guests', () => {
    expect(read('src/app/AppRoutes.tsx')).toContain("(authIsAuthenticated || (userId && !userId.startsWith('user-guest')))");
  });
});
