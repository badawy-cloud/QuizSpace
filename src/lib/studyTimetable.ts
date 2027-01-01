/**
 * «مذاكرتي» timetable persistence: Supabase RPCs (study_timetable_get/save/
 * set_done, own-row only in the database) with a localStorage cache and an
 * offline queue for done-toggles. The cache is what renders first and what
 * survives a dropped connection; queued toggles sync on reconnect.
 */
import { supabase } from './supabaseClient';
import type { StudyPlan } from './studyPlan';

export interface StudyTimetableRecord {
  minutesPerDay: number;
  examDate: string | null;
  startDate: string;
  plan: StudyPlan;
  updatedAt: string | null;
}

export interface StudyHubCache {
  timetable: StudyTimetableRecord | null;
  /** item id -> done, as last known (server + queued local toggles). */
  done: Record<string, boolean>;
  /** Done-toggles not yet confirmed by the server. */
  queue: Array<{ itemId: string; done: boolean }>;
  /** Last accepted Cosmo order, keyed by the aggregate hash it answered. */
  cosmoOrder: { hash: string; order: string[] } | null;
}

const EMPTY_CACHE: StudyHubCache = { timetable: null, done: {}, queue: [], cosmoOrder: null };

const cacheKey = (userId: string) => `quiz_study_hub_v1:${userId}`;

export function readStudyHubCache(userId: string): StudyHubCache {
  try {
    const raw = localStorage.getItem(cacheKey(userId));
    if (!raw) return { ...EMPTY_CACHE };
    const parsed = JSON.parse(raw) as Partial<StudyHubCache>;
    return {
      timetable: parsed.timetable ?? null,
      done: parsed.done && typeof parsed.done === 'object' ? parsed.done : {},
      queue: Array.isArray(parsed.queue) ? parsed.queue : [],
      cosmoOrder: parsed.cosmoOrder ?? null,
    };
  } catch {
    return { ...EMPTY_CACHE };
  }
}

export function writeStudyHubCache(userId: string, cache: StudyHubCache): void {
  try {
    localStorage.setItem(cacheKey(userId), JSON.stringify(cache));
  } catch {
    // A full/blocked storage must never break the page; the server copy
    // (when reachable) is still the source of truth.
  }
}

function recordFromRow(row: any): StudyTimetableRecord | null {
  if (!row || typeof row !== 'object' || !row.plan) return null;
  return {
    minutesPerDay: Number(row.minutes_per_day) || 60,
    examDate: row.exam_date ?? null,
    startDate: String(row.start_date ?? ''),
    plan: row.plan as StudyPlan,
    updatedAt: row.updated_at ?? null,
  };
}

/**
 * Server copy merged over the cache. Queued (unsynced) toggles win over the
 * server's done map, because they are the member's newest intent. Returns
 * null when the server could not be read — the caller keeps the cache and
 * says so honestly instead of pretending it synced.
 */
export async function fetchStudyTimetable(userId: string): Promise<StudyHubCache | null> {
  const cache = readStudyHubCache(userId);
  const { data, error } = await supabase.rpc('study_timetable_get');
  if (error) return null;
  const payload = (Array.isArray(data) ? data[0] : data) as any;
  const done: Record<string, boolean> = {};
  for (const row of Array.isArray(payload?.done) ? payload.done : []) {
    if (row?.item_id) done[String(row.item_id)] = row.done === true;
  }
  for (const queued of cache.queue) done[queued.itemId] = queued.done;
  const next: StudyHubCache = {
    ...cache,
    timetable: recordFromRow(payload?.timetable) ?? cache.timetable,
    done,
  };
  writeStudyHubCache(userId, next);
  return next;
}

export async function saveStudyTimetable(
  userId: string,
  plan: StudyPlan,
): Promise<{ cache: StudyHubCache; synced: boolean }> {
  const cache = readStudyHubCache(userId);
  const record: StudyTimetableRecord = {
    minutesPerDay: plan.minutesPerDay,
    examDate: plan.examDate,
    startDate: plan.startDate,
    plan,
    updatedAt: new Date().toISOString(),
  };
  const next = { ...cache, timetable: record };
  writeStudyHubCache(userId, next);
  const { error } = await supabase.rpc('study_timetable_save', {
    p_minutes_per_day: plan.minutesPerDay,
    p_exam_date: plan.examDate,
    p_start_date: plan.startDate,
    p_plan: plan,
  });
  return { cache: next, synced: !error };
}

/**
 * Mark one item done/undone. Applies locally at once; when offline (or the
 * RPC fails) the toggle is queued and flushed on reconnect — never lost,
 * never silently claimed as synced.
 */
export async function setStudyItemDone(
  userId: string,
  itemId: string,
  done: boolean,
): Promise<{ cache: StudyHubCache; synced: boolean }> {
  const cache = readStudyHubCache(userId);
  const queue = [...cache.queue.filter((entry) => entry.itemId !== itemId), { itemId, done }];
  const next: StudyHubCache = { ...cache, done: { ...cache.done, [itemId]: done }, queue };
  writeStudyHubCache(userId, next);
  const synced = await flushStudyDoneQueue(userId);
  return { cache: readStudyHubCache(userId), synced };
}

/** Push every queued toggle; returns true only when the queue is empty. */
export async function flushStudyDoneQueue(userId: string): Promise<boolean> {
  let cache = readStudyHubCache(userId);
  if (!cache.queue.length) return true;
  if (typeof navigator !== 'undefined' && navigator.onLine === false) return false;
  for (const entry of [...cache.queue]) {
    const { error } = await supabase.rpc('study_timetable_set_done', {
      p_item_id: entry.itemId,
      p_done: entry.done,
    });
    if (error) return false;
    cache = readStudyHubCache(userId);
    // Drop only the exact toggle we just confirmed; a newer toggle for the
    // same item queued meanwhile stays for the next flush.
    const queue = cache.queue.filter(
      (queued) => !(queued.itemId === entry.itemId && queued.done === entry.done),
    );
    cache = { ...cache, queue };
    writeStudyHubCache(userId, cache);
  }
  return readStudyHubCache(userId).queue.length === 0;
}

export function cacheCosmoOrder(userId: string, hash: string, order: string[]): StudyHubCache {
  const cache = readStudyHubCache(userId);
  const next = { ...cache, cosmoOrder: { hash, order } };
  writeStudyHubCache(userId, next);
  return next;
}
