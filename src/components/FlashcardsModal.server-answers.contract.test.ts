import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const modal = readFileSync(new URL('./FlashcardsModal.tsx', import.meta.url), 'utf8');
const resolver = readFileSync(new URL('./QuizResolver.tsx', import.meta.url), 'utf8');

// The back of a flashcard used to be the answer key, one card at a time: it read
// correctIndex, correctAnswer and explanation straight off the quiz payload. Once the
// key lives only in the private table that read is either empty or a way back to the
// answers, so the card is built from the server's own review rows and nothing else.
describe('flashcards take their answer from the server, not the payload', () => {
  it('resolves a card from the served answer map only', () => {
    expect(modal).toContain('serverAnswers?.[currentQ.id]');
    expect(modal).not.toContain('currentQ?.correctIndex');
    expect(modal).not.toContain('currentQ?.correctAnswer');
    expect(modal).not.toContain('currentQ?.explanation');
  });

  it('says the answer is locked before an attempt, in both languages', () => {
    expect(modal).toContain("'الإجابة بعد الحل'");
    expect(modal).toContain("'ANSWER LOCKED'");
    expect(modal).toContain('الإجابة تظهر بعد أن تحل الاختبار');
    expect(modal).toContain('The answer unlocks after you finish the quiz.');
  });

  it('shows the verified chip only once an answer is revealed', () => {
    expect(modal).toContain('const answerRevealed = correctAnswerText !== \'\';');
    expect(modal).toMatch(/\{answerRevealed && \(\s*<span[^>]*>\s*<CheckCircle2/);
  });

  it('fills the map from the review rows the resolver already loads, and passes it down', () => {
    expect(resolver).toContain('const [serverReviewAnswers, setServerReviewAnswers] = React.useState<Record<string, FlashcardsServerAnswer>>({});');
    expect(resolver).toContain('serverAnswers={serverReviewAnswers}');
    // Both served paths fill it: the attempt review and the verified daily result.
    expect(resolver.match(/setServerReviewAnswers\(/g)?.length).toBeGreaterThanOrEqual(3);
    expect(resolver).toContain('answer.correct_index');
    expect(resolver).toContain('answer.explanation');
  });

  it('clears the map when the quiz changes, so no card inherits another quiz\'s answer', () => {
    expect(resolver).toMatch(/setAttemptHasNoAnswers\(false\);\s*setServerReviewAnswers\(\{\}\);/);
  });
});
