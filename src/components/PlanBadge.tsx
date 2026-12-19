import { Gem } from 'lucide-react';
import { planLabel, planStateOf, type PlanState } from '../lib/planState';

/**
 * The plan chip in the account header. Three states, and the unknown one never
 * wears the Free colours: a plan that has not been read is not a free plan.
 */
export default function PlanBadge({
  isPremium,
  planKnown,
  planName,
  isAr,
}: {
  isPremium?: boolean;
  planKnown?: boolean;
  planName?: string;
  isAr: boolean;
}) {
  const state: PlanState = planStateOf(isPremium, planKnown);
  const label = planLabel(state, planName, isAr);
  const tone =
    state === 'paid'
      ? 'border-sky-200/80 bg-sky-50 text-sky-700 dark:border-sky-900/60 dark:bg-sky-950/30 dark:text-sky-300'
      : state === 'unknown'
        ? 'border-slate-200/80 bg-slate-50 text-slate-500 dark:border-white/10 dark:bg-slate-900/40 dark:text-slate-300'
        : 'border-sky-200/80 bg-sky-50 text-sky-700 dark:border-sky-900/60 dark:bg-sky-950/30 dark:text-sky-300';
  return (
    <div
      className={`inline-flex w-fit items-center gap-2 rounded-2xl border px-3.5 py-2 text-xs font-black ${tone}`}
      data-plan-state={state}
    >
      <Gem className="h-4 w-4" />
      <span>{label}</span>
    </div>
  );
}
