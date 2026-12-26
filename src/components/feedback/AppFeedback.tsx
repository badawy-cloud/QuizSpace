import FeedbackWidget, { type FeedbackPayload } from './FeedbackWidget';
import { getApiUrl } from '../../lib/origin';
import { fetchWithAuth } from '../../lib/authFetch';

/**
 * The feedback tab as it sits in Quiz Space: Arabic on the left edge (the sidebar owns the right),
 * in the site palette, posting to the Worker that stores it and emails the owner.
 */
/**
 * Send one message to the Worker, through fetchWithAuth.
 *
 * The worker identifies the member from the Supabase session's bearer. A plain fetch sent none, so
 * every message was answered 401 before it reached a delivery path, and the member saw a send
 * failure for a request that was never a send at all. The status travels on the error so the widget
 * can tell a session problem from a delivery problem.
 */
export async function postFeedback(endpoint: string, payload: FeedbackPayload): Promise<void> {
  const response = await fetchWithAuth(endpoint, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify(payload),
  });
  if (response.ok) return;
  const error = new Error(`feedback ${response.status}`) as Error & { code?: number };
  error.code = response.status;
  throw error;
}

export default function AppFeedback({ lang, darkMode }: { lang: 'ar' | 'en'; darkMode: boolean }) {
  const endpoint = getApiUrl('/api/feedback');
  const send = (payload: FeedbackPayload) => postFeedback(endpoint, payload);
  return (
    <FeedbackWidget
      lang={lang}
      theme={darkMode ? 'dark' : 'light'}
      side={lang === 'ar' ? 'left' : 'right'}
      width={330}
      accent="#EE8361"
      endpoint={endpoint}
      onSubmit={send}
    />
  );
}
