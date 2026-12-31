import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

// Stars pay per completion with no daily cap, so the only thing standing
// between a lost response and a double payout is the client's per-award
// key meeting the ledger's unique (user_id, event_key). These assertions
// pin that shape in the migration that the database actually runs.
const sql = readFileSync(
  new URL('../../supabase/migrations/20261231233000_stars_award_idempotency.sql', import.meta.url),
  'utf8',
);

describe('stars award idempotency migration', () => {
  it('adds an optional client key to every star award, web and app', () => {
    for (const signature of [
      /create or replace function public\.award_game_stars\(\s*p_game text,\s*p_level integer,\s*p_stars integer,\s*p_client_event_key text default null\s*\)/,
      /create or replace function public\.mobile_award_game_stars\(\s*p_user text,\s*p_game text,\s*p_level integer,\s*p_stars integer,\s*p_client_event_key text default null\s*\)/,
      /create or replace function public\.award_secret_word_stars\(\s*p_level integer,\s*p_stars integer,\s*p_client_event_key text default null\s*\)/,
      /create or replace function public\.mobile_award_secret_word_stars\(\s*p_user text,\s*p_level integer,\s*p_stars integer,\s*p_client_event_key text default null\s*\)/,
      /create or replace function public\.secret_word_clear_stage_for\(\s*p_actor_uid text,\s*p_stage integer,\s*p_score integer,\s*p_hints integer,\s*p_wrong integer,\s*p_client_event_key text default null\s*\)/,
      /create or replace function public\.secret_word_clear_stage\(\s*p_stage integer,\s*p_score integer,\s*p_hints integer,\s*p_wrong integer,\s*p_client_event_key text default null\s*\)/,
    ]) {
      expect(sql).toMatch(signature);
    }
  });

  it('dedupes on the ledger unique key and returns the original result', () => {
    expect(sql).toContain("':evt:' || v_client_key");
    expect(sql).toContain('on conflict (user_id, event_key) do nothing');
    expect(sql).toContain("'duplicate', true");
    // The original total rides the ledger row, so a retry reads back the
    // exact result the first send produced.
    expect(sql).toContain("jsonb_build_object('total_stars', v_total)");
    expect(sql).toContain("metadata->>'client_event_key' = v_client_key");
  });

  it('keeps stars uncapped and leaves the one-shot games alone', () => {
    expect(sql).not.toContain('daily_cap');
    expect(sql).not.toMatch(/claim_lucky_wheel|claim_mystery_box|spin_wheel/);
  });

  it('keeps the old grants: browser awards authenticated, mobile service-role only', () => {
    expect(sql).toContain(
      'grant execute on function public.award_game_stars(text, integer, integer, text) to authenticated;',
    );
    expect(sql).toContain(
      'grant execute on function public.mobile_award_game_stars(text, text, integer, integer, text) to service_role;',
    );
    expect(sql).toContain(
      'revoke all on function public.mobile_award_secret_word_stars(text, integer, integer, text) from public, anon, authenticated;',
    );
    expect(sql).toContain(
      'grant execute on function public.secret_word_clear_stage(integer, integer, integer, integer, text) to authenticated;',
    );
  });
});
