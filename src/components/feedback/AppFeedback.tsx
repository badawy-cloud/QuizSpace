import FeedbackWidget from './FeedbackWidget';
import { getApiUrl } from '../../lib/origin';

/**
 * The feedback tab as it sits in Quiz Space: Arabic on the left edge (the sidebar owns the right),
 * in the site palette, posting to the Worker that stores it and emails the owner.
 */
export default function AppFeedback({ lang, darkMode }: { lang: 'ar' | 'en'; darkMode: boolean }) {
  return (
    <FeedbackWidget
      lang={lang}
      theme={darkMode ? 'dark' : 'light'}
      side={lang === 'ar' ? 'left' : 'right'}
      width={330}
      accent="#EE8361"
      endpoint={getApiUrl('/api/feedback')}
    />
  );
}
