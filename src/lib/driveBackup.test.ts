import { describe, expect, it } from 'vitest';
import {
  BACKUP_FORMAT,
  BACKUP_VERSION,
  parseSnapshot,
  planRestore,
  snapshotFileName,
  summarizeSnapshot,
  type BackupSnapshot,
  type RestoreContext,
} from './driveBackup';

// A restore is the one place where a bug costs a member their work, so the rules
// that protect it are tested without a browser or a database: never duplicate a
// quiz, never touch a quiz that belongs to another account, never replay a stage
// the account already has, and never claim to restore something the browser
// cannot write.

function snapshot(overrides: Partial<BackupSnapshot> = {}): BackupSnapshot {
  return {
    format: BACKUP_FORMAT,
    version: BACKUP_VERSION,
    createdAt: '2026-12-13T10:05:00.000Z',
    app: { name: 'Quiz Space', url: 'https://www.quiz-space.live' },
    account: { uid: 'user-1', email: 'member@example.com', name: 'Member', customId: null },
    profile: { name: 'Member', bio: 'hello' },
    quizzes: [
      {
        id: 'quiz-a',
        title: 'A',
        description: null,
        category: 'عام',
        tags: [],
        timeLimit: 0,
        distributionRouting: 'public',
        classroomId: null,
        essayGradingMode: null,
        createdAt: '2026-12-01T00:00:00.000Z',
        questions: [{ id: 'q1', type: 'mcq', text: 't', options: ['a', 'b'], correctIndex: 0 }],
      },
    ],
    attempts: [],
    bookmarks: [],
    game: { balances: null, secretWord: null, arcade: [], badges: [] },
    ...overrides,
  };
}

function context(overrides: Partial<RestoreContext> = {}): RestoreContext {
  return {
    ownedQuizIds: new Set<string>(),
    otherQuizIds: new Set<string>(),
    bookmarkedQuizIds: new Set<string>(),
    secretWordHighest: 0,
    arcadeHighest: {},
    profileName: 'Member',
    ...overrides,
  };
}

describe('snapshot file name', () => {
  it('carries the local date and time so copies sort and read plainly in Drive', () => {
    expect(snapshotFileName(new Date(2026, 11, 13, 14, 5))).toBe('quiz-space-backup-2026-12-13-1405.json');
    expect(snapshotFileName(new Date(2026, 0, 2, 9, 7))).toBe('quiz-space-backup-2026-01-02-0907.json');
  });
});

describe('parseSnapshot', () => {
  it('accepts a file this app wrote', () => {
    const parsed = parseSnapshot(JSON.stringify(snapshot()));
    expect(parsed.ok).toBe(true);
  });

  it('refuses a file that is not one of ours instead of restoring half of it', () => {
    expect(parseSnapshot('not json at all')).toEqual({ ok: false, reason: 'not_json' });
    expect(parseSnapshot(JSON.stringify({ hello: 'world' }))).toEqual({ ok: false, reason: 'not_a_backup' });
  });

  it('refuses a copy written by a newer format rather than guessing its fields', () => {
    const newer = { ...snapshot(), version: BACKUP_VERSION + 1 };
    expect(parseSnapshot(JSON.stringify(newer))).toEqual({ ok: false, reason: 'newer_version' });
  });
});

describe('summarizeSnapshot', () => {
  it('counts what the confirmation screen has to show', () => {
    const summary = summarizeSnapshot(
      snapshot({
        quizzes: [
          { ...snapshot().quizzes[0], questions: [{}, {}, {}] },
          { ...snapshot().quizzes[0], id: 'quiz-b', questions: [{}] },
        ],
        attempts: [{ id: 'c1' } as never],
        bookmarks: [{ quizId: 'quiz-a', createdAt: null }],
        game: { balances: null, secretWord: { cleared: [{ stage: 1, stars: 3, clearedAt: null }], highestCleared: 1, totalStars: 3 }, arcade: [], badges: [] },
      }),
    );
    expect(summary).toEqual({ quizzes: 2, questions: 4, attempts: 1, bookmarks: 1, clearedStages: 1 });
  });
});

describe('planRestore', () => {
  it('adds a quiz the account no longer has', () => {
    const plan = planRestore(snapshot(), context());
    expect(plan.quizzesToAdd.map((quiz) => quiz.id)).toEqual(['quiz-a']);
    expect(plan.quizzesAlreadyThere).toEqual([]);
  });

  it('skips a quiz that is still there instead of creating a second copy of it', () => {
    const plan = planRestore(snapshot(), context({ ownedQuizIds: new Set(['quiz-a']) }));
    expect(plan.quizzesToAdd).toEqual([]);
    expect(plan.quizzesAlreadyThere).toEqual(['quiz-a']);
  });

  it('never touches a quiz id that belongs to another account', () => {
    const plan = planRestore(snapshot(), context({ otherQuizIds: new Set(['quiz-a']) }));
    expect(plan.quizzesToAdd).toEqual([]);
    expect(plan.quizzesNotMine).toEqual(['quiz-a']);
  });

  it('restores only the saved quizzes whose quiz is coming back', () => {
    const withBookmarks = snapshot({
      bookmarks: [
        { quizId: 'quiz-a', createdAt: null },
        { quizId: 'quiz-gone', createdAt: null },
      ],
    });
    const plan = planRestore(withBookmarks, context({ bookmarkedQuizIds: new Set<string>() }));
    expect(plan.bookmarksToAdd).toEqual(['quiz-a']);
  });

  it('replays only the stages the account is missing, in order', () => {
    const withLadder = snapshot({
      game: {
        balances: null,
        secretWord: { cleared: [], highestCleared: 6, totalStars: 14 },
        arcade: [],
        badges: [],
      },
    });
    expect(planRestore(withLadder, context({ secretWordHighest: 0 })).secretWordStages).toEqual([1, 2, 3, 4, 5, 6]);
    expect(planRestore(withLadder, context({ secretWordHighest: 4 })).secretWordStages).toEqual([5, 6]);
    expect(planRestore(withLadder, context({ secretWordHighest: 6 })).secretWordStages).toEqual([]);
  });

  it('replays only the arcade levels the account is missing', () => {
    const withArcade = snapshot({
      game: {
        balances: null,
        secretWord: null,
        arcade: [{ game: 'secret_word', clearedLevels: 3, stars: 9 }],
        badges: [],
      },
    });
    expect(planRestore(withArcade, context()).arcadeLevels).toEqual([
      { game: 'secret_word', level: 1 },
      { game: 'secret_word', level: 2 },
      { game: 'secret_word', level: 3 },
    ]);
    expect(planRestore(withArcade, context({ arcadeHighest: { secret_word: 2 } })).arcadeLevels).toEqual([
      { game: 'secret_word', level: 3 },
    ]);
  });

  it('counts the attempts it keeps in the file but cannot write back', () => {
    const plan = planRestore(snapshot({ attempts: [{ id: 'c1' } as never, { id: 'c2' } as never] }), context());
    expect(plan.attemptsKept).toBe(2);
  });

  it('flags a name change instead of applying it silently', () => {
    expect(planRestore(snapshot(), context({ profileName: 'Someone else' })).profileNameChange).toBe('Member');
    expect(planRestore(snapshot(), context({ profileName: 'Member' })).profileNameChange).toBeNull();
  });
});
