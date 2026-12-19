import React from 'react';
import { Trash2 } from 'lucide-react';
import HoldButton from './reactbits/HoldButton';
import { showAppMessage } from './Toast';
import './QuizHoldDeleteButton.css';

/** How long the delete has to be held before it counts. */
export const QUIZ_DELETE_HOLD_MS = 2000;

interface QuizHoldDeleteButtonProps {
  lang: 'ar' | 'en';
  /** The card is already leaving: a second hold must not ask for a second delete. */
  disabled?: boolean;
  /** The hold finished. Nothing has been sent yet; the page owns the delete. */
  onHold: () => void;
}

/**
 * The library's delete control. A completed hold is the confirmation, so a hold
 * released early cancels with nothing sent and no dialog sits on top of the
 * gesture. A plain tap only says how the control works.
 */
export function QuizHoldDeleteButton({ lang, disabled = false, onHold }: QuizHoldDeleteButtonProps) {
  const isAr = lang === 'ar';
  const hint = isAr ? 'اضغط مع الاستمرار على «حذف» لتأكيده' : 'Press and hold Delete to confirm';

  return (
    <span className="quiz-hold-delete-wrap" title={hint}>
      <HoldButton
        className="quiz-hold-delete"
        size="sm"
        radius={12}
        holdTime={QUIZ_DELETE_HOLD_MS}
        backgroundColor="var(--quiz-hold-bg)"
        textColor="var(--quiz-hold-ink)"
        fillColor="#dc2626"
        fillTextColor="#ffffff"
        disabled={disabled}
        icon={<Trash2 className="h-3.5 w-3.5" aria-hidden="true" />}
        doneLabel={isAr ? 'تم الحذف' : 'Deleted'}
        onHold={onHold}
        onTap={() => showAppMessage(hint)}
      >
        {isAr ? 'حذف' : 'Delete'}
      </HoldButton>
    </span>
  );
}

export default QuizHoldDeleteButton;
