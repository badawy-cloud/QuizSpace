import React from 'react';
import SwipeRow from './reactbits/SwipeRow';
import './QuizCardRow.css';

interface QuizCardRowProps {
  quizId: string;
  /** Flip to true once the delete is confirmed: the row runs the React Bits collapse. */
  collapse: boolean;
  /** The collapse finished, so the row can be removed from the library. */
  onCollapsed: (quizId: string) => void;
  children: React.ReactNode;
}

/**
 * One quiz card inside the React Bits Swipe Row. The row carries no actions:
 * the card's own hold-to-delete button is the confirmation, and when it
 * completes the card slides away and the row collapses to zero height, so the
 * cards below move up by exactly one card instead of the whole grid reloading
 * under the reader.
 */
export function QuizCardRow({ quizId, collapse, onCollapsed, children }: QuizCardRowProps) {
  const contentRef = React.useRef<HTMLDivElement>(null);
  const [height, setHeight] = React.useState<number | null>(null);

  // The React Bits row needs a pixel height to animate the collapse from; a
  // quiz card is taller than the component's 64px default, so measure it once
  // and follow it when the card reflows.
  React.useLayoutEffect(() => {
    const element = contentRef.current;
    if (!element) return;
    const read = () => {
      const next = Math.round(element.getBoundingClientRect().height);
      if (next > 0) setHeight((prev) => (prev === next ? prev : next));
    };
    read();
    if (typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(read);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  return (
    <SwipeRow
      label={`Quiz ${quizId}`}
      className={`quiz-card-row${height === null ? ' quiz-card-row--auto' : ''}`}
      height={height ?? 0}
      radius={24}
      actions={[]}
      rowColor="transparent"
      collapse={collapse}
      onCollapsed={() => onCollapsed(quizId)}
    >
      <div ref={contentRef} className="quiz-card-row__content" data-quiz-card-row={quizId}>
        {children}
      </div>
    </SwipeRow>
  );
}

export default QuizCardRow;
