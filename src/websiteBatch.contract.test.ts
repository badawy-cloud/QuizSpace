import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const read = (path: string) => readFileSync(resolve(process.cwd(), path), 'utf8');

describe('2026-12-30 website batch contracts', () => {
  it('keeps the category drift track physical LTR and restores card direction', () => {
    const source = read('src/components/ExtraFeatures.tsx');
    expect(source).toContain('cardDirection: \'rtl\' | \'ltr\'');
    expect(source).toContain('dir="ltr"');
    expect(source).toContain('dir={cardDirection}');
    expect(source).toContain("cardDirection={isAr ? 'rtl' : 'ltr'}");
  });

  it('sets search and card text direction from the text/UI language', () => {
    expect(read('src/components/ExploreSection.tsx')).toContain("dir={isAr ? 'rtl' : 'ltr'}");
    expect(read('src/pages/MyQuizzes.tsx')).toContain('<BidiText as="p" className="mt-1.5 text-start');
    expect(read('src/components/InteractiveQuizCard.tsx')).toContain('<BidiText as="p" className="text-start');
  });

  it('keeps Cosmo starter cards compact enough to clear the composer', () => {
    const hero = read('src/components/cosmo/CosmoWelcomeHero.tsx');
    expect(hero).toContain('sm:py-5 sm:pb-6');
    expect(hero).toContain('min-h-[52px]');
    expect(hero).toContain('sm:min-h-[80px]');
  });

  it('shows the quiz title and description while solving', () => {
    const resolver = read('src/components/QuizResolver.tsx');
    expect(resolver).toContain('<BidiText className="text-start">{quiz.title}</BidiText>');
    expect(resolver).toContain('{quiz.description}');
  });
});
