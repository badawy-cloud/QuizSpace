/**
 * Telling a member the reading service refused, instead of telling them their file is empty.
 *
 * The OCR route answers 200 even when the provider behind it refuses the call, and hands back pages
 * with no text. The app then treats every page as a page that read nothing: the member is told their
 * paper's pages were not read, and looks for a fault in their own file. The refusal was the service's.
 *
 * So a refusal is recognised from the provider's own message and raised as one error, before the run
 * spends any more calls on a service that is not answering.
 */
import type { OcrOutcome, OcrProviderFailure } from './cosmoOcr';

/** What a provider says when it is out of quota or otherwise refusing service, not failing to read. */
const REFUSAL = /quota|allocation|rate limit|too many requests|used up|exceeded|upgrade|unauthori[sz]ed|invalid api key|forbidden|unavailable/i;

/** The Arabic sentence a member reads when the service refused. It says what happened and what to do. */
export const OCR_REFUSAL_MESSAGE = 'تعذر قراءة الملف الآن: خدمة القراءة رفضت الطلب. لم يتم إنشاء أي أسئلة ولم تُخصم محاولة، جرّب تاني بعد شوية.';

export function isProviderRefusal(failures: OcrProviderFailure[] | undefined): boolean {
  return (failures || []).some(failure => REFUSAL.test(String(failure?.message || '')));
}

/**
 * Whether this outcome is a service refusal rather than a file with nothing in it.
 *
 * Both look the same from the outside - every page came back without text - so the provider's own
 * message is what decides. A file whose pages are genuinely blank has no provider failure at all.
 */
export function outcomeIsRefusal(outcome: Pick<OcrOutcome, 'failed' | 'pages' | 'failures'> | null | undefined): boolean {
  if (!outcome) return false;
  const failed = Array.isArray(outcome.failed) ? outcome.failed.length : 0;
  if (!failed) return false;
  if (!isProviderRefusal(outcome.failures)) return false;
  return failed >= (Number(outcome.pages) || 0);
}

/** One line for the record, with the provider's own words kept where the engineers look. */
export function refusalRecord(outcome: Pick<OcrOutcome, 'failed' | 'pages' | 'failures'> | null | undefined): string {
  const failures = outcome?.failures || [];
  const first = failures.find(failure => REFUSAL.test(String(failure?.message || ''))) || failures[0];
  return `OCR refused: pages ${outcome?.failed?.length || 0}/${outcome?.pages || 0} failed; provider says: ${String(first?.message || 'no message').slice(0, 200)}`;
}
