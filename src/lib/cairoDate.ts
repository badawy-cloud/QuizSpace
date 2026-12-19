/**
 * The member's own calendar day.
 *
 * Every daily reward in the database resets on the Cairo calendar date, not the
 * UTC date and not the phone's zone, so the UI has to read the same day the
 * server writes. A phone set to another zone, or a member checking the app at
 * 01:00 Cairo, would otherwise disagree with the row it is looking at.
 */
export const CAIRO_TIME_ZONE = 'Africa/Cairo';

/** The Cairo calendar date of an instant, as `YYYY-MM-DD`. */
export const cairoDateKey = (at: Date = new Date()): string =>
  new Intl.DateTimeFormat('en-CA', {
    timeZone: CAIRO_TIME_ZONE,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(at);
