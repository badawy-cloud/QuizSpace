/**
 * What the app knows about an account's plan, as three states rather than two.
 *
 * A plan read that has not answered yet is not a Free plan. Treating it as one
 * painted paying members as Free on a cold load, which is what the owner saw on
 * the live site: the four second profile budget expired, there was nothing cached
 * on that device, and the header said «الخطة المجانية» to a Diamond account.
 *
 * `unknown` is the state for exactly that case. It resolves to `paid` or `free`
 * as soon as the server answers, and nothing that spends or unlocks is allowed to
 * read it as free: authorization stays on the server.
 */
export type PlanState = 'unknown' | 'paid' | 'free';

export function planStateOf(
  isPremium: boolean | undefined,
  planKnown: boolean | undefined,
): PlanState {
  if (planKnown === false) return 'unknown';
  return isPremium ? 'paid' : 'free';
}

/**
 * The label the header carries. Unknown says it is still reading rather than
 * naming a plan the account may not hold.
 */
export function planLabel(state: PlanState, planName: string | undefined, isAr: boolean): string {
  if (state === 'unknown') return isAr ? 'بنتأكد من خطتك…' : 'Checking your plan…';
  if (state === 'paid') {
    const name = (planName || '').trim();
    if (!name) return isAr ? 'خطة مدفوعة' : 'Paid plan';
    return isAr ? `خطة ${name}` : `${name} plan`;
  }
  return isAr ? 'الخطة المجانية' : 'Free plan';
}
