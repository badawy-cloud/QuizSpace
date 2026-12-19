/**
 * A comparison or a misconception is a table on this board, not two columns of prose.
 *
 * The writer kept answering a comparison with a columns layout of text nodes, and a table that did
 * arrive could still vanish because the schema drops one that has no header row. So the rule is
 * checked here, on the step's own words, and a step that fails it goes back once for a table. A step
 * that comes back without one is drawn as it is, with the reason left in window.__layoutFixes: never
 * a silent downgrade, and never the renderer guessing a table out of paired lines.
 */

const COMPARISON = /مقارن|الفرق|مقابل|خطأ شائع|\bversus\b|\bvs\.?\b|\bdifference\b|\bcommon mistake\b/i;

export interface StepLike {
  title?: string;
  narration?: string;
  intent?: string;
  nodes?: unknown[];
}

export function isComparisonStep(step: StepLike): boolean {
  if (step.intent === 'misconception') return true;
  return COMPARISON.test(`${step.title ?? ''} ${step.narration ?? ''}`);
}

export function hasTableNode(step: StepLike): boolean {
  return (step.nodes ?? []).some(n => (n as { type?: string } | null)?.type === 'table');
}

/** The schema drops a table it cannot draw and says so; that warning is the evidence the table existed. */
export const TABLE_DROPPED = /a table needs a header row/i;

export function droppedTableReason(warnings: string[] | undefined): string | null {
  const hit = (warnings ?? []).find(w => TABLE_DROPPED.test(w));
  return hit ? hit.replace(/^step \d+,\s*node \d+:\s*/i, '').trim() : null;
}

/** Whether this step has to go back for a table, and the reason the repair call carries. */
export function needsTableRepair(step: StepLike, warnings?: string[]): { needed: boolean; reason: string } {
  if (!isComparisonStep(step)) return { needed: false, reason: '' };
  const dropped = droppedTableReason(warnings);
  if (hasTableNode(step) && !dropped) return { needed: false, reason: '' };
  return { needed: true, reason: dropped ?? 'no table node: the step arrived as prose' };
}

export interface LayoutFixLog {
  fixes?: string[];
  problems?: string[];
  tableRepairs?: string[];
}

/** Why a comparison step is drawn without its table, where a person can read it on the live board. */
export function noteTableRepair(note: string): void {
  if (typeof window === 'undefined') return;
  const w = window as unknown as { __layoutFixes?: LayoutFixLog };
  const log = (w.__layoutFixes ??= {});
  log.tableRepairs = [...(log.tableRepairs ?? []), note].slice(-20);
}

/** A repaired step must be a table: anything else means the repair did not do its job. */
export function repairedStepHasTable(rawStep: unknown): boolean {
  const step = rawStep as { nodes?: unknown[] } | null;
  return !!step && typeof step === 'object' && hasTableNode(step);
}
