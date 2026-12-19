import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

// A missing file reads as empty so the assertions, not a stack trace, say what broke.
const read = (relative: string) => {
  try {
    return readFileSync(new URL(relative, import.meta.url), 'utf8');
  } catch {
    return '';
  }
};

const routes = read('./AppRoutes.tsx');
const library = read('../pages/MyQuizzes.tsx');
const row = read('../components/QuizCardRow.tsx');
const swipeRow = read('../components/reactbits/SwipeRow.tsx');
const holdDelete = read('../components/QuizHoldDeleteButton.tsx');
const holdButton = read('../components/reactbits/HoldButton.tsx');

describe('deleting a quiz keeps the reader where they were', () => {
  it('drops the quiz from the list instead of refetching the whole catalog', () => {
    const handlers = routes.split('await deleteQuiz(quizId);').slice(1);
    // The library card, the library row, the profile's own list, and now the explore card.
    expect(handlers).toHaveLength(4);
    for (const handler of handlers) {
      expect(handler.slice(0, 600)).toContain('removeQuizFromCatalog(quizId);');
      expect(handler.slice(0, 600)).not.toContain('fetchQuizzesList');
    }
  });

  it('renders every library card through the React Bits row', () => {
    expect(library).toContain("import { QuizCardRow } from '../components/QuizCardRow';");
    expect(library).toContain('<QuizCardRow');
    expect(library).toContain('collapse={collapsingId === quiz.id}');
    expect(library).toContain('onCollapsed={handleRowCollapsed}');
  });

  it('confirms with a hold instead of a dialog', () => {
    expect(library).toContain('<QuizHoldDeleteButton');
    expect(library).toContain('onHold={() => beginDelete(quiz.id)}');
    // The delete dialog is gone: the hold is the confirmation, so nothing is
    // stacked on top of the gesture.
    expect(library).not.toContain('my-quizzes-delete-title');
    expect(library).not.toContain('Delete permanently');
    // Nothing else in the library can start a delete.
    expect(library).not.toContain('requestDelete');
  });

  it('collapses the card first and deletes once the collapse is over', () => {
    expect(library).toContain('setCollapsingId((current) => current ?? quizId);');
    expect(library).not.toContain('onDeleteQuiz(id)');
    expect(library).toContain('if (collapsingId !== quizId) return;');
    expect(library).toContain('onDeleteQuiz(quizId);');
  });

  it('takes the confirmation from the vendored React Bits hold button', () => {
    expect(holdDelete).toContain("import HoldButton from './reactbits/HoldButton';");
    expect(holdDelete).toContain('holdTime={QUIZ_DELETE_HOLD_MS}');
    expect(holdDelete).toContain('onHold={onHold}');
    // A hold that is released early must not reach the page at all.
    expect(holdDelete).not.toContain('onTap={onHold}');
    expect(holdButton).toContain("data-phase={phase}");
    expect(holdButton).toContain("if (e.key === 'Escape')");
  });

  it('does not replay the entrance animation over the cards that stayed', () => {
    expect(library).toContain('.my-quiz-card-wrapper:not([data-entered])');
  });

  it('uses the vendored React Bits collapse rather than a fade of its own', () => {
    expect(row).toContain("import SwipeRow from './reactbits/SwipeRow';");
    expect(row).toContain('collapse={collapse}');
    expect(row).toContain('onCollapsed={() => onCollapsed(quizId)}');
    expect(swipeRow).toContain("setPhase('collapsing')");
    expect(swipeRow).toContain('data-phase={phase}');
  });
});
