import { supabase } from './supabaseClient';
import { awardGameStars, getGameProgress } from './db';
import { clearSecretWordStage, fetchSecretWordProgress } from './secretWordProgress';

/**
 * A member's own work, written out as plain JSON they can open, read and keep.
 *
 * The snapshot is built from the same rows the app already shows, so what comes
 * back is what was there: every quiz they wrote with its questions and options,
 * every attempt they made, their saved quizzes, their place in the games and the
 * basics of their profile. Nothing here needs a server of ours: the file is
 * written to their Drive with their token, and read back the same way.
 *
 * Restoring is additive and by original id. It never deletes, and a quiz that is
 * already in the account is skipped rather than duplicated. What the browser may
 * not write (attempt history, coin and XP balances - those belong to the server's
 * own accounting) is kept in the snapshot and reported, not silently dropped.
 */

export const BACKUP_FORMAT = 'quiz-space-backup';
export const BACKUP_VERSION = 1;

/** The two ladders the games hub keeps. Both read back through my_game_progress. */
export const ARCADE_GAMES = ['secret_word', 'cosmic_match'] as const;

export interface BackupQuiz {
  id: string;
  title: string;
  description: string | null;
  category: string | null;
  tags: string[];
  timeLimit: number;
  distributionRouting: string;
  classroomId: string | null;
  essayGradingMode: string | null;
  createdAt: string | null;
  questions: unknown[];
}

export interface BackupAttempt {
  id: string;
  quizId: string;
  quizTitle: string | null;
  score: number | null;
  totalQuestions: number | null;
  rating: number | null;
  feedback: string | null;
  createdAt: string | null;
  attemptNumber: number | null;
  isBest: boolean | null;
}

export interface BackupLadderStage {
  stage: number;
  stars: number;
  clearedAt: string | null;
}

export interface BackupArcade {
  game: string;
  clearedLevels: number;
  stars: number;
}

export interface BackupSnapshot {
  format: string;
  version: number;
  createdAt: string;
  app: { name: string; url: string };
  account: { uid: string; email: string | null; name: string | null; customId: string | null };
  profile: Record<string, unknown> | null;
  quizzes: BackupQuiz[];
  attempts: BackupAttempt[];
  bookmarks: Array<{ quizId: string; createdAt: string | null }>;
  game: {
    balances: Record<string, number> | null;
    secretWord: { cleared: BackupLadderStage[]; highestCleared: number; totalStars: number } | null;
    arcade: BackupArcade[];
    badges: Array<{ badgeId: string; earnedAt: string | null }>;
  };
}

export interface SnapshotSummary {
  quizzes: number;
  questions: number;
  attempts: number;
  bookmarks: number;
  clearedStages: number;
}

export type ParseFailure = 'not_json' | 'not_a_backup' | 'newer_version';

/**
 * `ok` decides; the other two are only meaningful on their own side. Kept as
 * optional fields rather than a discriminated union because this project builds
 * without strictNullChecks, where a union narrows unreliably.
 */
export interface ParseResult {
  ok: boolean;
  snapshot?: BackupSnapshot;
  reason?: ParseFailure;
}

export interface RestoreContext {
  ownedQuizIds: Set<string>;
  otherQuizIds: Set<string>;
  bookmarkedQuizIds: Set<string>;
  secretWordHighest: number;
  arcadeHighest: Record<string, number>;
  profileName: string | null;
}

export interface RestorePlan {
  quizzesToAdd: BackupQuiz[];
  quizzesAlreadyThere: string[];
  quizzesNotMine: string[];
  bookmarksToAdd: string[];
  secretWordStages: number[];
  arcadeLevels: Array<{ game: string; level: number }>;
  attemptsKept: number;
  profileNameChange: string | null;
}

export interface RestoreResult {
  quizzesAdded: number;
  quizzesSkipped: number;
  bookmarksAdded: number;
  stagesRestored: number;
  levelsRestored: number;
  profileRestored: boolean;
  failures: string[];
}

function num(value: unknown, fallback = 0): number {
  const n = Number(value);
  return Number.isFinite(n) ? n : fallback;
}

function str(value: unknown): string | null {
  return typeof value === 'string' && value.length > 0 ? value : null;
}

/** quiz-space-backup-2026-12-13-1405.json: sorts by name, and the date is readable in Drive. */
export function snapshotFileName(at: Date): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `quiz-space-backup-${at.getFullYear()}-${pad(at.getMonth() + 1)}-${pad(at.getDate())}-${pad(at.getHours())}${pad(at.getMinutes())}.json`;
}

export function summarizeSnapshot(snapshot: BackupSnapshot): SnapshotSummary {
  const quizzes = Array.isArray(snapshot.quizzes) ? snapshot.quizzes : [];
  return {
    quizzes: quizzes.length,
    questions: quizzes.reduce((total, quiz) => total + (Array.isArray(quiz.questions) ? quiz.questions.length : 0), 0),
    attempts: Array.isArray(snapshot.attempts) ? snapshot.attempts.length : 0,
    bookmarks: Array.isArray(snapshot.bookmarks) ? snapshot.bookmarks.length : 0,
    clearedStages: snapshot.game?.secretWord?.cleared?.length ?? 0,
  };
}

/** A short line for the Drive file list, so the member can tell two copies apart in Drive itself. */
export function snapshotDescription(snapshot: BackupSnapshot): string {
  const summary = summarizeSnapshot(snapshot);
  return [
    'Quiz Space backup',
    `${summary.quizzes} quizzes`,
    `${summary.questions} questions`,
    `${summary.attempts} attempts`,
    snapshot.createdAt,
  ].join(' - ');
}

export function parseSnapshot(text: string): ParseResult {
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    return { ok: false, reason: 'not_json' };
  }
  if (!body || typeof body !== 'object') return { ok: false, reason: 'not_a_backup' };
  const row = body as Record<string, unknown>;
  if (row.format !== BACKUP_FORMAT || typeof row.version !== 'number') return { ok: false, reason: 'not_a_backup' };
  if (row.version > BACKUP_VERSION) return { ok: false, reason: 'newer_version' };
  if (!Array.isArray(row.quizzes)) return { ok: false, reason: 'not_a_backup' };
  return { ok: true, snapshot: body as BackupSnapshot };
}

/** Everything that belongs to the member, read from their own rows. */
export async function buildSnapshot(uid: string, email: string | null, fallbackName: string | null): Promise<BackupSnapshot> {
  const [profileRead, quizRead, attemptRead, bookmarkRead, balanceRead, badgeRead] = await Promise.all([
    supabase
      .from('users')
      .select('uid,name,email,custom_id,bio,photo_url,cover_url,gender,birthdate,location,phone,xp,level,active_frame_id,active_quiz_frame_id,name_color,badge_tier,badge_symbol,badge_color,created_at')
      .eq('uid', uid)
      .maybeSingle(),
    supabase
      .from('quizzes')
      .select('id,title,description,category,tags,time_limit,distribution_routing,classroom_id,essay_grading_mode,created_at')
      .eq('creator_id', uid)
      .order('created_at', { ascending: true }),
    supabase
      .from('completions')
      .select('id,quiz_id,quiz_title,score,total_questions,rating,feedback,created_at,attempt_number,is_best')
      .eq('taker_id', uid)
      .order('created_at', { ascending: true }),
    supabase.from('bookmarks').select('quiz_id,created_at').eq('user_id', uid),
    supabase
      .from('user_reward_balances')
      .select('points,coins,stars,level,daily_streak')
      .eq('user_id', uid)
      .maybeSingle(),
    supabase.from('user_reward_badges').select('badge_id,earned_at').eq('user_id', uid),
  ]);

  const profileRow = (profileRead.data || null) as Record<string, unknown> | null;

  // The questions column is not readable directly (answers cutover):
  // each of the member's own quizzes comes back through the
  // owner-checked RPC, key included, in small batches.
  const ownQuizRows = (quizRead.data || []) as Array<Record<string, unknown>>;
  const questionsByQuizId = new Map<string, unknown[]>();
  for (let start = 0; start < ownQuizRows.length; start += 8) {
    await Promise.all(ownQuizRows.slice(start, start + 8).map(async (row) => {
      const quizId = String(row.id);
      const { data, error } = await supabase.rpc('get_owned_quiz_with_answers', {
        p_quiz_id: quizId,
      });
      const payload = (Array.isArray(data) ? data[0] : data) as Record<string, unknown> | null;
      if (!error && payload && Array.isArray(payload.questions)) {
        questionsByQuizId.set(quizId, payload.questions as unknown[]);
      }
    }));
  }

  const quizzes: BackupQuiz[] = ownQuizRows.map((row: Record<string, unknown>) => ({
    id: String(row.id),
    title: String(row.title ?? ''),
    description: str(row.description),
    category: str(row.category),
    tags: Array.isArray(row.tags) ? (row.tags as string[]) : [],
    timeLimit: num(row.time_limit),
    distributionRouting: str(row.distribution_routing) || 'public',
    classroomId: str(row.classroom_id),
    essayGradingMode: str(row.essay_grading_mode),
    createdAt: str(row.created_at),
    questions: questionsByQuizId.get(String(row.id)) || [],
  }));

  const attempts: BackupAttempt[] = (attemptRead.data || []).map((row: Record<string, unknown>) => ({
    id: String(row.id),
    quizId: String(row.quiz_id ?? ''),
    quizTitle: str(row.quiz_title),
    score: row.score === null || row.score === undefined ? null : num(row.score),
    totalQuestions: row.total_questions === null || row.total_questions === undefined ? null : num(row.total_questions),
    rating: row.rating === null || row.rating === undefined ? null : num(row.rating),
    feedback: str(row.feedback),
    createdAt: str(row.created_at),
    attemptNumber: row.attempt_number === null || row.attempt_number === undefined ? null : num(row.attempt_number),
    isBest: typeof row.is_best === 'boolean' ? row.is_best : null,
  }));

  const secretWordProgress = await fetchSecretWordProgress();
  const arcade: BackupArcade[] = [];
  for (const game of ARCADE_GAMES) {
    const progress = await getGameProgress(game);
    if (progress) arcade.push({ game, clearedLevels: progress.clearedLevels, stars: progress.stars });
  }

  return {
    format: BACKUP_FORMAT,
    version: BACKUP_VERSION,
    createdAt: new Date().toISOString(),
    app: { name: 'Quiz Space', url: 'https://www.quiz-space.live' },
    account: {
      uid,
      email,
      name: str(profileRow?.name) || fallbackName,
      customId: str(profileRow?.custom_id),
    },
    profile: profileRow
      ? {
          name: profileRow.name ?? null,
          bio: profileRow.bio ?? null,
          photo_url: profileRow.photo_url ?? null,
          cover_url: profileRow.cover_url ?? null,
          gender: profileRow.gender ?? null,
          birthdate: profileRow.birthdate ?? null,
          location: profileRow.location ?? null,
          name_color: profileRow.name_color ?? null,
          badge_tier: profileRow.badge_tier ?? null,
          badge_symbol: profileRow.badge_symbol ?? null,
          badge_color: profileRow.badge_color ?? null,
          active_frame_id: profileRow.active_frame_id ?? null,
          active_quiz_frame_id: profileRow.active_quiz_frame_id ?? null,
        }
      : null,
    quizzes,
    attempts,
    bookmarks: (bookmarkRead.data || []).map((row: Record<string, unknown>) => ({
      quizId: String(row.quiz_id ?? ''),
      createdAt: str(row.created_at),
    })),
    game: {
      balances: balanceRead.data
        ? {
            points: num((balanceRead.data as Record<string, unknown>).points),
            coins: num((balanceRead.data as Record<string, unknown>).coins),
            stars: num((balanceRead.data as Record<string, unknown>).stars),
            level: num((balanceRead.data as Record<string, unknown>).level),
            dailyStreak: num((balanceRead.data as Record<string, unknown>).daily_streak),
          }
        : null,
      secretWord: secretWordProgress
        ? {
            cleared: secretWordProgress.cleared.map((entry) => ({
              stage: entry.stage,
              stars: entry.stars,
              clearedAt: entry.clearedAt,
            })),
            highestCleared: secretWordProgress.highestCleared,
            totalStars: secretWordProgress.totalStars,
          }
        : null,
      arcade,
      badges: (badgeRead.data || []).map((row: Record<string, unknown>) => ({
        badgeId: String(row.badge_id ?? ''),
        earnedAt: str(row.earned_at),
      })),
    },
  };
}

/** What the account holds right now, which is what the restore plan is measured against. */
export async function readRestoreContext(uid: string, candidateQuizIds: string[]): Promise<RestoreContext> {
  const ids = candidateQuizIds.filter((id) => typeof id === 'string' && id.length > 0).slice(0, 500);
  const [quizRows, bookmarks, profileRow, secretWord] = await Promise.all([
    ids.length > 0
      ? supabase.from('quizzes').select('id,creator_id').in('id', ids)
      : Promise.resolve({ data: [] as Array<{ id: string; creator_id: string }> }),
    supabase.from('bookmarks').select('quiz_id').eq('user_id', uid),
    supabase.from('users').select('name').eq('uid', uid).maybeSingle(),
    fetchSecretWordProgress(),
  ]);

  // A quiz id in the snapshot that already exists is either still the member's
  // (skip it) or belongs to another account (leave it alone). Either way it is
  // not inserted a second time.
  const ownedQuizIds = new Set<string>();
  const otherQuizIds = new Set<string>();
  for (const row of (quizRows.data || []) as Array<{ id: string; creator_id: string }>) {
    if (String(row.creator_id) === uid) ownedQuizIds.add(String(row.id));
    else otherQuizIds.add(String(row.id));
  }

  const arcadeHighest: Record<string, number> = {};
  for (const game of ARCADE_GAMES) {
    const progress = await getGameProgress(game);
    arcadeHighest[game] = progress?.clearedLevels ?? 0;
  }

  return {
    ownedQuizIds,
    otherQuizIds,
    bookmarkedQuizIds: new Set((bookmarks.data || []).map((row: { quiz_id: string }) => String(row.quiz_id))),
    secretWordHighest: secretWord?.highestCleared ?? 0,
    arcadeHighest,
    profileName: str((profileRow.data as { name?: string } | null)?.name),
  };
}

/**
 * The whole decision of a restore, as data.
 *
 * Separated from the writes so the confirmation screen can say exactly what will
 * happen before anything happens, and so the rule "never duplicate, never delete"
 * is testable without a database.
 */
export function planRestore(snapshot: BackupSnapshot, context: RestoreContext): RestorePlan {
  const quizzesToAdd: BackupQuiz[] = [];
  const quizzesAlreadyThere: string[] = [];
  const quizzesNotMine: string[] = [];

  for (const quiz of snapshot.quizzes || []) {
    if (!quiz?.id) continue;
    if (context.ownedQuizIds.has(quiz.id)) {
      quizzesAlreadyThere.push(quiz.id);
    } else if (context.otherQuizIds.has(quiz.id)) {
      quizzesNotMine.push(quiz.id);
    } else {
      quizzesToAdd.push(quiz);
    }
  }

  const restorableQuizIds = new Set<string>([
    ...quizzesToAdd.map((quiz) => quiz.id),
    ...quizzesAlreadyThere,
  ]);
  const bookmarksToAdd = (snapshot.bookmarks || [])
    .map((entry) => entry.quizId)
    .filter((quizId) => quizId && restorableQuizIds.has(quizId) && !context.bookmarkedQuizIds.has(quizId));

  const snapshotHighest = snapshot.game?.secretWord?.highestCleared ?? 0;
  const secretWordStages: number[] = [];
  for (let stage = context.secretWordHighest + 1; stage <= snapshotHighest; stage += 1) {
    secretWordStages.push(stage);
  }

  const arcadeLevels: Array<{ game: string; level: number }> = [];
  for (const entry of snapshot.game?.arcade || []) {
    const already = context.arcadeHighest[entry.game] ?? 0;
    for (let level = already + 1; level <= entry.clearedLevels; level += 1) {
      arcadeLevels.push({ game: entry.game, level });
    }
  }

  const snapshotName = str(snapshot.profile?.name);
  const profileNameChange =
    snapshotName && snapshotName !== context.profileName ? snapshotName : null;

  return {
    quizzesToAdd,
    quizzesAlreadyThere,
    quizzesNotMine,
    bookmarksToAdd,
    secretWordStages,
    arcadeLevels,
    attemptsKept: (snapshot.attempts || []).length,
    profileNameChange,
  };
}

export interface RestoreOptions {
  /** Off by default: a restore must not rename a member without them asking for it. */
  restoreProfile: boolean;
  creatorName: string;
}

function quizRowFromBackup(quiz: BackupQuiz, uid: string, creatorName: string) {
  return {
    id: quiz.id,
    title: quiz.title,
    description: quiz.description,
    questions: quiz.questions,
    creator_id: uid,
    creator_name: creatorName,
    time_limit: quiz.timeLimit || 0,
    category: quiz.category || 'عام',
    tags: Array.isArray(quiz.tags) ? quiz.tags.slice(0, 6) : [],
    classroom_id: quiz.classroomId,
    // A quiz that lived inside a class comes back inside it: a restore must not
    // turn a class-only quiz into a public one.
    distribution_routing: quiz.classroomId ? 'classroom' : quiz.distributionRouting === 'community' ? 'community' : 'public',
    essay_grading_mode: quiz.essayGradingMode || 'manual',
    created_at: quiz.createdAt || undefined,
  };
}

/** Writes the plan. Additive only: no delete, no update of an existing quiz. */
export async function applyRestore(
  snapshot: BackupSnapshot,
  plan: RestorePlan,
  uid: string,
  options: RestoreOptions,
): Promise<RestoreResult> {
  const result: RestoreResult = {
    quizzesAdded: 0,
    quizzesSkipped: plan.quizzesAlreadyThere.length + plan.quizzesNotMine.length,
    bookmarksAdded: 0,
    stagesRestored: 0,
    levelsRestored: 0,
    profileRestored: false,
    failures: [],
  };

  for (const quiz of plan.quizzesToAdd) {
    const { error } = await supabase.from('quizzes').insert(quizRowFromBackup(quiz, uid, options.creatorName));
    if (error) result.failures.push(`${quiz.title}: ${error.message}`);
    else result.quizzesAdded += 1;
  }

  if (plan.bookmarksToAdd.length > 0) {
    const rows = plan.bookmarksToAdd.map((quizId) => ({ user_id: uid, quiz_id: quizId }));
    const { error } = await supabase.from('bookmarks').insert(rows);
    if (error) result.failures.push(`bookmarks: ${error.message}`);
    else result.bookmarksAdded = rows.length;
  }

  // The ladder comes back through the game's own clear call, stage by stage from
  // the first missing one, because the server only accepts the stage that is open.
  for (const stage of plan.secretWordStages) {
    const outcome = await clearSecretWordStage(stage, 0, 0, 0, { clientEventKey: `restore-${uid.replace(/[^A-Za-z0-9_-]/g, '')}-stage-${stage}` });
    if (outcome.ok) result.stagesRestored += 1;
    else {
      result.failures.push(`stage ${stage}: ${outcome.reason || 'unavailable'}`);
      break;
    }
  }

  for (const entry of plan.arcadeLevels) {
    const paid = await awardGameStars(entry.game, entry.level, 1, {
      clientEventKey: `restore-${uid.replace(/[^A-Za-z0-9_-]/g, '')}-${entry.game}-${entry.level}`,
    });
    if (paid) result.levelsRestored += 1;
    else {
      result.failures.push(`${entry.game} ${entry.level}: unavailable`);
      break;
    }
  }

  if (options.restoreProfile && snapshot.profile) {
    const profile = snapshot.profile;
    const patch: Record<string, unknown> = {};
    for (const key of ['name', 'bio', 'gender', 'birthdate', 'location', 'photo_url', 'cover_url']) {
      if (profile[key] !== undefined && profile[key] !== null) patch[key] = profile[key];
    }
    if (Object.keys(patch).length > 0) {
      const { error } = await supabase.from('users').update(patch).eq('uid', uid);
      if (error) result.failures.push(`profile: ${error.message}`);
      else result.profileRestored = true;
    }
  }

  return result;
}
