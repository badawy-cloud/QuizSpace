import { readdirSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

// The live project is the schema source of truth and migrations are applied by hand
// (supabase/MIGRATION_GUIDE.md), so this contract is checked against the SQL files: a
// notification insert may only name columns some migration creates, and the repair for a
// live project that is missing one has to exist as a file someone can run.
const migrationsDir = new URL('../../supabase/migrations/', import.meta.url);
const files = readdirSync(migrationsDir).filter((name) => name.endsWith('.sql')).sort();
const sqlByFile = new Map(files.map((name) => [name, readFileSync(new URL(name, migrationsDir), 'utf8')]));
const allSql = files.map((name) => sqlByFile.get(name) ?? '').join('\n');

const notificationsColumns = (): Set<string> => {
  const columns = new Set<string>();
  const createTable = allSql.match(/CREATE TABLE IF NOT EXISTS (?:public\.)?notifications\s*\(([\s\S]*?)\n\);/);
  if (createTable) {
    for (const line of createTable[1].split('\n')) {
      const name = line.trim().match(/^([a-z_][a-z0-9_]*)\s+(TEXT|BOOLEAN|TIMESTAMPTZ|UUID|INT|INTEGER|JSONB)/i);
      if (name) columns.add(name[1].toLowerCase());
    }
  }
  for (const match of allSql.matchAll(/ALTER TABLE (?:IF EXISTS )?(?:public\.)?notifications ADD COLUMN IF NOT EXISTS ([a-z_][a-z0-9_]*)/gi)) {
    columns.add(match[1].toLowerCase());
  }
  return columns;
};

// The definition that will exist after every migration has run, i.e. the last file that
// (re)creates the function.
const latestFunctionDefinition = (): string => {
  for (const name of [...files].reverse()) {
    const sql = sqlByFile.get(name) ?? '';
    const start = sql.lastIndexOf('CREATE OR REPLACE FUNCTION public.notify_followers_about_quiz');
    if (start !== -1) return sql.slice(start);
  }
  return '';
};

const insertColumns = (definition: string): string[] => {
  const match = definition.match(/INSERT INTO public\.notifications\s*\(([^)]*)\)/);
  if (!match) return [];
  return match[1].split(',').map((column) => column.trim().toLowerCase()).filter(Boolean);
};

describe('publishing a quiz notifies its followers', () => {
  it('only writes notification columns that a migration creates', () => {
    const definition = latestFunctionDefinition();
    expect(definition).not.toBe('');
    const columns = notificationsColumns();
    const missing = insertColumns(definition).filter((column) => !columns.has(column));
    expect(missing).toEqual([]);
  });

  it('ships the repair that adds the resource columns to a live project', () => {
    const repairFiles = files
      .filter((name) => !name.includes('consolidated_baseline'))
      .filter((name) => {
        const sql = sqlByFile.get(name) ?? '';
        return /ADD COLUMN IF NOT EXISTS resource_type/i.test(sql) && /ADD COLUMN IF NOT EXISTS resource_id/i.test(sql);
      });
    expect(repairFiles.length).toBeGreaterThan(0);
  });

  it('calls the RPC with the arguments the function declares', () => {
    const definition = latestFunctionDefinition();
    expect(definition).toContain('p_quiz_id text');
    expect(definition).toContain('p_quiz_title text');
    const client = readFileSync(new URL('./db.ts', import.meta.url), 'utf8');
    expect(client).toContain("supabase.rpc('notify_followers_about_quiz'");
    expect(client).toContain('p_quiz_id: quizId,');
    expect(client).toContain('p_quiz_title: quizTitle,');
  });
});
