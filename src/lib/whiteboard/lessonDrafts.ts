import { layoutLesson } from './layout';
import { validateLesson, type LessonStep, type ValidationResult, type WhiteboardLesson } from './lessonSchema';

const BASE_KEY = 'quizspace.whiteboard.lessons.v1';
const MAX_SAVED = 50;
const MAX_TOMBSTONES = 100;

// Lessons are cached per account so two accounts sharing a device never see each other's
// library. Guests (signed out) keep using the legacy base key.
let activeAccountId: string | null = null;

function lessonsKey(): string {
  return activeAccountId ? `${BASE_KEY}.u-${activeAccountId}` : BASE_KEY;
}

function tombstonesKey(): string {
  return `${lessonsKey()}.deleted`;
}

/** Point the local cache at an account (null = guest/device). Migrates legacy device lessons once. */
export function setLessonLibraryAccount(accountId: string | null, storage: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'> = localStorage): void {
  const trimmed = accountId && accountId.trim() ? accountId.trim() : null;
  if (trimmed === activeAccountId) return;
  activeAccountId = trimmed;
  if (!trimmed) return;
  try {
    const legacy = storage.getItem(BASE_KEY);
    const accountKey = lessonsKey();
    if (legacy && !storage.getItem(accountKey)) {
      // Device-saved lessons predate accounts on this device: hand them to the first account that
      // claims this device, then clear the shared key so no second account inherits them.
      storage.setItem(accountKey, legacy);
      storage.removeItem(BASE_KEY);
    }
  } catch { /* storage unavailable */ }
}

export function loadTombstones(storage: Pick<Storage, 'getItem'> = localStorage): string[] {
  try {
    const parsed = JSON.parse(storage.getItem(tombstonesKey()) || '[]');
    return Array.isArray(parsed) ? parsed.filter((x): x is string => typeof x === 'string') : [];
  } catch {
    return [];
  }
}

function recordTombstone(id: string, storage: Pick<Storage, 'getItem' | 'setItem'>): void {
  const next = [id, ...loadTombstones(storage).filter(x => x !== id)].slice(0, MAX_TOMBSTONES);
  try { storage.setItem(tombstonesKey(), JSON.stringify(next)); } catch { /* ignore */ }
}

/** AI output is always forced to an unreviewed draft before validation, whatever the model claims. */
export function validateAiLesson(raw: unknown, model?: string, opts?: { generated?: boolean }): ValidationResult {
  const obj = typeof raw === 'object' && raw !== null && !Array.isArray(raw) ? (raw as Record<string, unknown>) : {};
  // Every draft gets a fresh id: the player keys on it, and two drafts with the model's canned id would show a stale board.
  const wrap = (o: Record<string, unknown>) => ({
    ...o,
    id: `ai-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`,
    metadata: { source: 'ai', status: 'draft', createdAt: new Date().toISOString(), model },
  });
  let checked = validateLesson(wrap(obj));
  // One malformed step (missing narration or nodes) should not throw away a 3-minute generation: keep the good steps when at least 3 survive.
  if (!checked.ok && Array.isArray(obj.steps) && obj.steps.length >= 4) {
    const good = obj.steps.filter(st => validateLesson(wrap({ ...obj, steps: [st] })).ok);
    if (good.length >= 3 && good.length < obj.steps.length) {
      const pruned = validateLesson(wrap({ ...obj, steps: good }));
      if (pruned.ok) checked = { ...pruned, warnings: [...pruned.warnings, `${obj.steps.length - good.length} malformed step(s) removed.`] };
    }
  }
  if (!checked.ok || !checked.lesson) return checked;
  // A body step is a heading plus an explanation. Exactly one line under the heading is a caption, not
  // a lesson, so a generated lesson that does it is rejected. Steps with no body line at all are left
  // to the layout rules: that shape is a diagram or a fixture, not a thin explanation.
  if (checked.lesson.steps.length >= 3) {
    const thin = checked.lesson.steps
      .map((st, i) => {
        const texts = st.nodes.filter(n => n.type === 'text' && n.text && /[\p{L}]{2,}/u.test(n.text));
        const heading = texts.filter(n => n.align === 'center').sort((a, b) => a.y - b.y)[0];
        if (!heading) return 0;
        return texts.length - 1 === 1 ? i + 1 : 0;
      })
      .filter(n => n > 0);
    if (thin.length > 0) {
      return { ok: false, errors: thin.map(n => `step ${n}: a body step needs at least two lines of explanation.`), warnings: checked.warnings };
    }
  }
  // Layout: repair what can be repaired, reject lessons that would still overlap or clip.
  const layout = layoutLesson(checked.lesson, { generated: Boolean(opts?.generated) });
  // Why a step lost its drawing, left where a person can read it when a frame looks wrong: the
  // layout's own repair list, instead of a drawing going quietly missing.
  if (opts?.generated && typeof window !== 'undefined') {
    const w = window as unknown as { __layoutFixes?: { fixes: string[]; problems: string[]; tableRepairs?: string[] } };
    // Every pass rewrites the log, so the table repairs noted between passes are carried over instead
    // of being wiped by the next validation.
    const tableRepairs = w.__layoutFixes?.tableRepairs;
    w.__layoutFixes = { fixes: layout.fixes, problems: layout.problems, ...(tableRepairs && tableRepairs.length ? { tableRepairs } : {}) };
  }
  if (layout.problems.length > 0) {
    return { ok: false, errors: layout.problems, warnings: [...checked.warnings, ...layout.fixes] };
  }
  return { ok: true, lesson: layout.lesson, errors: [], warnings: [...checked.warnings, ...layout.fixes] };
}

/**
 * Layout is a renderer decision, not content. A saved lesson carries the coordinates it was laid out
 * with, so a lesson saved before a layout fix would keep showing the old, broken arrangement forever.
 * Re-run the current rules every time a lesson is read; the stored payload is never rewritten, so old
 * lessons keep loading and there is only ever one generation of layout on screen.
 */
export function relayoutStoredLesson(lesson: WhiteboardLesson): WhiteboardLesson {
  // A lesson saved before layout was computed on read has no `raw`: its numbers are its fitted output
  // already. Re-fitting them is what inflated the type, so it is placed at the sizes it was saved with.
  // It is deliberately not stamped, so it keeps taking this path instead of switching to a fresh fit.
  const legacy = lesson.layoutMode === 'legacy' || !lesson.steps.some(s => s.nodes.some(n => n.raw));
  // Restore what the writer said before laying out again: layout must never run on its own output.
  const content: WhiteboardLesson = {
    ...lesson,
    steps: lesson.steps.map(s => ({
      ...s,
      nodes: s.nodes.map(n => (n.raw
        ? { ...n, x: n.raw.x, y: n.raw.y, w: n.raw.w, h: n.raw.h, x2: n.raw.x2, y2: n.raw.y2, fontSize: n.raw.fontSize }
        : n)),
    })),
  };
  try {
    const out = legacy
      ? layoutLesson(content, { placeOnly: true })
      : layoutLesson(content);
    if (out.problems.length) {
      // Loud on purpose: a silent fallback looks like the fix simply did not apply.
      console.warn('[whiteboard] saved lesson could not be placed by the current rules, showing it as saved', lesson.id, out.problems.slice(0, 4));
      return lesson;
    }
    return legacy ? { ...out.lesson, layoutMode: 'legacy' as const } : out.lesson;
  } catch (err) {
    console.warn('[whiteboard] re-layout threw, showing the lesson as saved', lesson.id, err);
    return lesson;
  }
}

export function loadSavedLessons(storage: Pick<Storage, 'getItem'> = localStorage): WhiteboardLesson[] {
  try {
    const parsed = JSON.parse(storage.getItem(lessonsKey()) || '[]');
    if (!Array.isArray(parsed)) return [];
    return parsed.map(validateLesson).filter(r => r.ok && r.lesson).map(r => relayoutStoredLesson(r.lesson!));
  } catch {
    return [];
  }
}

/** Saves a lesson to the active account's cache, marked as reviewed by the person who confirmed it. */
export function saveReviewedLesson(lesson: WhiteboardLesson, storage: Pick<Storage, 'getItem' | 'setItem'> = localStorage): WhiteboardLesson[] {
  const reviewed: WhiteboardLesson = { ...lesson, metadata: { ...lesson.metadata, status: 'reviewed' } };
  const next = [reviewed, ...loadSavedLessons(storage).filter(l => l.id !== lesson.id)].slice(0, MAX_SAVED);
  storage.setItem(lessonsKey(), JSON.stringify(next));
  return next;
}

/** Removes a lesson from the cache and leaves a tombstone so server sync never resurrects it. */
export function removeSavedLesson(id: string, storage: Pick<Storage, 'getItem' | 'setItem'> = localStorage): WhiteboardLesson[] {
  recordTombstone(id, storage);
  const next = loadSavedLessons(storage).filter(l => l.id !== id);
  storage.setItem(lessonsKey(), JSON.stringify(next));
  return next;
}

/** Merges server-downloaded lessons into the cache (newest first) and returns the merged list. */
export function mergeDownloadedLessons(downloaded: WhiteboardLesson[], storage: Pick<Storage, 'getItem' | 'setItem'> = localStorage): WhiteboardLesson[] {
  if (downloaded.length === 0) return loadSavedLessons(storage);
  const tombstones = new Set(loadTombstones(storage));
  const byId = new Map<string, WhiteboardLesson>();
  for (const l of [...downloaded, ...loadSavedLessons(storage)]) {
    if (!byId.has(l.id) && !tombstones.has(l.id)) byId.set(l.id, l);
  }
  const next = [...byId.values()]
    .sort((a, b) => (b.metadata.createdAt || '').localeCompare(a.metadata.createdAt || ''))
    .slice(0, MAX_SAVED);
  storage.setItem(lessonsKey(), JSON.stringify(next));
  return next;
}

/** Local lessons the server does not have yet (candidates to upload), tombstones excluded. */
export function localOnlyLessons(serverIds: Set<string>, storage: Pick<Storage, 'getItem'> = localStorage): WhiteboardLesson[] {
  const tombstones = new Set(loadTombstones(storage));
  return loadSavedLessons(storage).filter(l => !serverIds.has(l.id) && !tombstones.has(l.id));
}

/**
 * Validates an AI answer to a learner question and returns the step to insert after `afterIndex`.
 * The step is a branch that keeps the current board and draws in the free space; the same strict
 * validator and layout checker as full lessons apply, with the existing drawing treated as fixed.
 */
export function validateBranchStep(raw: unknown, lesson: WhiteboardLesson, afterIndex: number): { ok: boolean; step?: LessonStep; errors: string[]; warnings: string[] } {
  const obj = typeof raw === 'object' && raw !== null && !Array.isArray(raw) ? (raw as Record<string, unknown>) : {};
  const used = new Set(lesson.steps.map(s => s.id));
  let id = typeof obj.id === 'string' && obj.id ? obj.id.slice(0, 40) : 'q';
  id = `q-${id}`;
  for (let n = 2; used.has(id); n++) id = `q-${n}-${Date.now().toString(36)}`;
  const candidate = { ...obj, id, continues: true, branch: true };
  // Check the new step on top of the board it continues from: the previous step chain is carried in front of it.
  const chain: LessonStep[] = [];
  for (let i = afterIndex; i >= 0; i--) { chain.unshift(lesson.steps[i]); if (!lesson.steps[i].continues) break; }
  const probeWith = (cand: Record<string, unknown>) => {
    const probe = validateLesson({
      schema_version: 1, id: 'probe', title: lesson.title, lang: lesson.lang,
      steps: [...chain, cand], metadata: { source: 'ai', status: 'draft' },
    });
    if (!probe.ok || !probe.lesson) return { errors: probe.errors, warnings: probe.warnings, laid: null };
    return { errors: [] as string[], warnings: probe.warnings, laid: layoutLesson(probe.lesson) };
  };
  const accepted = (laid: ReturnType<typeof layoutLesson>) => {
    // Only problems in the new step matter; the earlier steps were already accepted.
    const last = laid.lesson.steps.length;
    const mine = laid.problems.filter(p => p.startsWith(`step ${last},`));
    if (mine.length > 0) return { ok: false as const, errors: mine, warnings: laid.fixes };
    return { ok: true as const, step: laid.lesson.steps[last - 1], errors: [] as string[], warnings: laid.fixes.filter(f => f.startsWith(`step ${last},`)) };
  };
  const first = probeWith(candidate);
  if (!first.laid) return { ok: false, errors: first.errors, warnings: first.warnings };
  const continued = accepted(first.laid);
  if (continued.ok) return continued;
  // A full board leaves no room for the answer: retry it as a fresh board instead of failing the question.
  const fresh = probeWith({ ...candidate, continues: false });
  if (fresh.laid) {
    const cleared = accepted(fresh.laid);
    if (cleared.ok) return { ...cleared, warnings: [...cleared.warnings, 'answer starts on a fresh board'] };
  }
  return { ok: false, errors: continued.errors, warnings: continued.warnings };
}
