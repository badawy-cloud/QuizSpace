import { readdirSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const read = (relative: string) => {
  try {
    return readFileSync(new URL(relative, import.meta.url), 'utf8');
  } catch {
    return '';
  }
};

const migrationsDir = new URL('../../supabase/migrations/', import.meta.url);
const migrationFiles = readdirSync(migrationsDir).filter((name) => name.endsWith('.sql')).sort();
const migrations = migrationFiles.map((name) => readFileSync(new URL(name, migrationsDir), 'utf8'));

const center = read('../components/NotificationCenter.tsx');
const db = read('./db.ts');
const updatePrompt = read('../components/ServiceWorkerUpdatePrompt.tsx');

// The definition of a function that will exist after every migration has run.
const latestFunction = (name: string): string => {
  for (let i = migrations.length - 1; i >= 0; i -= 1) {
    const sql = migrations[i];
    const start = sql.lastIndexOf(`CREATE OR REPLACE FUNCTION ${name}(`);
    if (start !== -1) return sql.slice(start);
  }
  return '';
};

describe('a deleted quiz leaves no dead notification behind', () => {
  it('clears the notifications that point at the quiz inside the delete function', () => {
    // Clients cannot do this themselves: notifications has no DELETE policy.
    const body = latestFunction('delete_owned_quiz');
    expect(body).not.toBe('');
    expect(body).toContain('DELETE FROM public.notifications');
    expect(body).toContain("resource_type = 'quiz'");
    expect(body).toContain('resource_id = p_quiz_id');
  });
});

describe('tapping a notification whose quiz is gone', () => {
  it('resolves the target before opening it', () => {
    expect(center).toContain("resource_type === 'quiz'");
    expect(center).toContain('await quizStillExists(targetQuizId)');
    expect(db).toContain('export async function quizStillExists');
  });

  it('says the quiz is gone and drops the row instead of dead-ending', () => {
    expect(center).toContain('await dismissNotification(item)');
    expect(center).toContain('لم يعد موجوداً');
  });
});

describe('the update notice does not sit on top of unsaved work', () => {
  it('is a banner rather than a full-screen modal', () => {
    expect(updatePrompt).not.toContain('aria-modal="true"');
    expect(updatePrompt).not.toContain('fixed inset-0 z-[200]');
    expect(updatePrompt).toContain('لاحقاً');
    expect(updatePrompt).toContain('تحديث الآن');
  });
});

describe('dropping a notification survives the next load', () => {
  it('deletes the row through the RPC instead of only flagging it read', () => {
    // The row came back on reload when dismiss only set is_read.
    expect(latestFunction('public.dismiss_own_notification')).not.toBe('');
    expect(latestFunction('public.dismiss_own_notification')).toContain('DELETE FROM public.notifications');
    expect(center).toContain("supabase.rpc('dismiss_own_notification', { p_id: item.id })");
  });
});

describe('a tap that is not a swipe reaches the row', () => {
  const swipeRow = read('../components/SwipeRow.jsx');

  it('does not capture the pointer on pointerdown, which swallowed every tap', () => {
    const down = swipeRow.slice(swipeRow.indexOf('const down = e =>'), swipeRow.indexOf('const move = e =>'));
    expect(down).not.toContain('setPointerCapture');
  });

  it('captures only once the gesture is recognised as a swipe', () => {
    const move = swipeRow.slice(swipeRow.indexOf('const move = e =>'), swipeRow.indexOf('const up = e =>'));
    expect(move).toContain('setPointerCapture');
    expect(move).toContain('clickBlocked.current = true');
  });

  it('still swallows the click after a swipe, and for a tap that only closes the row', () => {
    expect(swipeRow).toContain('onClickCapture');
    expect(swipeRow).toContain('clickBlocked.current = open');
  });
});
