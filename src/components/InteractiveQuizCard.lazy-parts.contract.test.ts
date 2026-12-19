import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const source = readFileSync(new URL('./InteractiveQuizCard.tsx', import.meta.url), 'utf8');

// Every Explore visitor downloaded the PDF builder and the essay-review modal before the first card
// could paint, because the card imported them statically. They are needed only when someone presses a
// button, so they load on intent, and the buttons say so while they work.
describe('quiz card heavy parts load on intent', () => {
  it('does not import the PDF builder or the essay modal statically', () => {
    expect(source).not.toMatch(/import\s*\{[^}]*(createQuizPdfPro|printQuizPdfPro|getQuizPdfProFileName)[^}]*\}\s*from/);
    expect(source).not.toMatch(/import\s*\{\s*EssayReviewModal\s*\}\s*from/);
    expect(source).toContain("import('../lib/quizPdfPro')");
    expect(source).toContain("import('./EssayReviewModal')");
  });

  it('starts the fetch when the panel that offers each part opens', () => {
    expect(source).toMatch(/openPdfSettings = \(\) => \{[\s\S]*?prefetch\(loadQuizPdfPro\)/);
    expect(source).toMatch(/openAttempts = async[\s\S]*?prefetch\(loadEssayReviewModal\)/);
  });

  it('shows a busy state on download and print instead of looking dead', () => {
    expect(source).toContain('const [pdfBusy, setPdfBusy] = useState(false);');
    expect(source.match(/disabled=\{pdfBusy\}/g)).toHaveLength(3);
    expect(source.match(/setPdfBusy\(false\)/g)?.length).toBeGreaterThanOrEqual(2);
  });

  it('keeps the review modal mounted only while it is open', () => {
    expect(source).toContain('{essayReviewOpen && (');
  });
});
