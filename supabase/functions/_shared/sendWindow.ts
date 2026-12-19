/**
 * GitHub's scheduled runs do not land on the cron's hour: this workflow's fires have arrived anywhere from
 * minutes to twelve hours late, and some are dropped. So the daily reminder cannot assume it is 14:00.
 * These helpers give it a local clock instead: which local day a fire belongs to (so a late fire still
 * counts as today and a second fire the same day sends nothing) and whether the local hour is civil enough
 * to send at all (so a fire that lands at 01:30 local time sends nothing and lets the next fire catch up).
 */

export const REMINDER_TIME_ZONE = 'Africa/Cairo';
/** Inclusive, local hour. */
export const REMINDER_WINDOW_START_HOUR = 7;
/** Exclusive, local hour. */
export const REMINDER_WINDOW_END_HOUR = 23;

type ZoneParts = { year: number; month: number; day: number; hour: number; minute: number; second: number };

function partsInZone(instant: Date, timeZone: string): ZoneParts {
  const dtf = new Intl.DateTimeFormat('en-US', {
    timeZone,
    hour12: false,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  });
  const found: Record<string, string> = {};
  for (const part of dtf.formatToParts(instant)) {
    if (part.type !== 'literal') found[part.type] = part.value;
  }
  return {
    year: Number(found.year),
    month: Number(found.month),
    day: Number(found.day),
    hour: Number(found.hour) % 24,
    minute: Number(found.minute),
    second: Number(found.second),
  };
}

/** How far the zone's wall clock is ahead of UTC at this instant, in milliseconds. */
function zoneOffsetMs(instant: Date, timeZone: string): number {
  const p = partsInZone(instant, timeZone);
  const wallClockAsUtc = Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second);
  return wallClockAsUtc - (instant.getTime() - instant.getMilliseconds());
}

/** The calendar day the user is living in, as YYYY-MM-DD. */
export function localDayKey(instant: Date, timeZone: string = REMINDER_TIME_ZONE): string {
  const p = partsInZone(instant, timeZone);
  return `${p.year}-${String(p.month).padStart(2, '0')}-${String(p.day).padStart(2, '0')}`;
}

export function localHour(instant: Date, timeZone: string = REMINDER_TIME_ZONE): number {
  return partsInZone(instant, timeZone).hour;
}

/** The UTC instant of local midnight for the local day this instant falls in. */
export function localDayStartUtc(instant: Date, timeZone: string = REMINDER_TIME_ZONE): Date {
  const p = partsInZone(instant, timeZone);
  const midnightAsUtc = Date.UTC(p.year, p.month - 1, p.day, 0, 0, 0);
  const offset = zoneOffsetMs(new Date(midnightAsUtc), timeZone);
  return new Date(midnightAsUtc - offset);
}

/** True when a fire arriving now is at a civil local hour. */
export function inReminderWindow(instant: Date, timeZone: string = REMINDER_TIME_ZONE): boolean {
  const hour = localHour(instant, timeZone);
  return hour >= REMINDER_WINDOW_START_HOUR && hour < REMINDER_WINDOW_END_HOUR;
}
