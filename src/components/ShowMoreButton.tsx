import React from 'react';
import { ChevronDown, Loader2 } from 'lucide-react';

/**
 * The one «عرض المزيد» door every capped list opens through: a plain solid
 * button (no gradient), a spinner while the next page is on its way, and a
 * quiet end-of-list line once there is nothing older to bring. Callers own
 * the paging state; this only says what the member can do next.
 */
export function ShowMoreButton({
  isAr = true,
  hasMore,
  loading = false,
  onClick,
  label,
  endLabel,
}: {
  isAr?: boolean;
  hasMore: boolean;
  loading?: boolean;
  onClick: () => void;
  label?: string;
  /** Shown instead of the button when the list is complete. Omit to show nothing. */
  endLabel?: string;
}) {
  if (!hasMore) {
    if (!endLabel) return null;
    return (
      <p className="py-3 text-center text-xs font-bold text-slate-400 dark:text-slate-500">
        {endLabel}
      </p>
    );
  }
  return (
    <div className="flex justify-center py-2">
      <button
        type="button"
        onClick={onClick}
        disabled={loading}
        className="flex min-h-11 items-center gap-2 rounded-xl border border-slate-300 bg-white px-5 py-2.5 text-sm font-black text-slate-700 shadow-sm transition hover:border-primary hover:text-primary disabled:cursor-wait disabled:opacity-60 dark:border-slate-700 dark:bg-slate-900 dark:text-slate-200"
      >
        {loading ? (
          <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" />
        ) : (
          <ChevronDown className="h-4 w-4" aria-hidden="true" />
        )}
        <span>
          {loading
            ? isAr
              ? 'جاري التحميل…'
              : 'Loading…'
            : label || (isAr ? 'عرض المزيد' : 'Show more')}
        </span>
      </button>
    </div>
  );
}
