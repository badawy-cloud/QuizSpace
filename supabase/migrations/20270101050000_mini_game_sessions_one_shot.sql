-- 1 Jan 2027: server play sessions for mini-games + wheel/box once-ever
-- (Youssef: «تابع الاصلاحات ف كل جزئ ف التطبيق كل نص ساعه بباتشات»,
-- «اعمل كل حاجه كأنك المدير و المطور», standing «الون-شوت مرة واحدة»).
--
-- 1) Mini-game score was client-trusted up to 400 coins with no proof a
--    run happened or how long it took. Now the server issues a play
--    session when a game starts (start_mini_game_session /
--    mobile_start_mini_game_session), and a claim pays only against a
--    live, unclaimed session for that user+game, once. The score is
--    capped by elapsed time (240 + 80/sec, max 1600 — generous for real
--    play, fatal to instant max-score claims). One unclaimed session per
--    user+game (a new start supersedes), 24h expiry so an offline-queued
--    claim still syncs, start rate limit 30/10min/game. The existing
--    client_event_key idempotency is checked first, so offline replays
--    and lost-response retries return the original outcome and never
--    double-pay. Claim without a session is refused (reason
--    'no_session'); old app versions that never start a session are
--    refused on purpose. Level games stay open always, no daily caps.
-- 2) Wheel + mystery box are once-ever per account across every path
--    (claim_lucky_wheel, mobile_claim_lucky_wheel, claim_daily_gift,
--    mobile_claim_daily_gift, claim_daily_reward_box(+_for),
--    spin_wheel mini plays; legacy claim_lucky_spin/claim_mystery_box
--    stay revoked from 20270101040000). Anyone who ever claimed before
--    is done: history is backfilled into one_shot_claims from the
--    ledger, daily_gift_claims, mini_game_plays and the legacy claim
--    tables. Status functions report done (claimed_ever / once_only,
--    next_available_at null — no tomorrow promise).
-- Idempotent: safe to re-run.

-- ---------------------------------------------------------------------------
-- 1) One-shot guard table + backfill from every historical path.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.one_shot_claims (
  user_id TEXT NOT NULL,
  station TEXT NOT NULL CHECK (station IN ('lucky_wheel', 'mystery_box')),
  claimed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, station)
);
ALTER TABLE public.one_shot_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.one_shot_claims FROM PUBLIC, anon, authenticated;

INSERT INTO public.one_shot_claims (user_id, station)
SELECT DISTINCT user_id, 'lucky_wheel' FROM public.reward_points_ledger
WHERE event_type = 'lucky_wheel' OR event_key LIKE 'lucky_wheel:%'
ON CONFLICT DO NOTHING;
INSERT INTO public.one_shot_claims (user_id, station)
SELECT DISTINCT user_id::text, 'lucky_wheel' FROM public.mini_game_plays
WHERE game_id = 'spin_wheel'
ON CONFLICT DO NOTHING;
INSERT INTO public.one_shot_claims (user_id, station)
SELECT DISTINCT user_id, 'mystery_box' FROM public.daily_gift_claims
ON CONFLICT DO NOTHING;
INSERT INTO public.one_shot_claims (user_id, station)
SELECT DISTINCT user_id, 'mystery_box' FROM public.reward_points_ledger
WHERE event_type IN ('daily_gift', 'daily_reward_box')
  OR event_key LIKE 'daily_gift:%' OR event_key LIKE 'daily_reward_box:%'
ON CONFLICT DO NOTHING;
INSERT INTO public.one_shot_claims (user_id, station)
SELECT DISTINCT user_id, 'mystery_box' FROM public.user_reward_balances
WHERE last_daily_claim IS NOT NULL OR last_daily_claim_at IS NOT NULL
ON CONFLICT DO NOTHING;
DO $$
BEGIN
  IF to_regclass('public.lucky_spin_claims') IS NOT NULL THEN
    EXECUTE 'INSERT INTO public.one_shot_claims (user_id, station)
             SELECT DISTINCT user_id, ''lucky_wheel'' FROM public.lucky_spin_claims
             ON CONFLICT DO NOTHING';
  END IF;
  IF to_regclass('public.mystery_box_claims') IS NOT NULL THEN
    EXECUTE 'INSERT INTO public.one_shot_claims (user_id, station)
             SELECT DISTINCT user_id, ''mystery_box'' FROM public.mystery_box_claims
             ON CONFLICT DO NOTHING';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.one_shot_claimed(p_user TEXT, p_station TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.one_shot_claims
    WHERE user_id = p_user AND station = p_station
  );
$$;
REVOKE ALL ON FUNCTION public.one_shot_claimed(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.one_shot_claimed(TEXT, TEXT) TO service_role;

-- ---------------------------------------------------------------------------
-- 2) Play sessions.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.mini_game_sessions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id TEXT NOT NULL,
  game_id TEXT NOT NULL CHECK (game_id IN
    ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter',
     'missing_letters', 'sequence_challenge')),
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ NOT NULL DEFAULT now() + interval '24 hours',
  claimed_at TIMESTAMPTZ,
  superseded_at TIMESTAMPTZ,
  play_id UUID,
  client_event_key TEXT
);
-- mini_game_plays.id is a UUID; an earlier apply of this file created
-- play_id as BIGINT, so fix the column type in place.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public'
               AND table_name = 'mini_game_sessions'
               AND column_name = 'play_id' AND data_type = 'bigint') THEN
    ALTER TABLE public.mini_game_sessions
      ALTER COLUMN play_id TYPE UUID USING NULL;
  END IF;
END $$;
CREATE UNIQUE INDEX IF NOT EXISTS mini_game_sessions_one_live_idx
  ON public.mini_game_sessions (user_id, game_id)
  WHERE claimed_at IS NULL AND superseded_at IS NULL;
CREATE INDEX IF NOT EXISTS mini_game_sessions_user_game_started_idx
  ON public.mini_game_sessions (user_id, game_id, started_at DESC);
ALTER TABLE public.mini_game_sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.mini_game_sessions FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.start_mini_game_session_for(p_user TEXT, p_game TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user TEXT := nullif(btrim(coalesce(p_user, '')), '');
  v_recent INTEGER;
  v_session public.mini_game_sessions%ROWTYPE;
BEGIN
  IF v_user IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  END IF;
  IF p_game IS NULL OR p_game NOT IN
     ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter',
      'missing_letters', 'sequence_challenge') THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'unknown_game');
  END IF;
  -- Serialize starts per user+game so supersede+insert cannot race the
  -- one-live unique index.
  PERFORM pg_advisory_xact_lock(hashtext('mini-session:' || v_user || ':' || p_game));
  SELECT count(*) INTO v_recent
  FROM public.mini_game_sessions
  WHERE user_id = v_user AND game_id = p_game
    AND started_at > now() - interval '10 minutes';
  IF v_recent >= 30 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'rate_limited');
  END IF;
  UPDATE public.mini_game_sessions
  SET superseded_at = now()
  WHERE user_id = v_user AND game_id = p_game
    AND claimed_at IS NULL AND superseded_at IS NULL;
  INSERT INTO public.mini_game_sessions (user_id, game_id)
  VALUES (v_user, p_game)
  RETURNING * INTO v_session;
  -- Opportunistic cleanup: dead sessions older than 7 days.
  DELETE FROM public.mini_game_sessions
  WHERE user_id = v_user AND started_at < now() - interval '7 days'
    AND (claimed_at IS NOT NULL OR superseded_at IS NOT NULL
         OR expires_at < now());
  RETURN jsonb_build_object(
    'ok', true,
    'session_id', v_session.id,
    'game', v_session.game_id,
    'started_at', v_session.started_at,
    'expires_at', v_session.expires_at
  );
END;
$$;
REVOKE ALL ON FUNCTION public.start_mini_game_session_for(TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.start_mini_game_session_for(TEXT, TEXT)
  TO service_role;

CREATE OR REPLACE FUNCTION public.start_mini_game_session(p_game TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  RETURN public.start_mini_game_session_for(auth.uid()::text, p_game);
END;
$$;
REVOKE ALL ON FUNCTION public.start_mini_game_session(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.start_mini_game_session(TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.mobile_start_mini_game_session(p_user TEXT, p_game TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  RETURN public.start_mini_game_session_for(p_user, p_game);
END;
$$;
REVOKE ALL ON FUNCTION public.mobile_start_mini_game_session(TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mobile_start_mini_game_session(TEXT, TEXT)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 3) Allowances: level games unlimited as before; spin_wheel once-ever.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_mini_game_allowances()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  games TEXT[] := array['secret_word', 'cosmic_match', 'spin_wheel',
                        'word_hunter', 'missing_letters', 'sequence_challenge'];
  today DATE := (now() AT TIME ZONE 'Africa/Cairo')::date;
  uid UUID := auth.uid();
  result JSONB := '{}'::jsonb;
  gid TEXT;
  used INTEGER;
  v_done BOOLEAN;
BEGIN
  IF uid IS NULL THEN
    RETURN NULL;
  END IF;
  FOREACH gid IN ARRAY games LOOP
    used := (SELECT count(*) FROM public.mini_game_plays p
             WHERE p.user_id = uid AND p.game_id = gid AND p.played_on = today);
    IF gid = 'spin_wheel' THEN
      v_done := public.one_shot_claimed(uid::text, 'lucky_wheel');
      result := result || jsonb_build_object(gid, jsonb_build_object(
        'unlimited', false,
        'onceOnly', true,
        'claimedEver', v_done,
        'maxDailyPlays', 1,
        'remainingPlays', CASE WHEN v_done THEN 0 ELSE 1 END,
        'playsToday', used,
        'canPlay', NOT v_done
      ));
    ELSE
      result := result || jsonb_build_object(gid, jsonb_build_object(
        'unlimited', true,
        'maxDailyPlays', -1,
        'remainingPlays', -1,
        'playsToday', used,
        'canPlay', true
      ));
    END IF;
  END LOOP;
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.get_mini_game_allowances() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_mini_game_allowances() TO authenticated;

CREATE OR REPLACE FUNCTION public.mobile_mini_game_allowances(p_user TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user TEXT := nullif(btrim(coalesce(p_user, '')), '');
  games TEXT[] := array['secret_word', 'cosmic_match', 'spin_wheel',
                        'word_hunter', 'missing_letters', 'sequence_challenge'];
  today DATE := (now() AT TIME ZONE 'Africa/Cairo')::date;
  result JSONB := '{}'::jsonb;
  gid TEXT;
  used INTEGER;
  v_done BOOLEAN;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'invalid_user';
  END IF;
  FOREACH gid IN ARRAY games LOOP
    used := (SELECT count(*) FROM public.mini_game_plays p
             WHERE p.user_id::text = v_user AND p.game_id = gid
               AND p.played_on = today);
    IF gid = 'spin_wheel' THEN
      v_done := public.one_shot_claimed(v_user, 'lucky_wheel');
      result := result || jsonb_build_object(gid, jsonb_build_object(
        'unlimited', false,
        'onceOnly', true,
        'claimedEver', v_done,
        'maxDailyPlays', 1,
        'remainingPlays', CASE WHEN v_done THEN 0 ELSE 1 END,
        'playsToday', used,
        'canPlay', NOT v_done
      ));
    ELSE
      result := result || jsonb_build_object(gid, jsonb_build_object(
        'unlimited', true,
        'maxDailyPlays', -1,
        'remainingPlays', -1,
        'playsToday', used,
        'canPlay', true
      ));
    END IF;
  END LOOP;
  RETURN result;
END;
$$;
REVOKE ALL ON FUNCTION public.mobile_mini_game_allowances(TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mobile_mini_game_allowances(TEXT) TO service_role;

-- spin_wheel trigger backstop becomes once-ever (was once-a-day).
CREATE OR REPLACE FUNCTION public.mini_game_plays_prepare()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  today DATE := (now() AT TIME ZONE 'Africa/Cairo')::date;
BEGIN
  IF auth.uid() IS NOT NULL AND new.user_id <> auth.uid() THEN
    RAISE EXCEPTION 'mini_game_plays: row belongs to another user'
      USING ERRCODE = '42501';
  END IF;
  -- Prior spin plays only: the claim core inserts the one-shot guard
  -- before this row, so checking the guard here would refuse the very
  -- claim that just took it. Wheel-first is refused by the core's
  -- guard pre-check; this trigger is the backstop for a second spin row.
  IF new.game_id = 'spin_wheel' AND EXISTS (
       SELECT 1 FROM public.mini_game_plays p
       WHERE p.user_id = new.user_id AND p.game_id = 'spin_wheel'
     ) THEN
    RAISE EXCEPTION 'mini_game_plays: daily limit reached for %', new.game_id
      USING ERRCODE = 'P0001';
  END IF;
  new.played_on := today;
  new.score := greatest(0, least(coalesce(new.score, 0), 1600));
  new.reward_coins := greatest(10, floor(new.score * 0.25)::integer);
  new.reward_xp := greatest(15, floor(new.score * 0.4)::integer);
  new.created_at := now();
  RETURN new;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4) Claim core: idempotency first, then live session, score capped by
--    elapsed time, session consumed exactly once.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.claim_mini_game_play_for(
  p_user TEXT, p_game TEXT, p_score INTEGER,
  p_client_event_key TEXT, p_session_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user TEXT := nullif(btrim(coalesce(p_user, '')), '');
  v_key TEXT := nullif(btrim(coalesce(p_client_event_key, '')), '');
  v_play public.mini_game_plays%ROWTYPE;
  v_session public.mini_game_sessions%ROWTYPE;
  v_after RECORD;
  v_xp INTEGER;
  v_duplicate BOOLEAN := false;
  v_cap INTEGER;
  v_score INTEGER;
  v_guard INTEGER := 0;
BEGIN
  IF v_user IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  END IF;
  IF p_game IS NULL OR p_game NOT IN
     ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter',
      'missing_letters', 'sequence_challenge') THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'unknown_game');
  END IF;
  IF v_key IS NOT NULL AND length(v_key) > 120 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'unknown_game');
  END IF;

  -- Replay of an already-judged run (offline queue, lost response):
  -- original outcome, no session needed, no second payment.
  IF v_key IS NOT NULL THEN
    SELECT * INTO v_play FROM public.mini_game_plays
    WHERE user_id::text = v_user AND client_event_key = v_key;
    IF FOUND THEN
      v_duplicate := true;
    END IF;
  END IF;

  IF NOT v_duplicate THEN
    IF p_game = 'spin_wheel'
       AND public.one_shot_claimed(v_user, 'lucky_wheel') THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'already_claimed_ever',
                                'once_only', true);
    END IF;
    IF p_session_id IS NULL THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'no_session');
    END IF;
    SELECT * INTO v_session FROM public.mini_game_sessions
    WHERE id = p_session_id AND user_id = v_user AND game_id = p_game
      AND claimed_at IS NULL AND superseded_at IS NULL
      AND expires_at > now()
    FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('ok', false, 'reason', 'no_session');
    END IF;
    -- Plausible-score bound from server-measured duration.
    v_cap := least(1600, 240 + floor(80 * greatest(0,
      extract(epoch FROM (now() - v_session.started_at))))::integer);
    v_score := least(greatest(coalesce(p_score, 0), 0), v_cap);
    BEGIN
      IF p_game = 'spin_wheel' THEN
        INSERT INTO public.one_shot_claims (user_id, station)
        VALUES (v_user, 'lucky_wheel')
        ON CONFLICT DO NOTHING;
        GET DIAGNOSTICS v_guard = row_count;
        IF v_guard = 0 THEN
          RETURN jsonb_build_object('ok', false,
            'reason', 'already_claimed_ever', 'once_only', true);
        END IF;
      END IF;
      INSERT INTO public.mini_game_plays
        (user_id, game_id, score, client_event_key)
      VALUES (v_user::uuid, p_game, v_score, v_key)
      RETURNING * INTO v_play;
      UPDATE public.mini_game_sessions
      SET claimed_at = now(), play_id = v_play.id,
          client_event_key = v_key
      WHERE id = v_session.id;
    EXCEPTION
      WHEN unique_violation THEN
        -- Same-key race: the winner paid; read its outcome. (The guard
        -- insert above rolled back with this subtransaction if the
        -- winner was a different path.)
        IF v_key IS NOT NULL THEN
          SELECT * INTO v_play FROM public.mini_game_plays
          WHERE user_id::text = v_user AND client_event_key = v_key;
        END IF;
        IF v_play.id IS NULL THEN
          RETURN jsonb_build_object('ok', false,
            'reason', 'already_claimed_ever', 'once_only', true);
        END IF;
        v_duplicate := true;
      WHEN OTHERS THEN
        IF SQLERRM LIKE '%daily limit reached%' THEN
          RETURN jsonb_build_object('ok', false,
            'reason', 'already_claimed_ever', 'once_only', true);
        END IF;
        RAISE;
    END;
  END IF;

  SELECT coins, points, level INTO v_after
  FROM public.user_reward_balances WHERE user_id = v_user;
  SELECT coalesce(xp, 0) INTO v_xp FROM public.users
  WHERE uid::text = v_user;

  RETURN jsonb_build_object(
    'ok', true,
    'duplicate', v_duplicate,
    'play_id', v_play.id,
    'game', v_play.game_id,
    'score', v_play.score,
    'score_capped', (NOT v_duplicate)
      AND coalesce(p_score, 0) > v_play.score,
    'played_on', v_play.played_on,
    'coins_awarded', v_play.reward_coins,
    'xp_awarded', v_play.reward_xp,
    'coins', coalesce(v_after.coins, 0),
    'points', coalesce(v_after.points, 0),
    'level', coalesce(v_after.level, 1),
    'xp', coalesce(v_xp, 0)
  );
END;
$$;
REVOKE ALL ON FUNCTION public.claim_mini_game_play_for(TEXT, TEXT, INTEGER, TEXT, UUID)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_mini_game_play_for(TEXT, TEXT, INTEGER, TEXT, UUID)
  TO service_role;

DROP FUNCTION IF EXISTS public.claim_mini_game_play(TEXT, INTEGER, TEXT);
CREATE OR REPLACE FUNCTION public.claim_mini_game_play(
  p_game TEXT, p_score INTEGER,
  p_client_event_key TEXT DEFAULT NULL,
  p_session_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user TEXT := auth.uid()::text;
  v_result JSONB;
BEGIN
  IF v_user IS NULL OR v_user = '' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  END IF;
  v_result := public.claim_mini_game_play_for(
    v_user, p_game, p_score, p_client_event_key, p_session_id);
  RETURN v_result || jsonb_build_object(
    'allowance', public.get_mini_game_allowances() -> p_game);
END;
$$;
REVOKE ALL ON FUNCTION public.claim_mini_game_play(TEXT, INTEGER, TEXT, UUID)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_mini_game_play(TEXT, INTEGER, TEXT, UUID)
  TO authenticated;

DROP FUNCTION IF EXISTS public.mobile_claim_mini_game_play(TEXT, TEXT, INTEGER, TEXT);
CREATE OR REPLACE FUNCTION public.mobile_claim_mini_game_play(
  p_user TEXT, p_game TEXT, p_score INTEGER,
  p_client_event_key TEXT DEFAULT NULL,
  p_session_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user TEXT := nullif(btrim(coalesce(p_user, '')), '');
  v_result JSONB;
  v_after RECORD;
  v_xp INTEGER;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'invalid_user';
  END IF;
  IF p_game IS NULL OR p_game NOT IN
     ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter',
      'missing_letters', 'sequence_challenge') THEN
    RAISE EXCEPTION 'unknown_game';
  END IF;
  -- كلمة السر pays through secret_word_clear_stage_for alone (unchanged
  -- from 20261231234500): a separate claim here would pay twice.
  IF p_game = 'secret_word' THEN
    SELECT coins, points, level INTO v_after
    FROM public.user_reward_balances WHERE user_id = v_user;
    SELECT coalesce(xp, 0) INTO v_xp FROM public.users
    WHERE uid::text = v_user;
    RETURN jsonb_build_object(
      'ok', false,
      'reason', 'secret_word_clear_stage_unified',
      'duplicate', false,
      'game', p_game,
      'score', coalesce(p_score, 0),
      'coins_awarded', 0,
      'xp_awarded', 0,
      'coins', coalesce(v_after.coins, 0),
      'points', coalesce(v_after.points, 0),
      'level', coalesce(v_after.level, 1),
      'xp', coalesce(v_xp, 0),
      'allowance', public.mobile_mini_game_allowances(v_user) -> p_game
    );
  END IF;
  v_result := public.claim_mini_game_play_for(
    v_user, p_game, p_score, p_client_event_key, p_session_id);
  RETURN v_result || jsonb_build_object(
    'allowance', public.mobile_mini_game_allowances(v_user) -> p_game);
END;
$$;
REVOKE ALL ON FUNCTION public.mobile_claim_mini_game_play(TEXT, TEXT, INTEGER, TEXT, UUID)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mobile_claim_mini_game_play(TEXT, TEXT, INTEGER, TEXT, UUID)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 5) Wheel once-ever: guard insert is the gate; ledger key unchanged.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.lucky_wheel_roll_and_grant(p_user TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user TEXT := nullif(btrim(coalesce(p_user, '')), '');
  v_today DATE := (now() AT TIME ZONE 'utc')::date;
  v_key TEXT := 'lucky_wheel:' || to_char(now() AT TIME ZONE 'utc', 'YYYY-MM-DD');
  v_roll NUMERIC := random() * 100;
  v_cum NUMERIC := 0;
  v_item JSONB;
  v_prize JSONB;
  v_index INTEGER;
  v_type TEXT;
  v_amount INTEGER;
  v_points INTEGER := 0;
  v_coins INTEGER := 0;
  v_rows INTEGER := 0;
  v_guard INTEGER := 0;
  v_stars JSONB;
  v_after RECORD;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  -- Once-ever (Youssef standing ruling), across wheel/spin/legacy paths:
  -- the guard row is inserted before any prize rolls, so a second-ever
  -- claim raises and pays nothing.
  INSERT INTO public.one_shot_claims (user_id, station)
  VALUES (v_user, 'lucky_wheel')
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_guard = row_count;
  IF v_guard = 0 THEN
    RAISE EXCEPTION 'already_claimed_ever'
      USING HINT = 'The lucky wheel is once per account, ever.';
  END IF;

  INSERT INTO public.user_reward_balances (user_id, points, level, vip_tier)
  VALUES (v_user, 0, 1, 'none')
  ON CONFLICT (user_id) DO NOTHING;

  FOR v_item IN SELECT value FROM jsonb_array_elements(public.lucky_wheel_table()) LOOP
    v_cum := v_cum + (v_item->>'weight')::numeric;
    IF v_roll < v_cum THEN
      v_prize := v_item;
      EXIT;
    END IF;
  END LOOP;
  IF v_prize IS NULL THEN
    v_prize := public.lucky_wheel_table()->0;
  END IF;

  v_index := (v_prize->>'index')::integer;
  v_type := v_prize->>'type';
  v_amount := (v_prize->>'amount')::integer;
  IF v_type = 'coins' THEN
    v_coins := v_amount;
  ELSE
    v_points := v_amount;
  END IF;

  INSERT INTO public.reward_points_ledger
    (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (
    v_user, v_points, 'lucky_wheel', v_key, v_today::text,
    jsonb_build_object('segment_index', v_index, 'type', v_type,
                       'amount', v_amount, 'coins', v_coins)
  )
  ON CONFLICT (user_id, event_key) DO NOTHING;
  GET DIAGNOSTICS v_rows = row_count;
  IF v_rows = 0 THEN
    RAISE EXCEPTION 'already_claimed_ever'
      USING HINT = 'The lucky wheel is once per account, ever.';
  END IF;

  UPDATE public.user_reward_balances
  SET points = points + v_points,
      coins = coins + v_coins,
      level = public.reward_level_for_points(points + v_points),
      vip_tier = public.vip_tier_for_points(points + v_points),
      vip_updated_at = now(),
      updated_at = now()
  WHERE user_id = v_user;

  BEGIN
    IF auth.uid() IS NOT NULL THEN
      v_stars := public.award_game_stars('spin_wheel', 1, 2);
    ELSE
      v_stars := public.mobile_award_game_stars(v_user, 'spin_wheel', 1, 2);
    END IF;
  EXCEPTION WHEN OTHERS THEN
    v_stars := NULL;
  END;

  SELECT coins, points, stars, level INTO v_after
  FROM public.user_reward_balances WHERE user_id = v_user;

  RETURN jsonb_build_object(
    'claimed', true,
    'once_only', true,
    'claim_date', v_today,
    'segment_index', v_index,
    'prize', v_prize,
    'coins_awarded', v_coins,
    'points_awarded', v_points,
    'coins', coalesce(v_after.coins, 0),
    'points', coalesce(v_after.points, 0),
    'level', coalesce(v_after.level, 1),
    'stars', coalesce(v_after.stars, 0),
    'stars_awarded', coalesce((v_stars->>'stars_awarded')::integer, 0)
  );
END;
$$;
REVOKE ALL ON FUNCTION public.lucky_wheel_roll_and_grant(TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lucky_wheel_roll_and_grant(TEXT) TO service_role;

CREATE OR REPLACE FUNCTION public.lucky_wheel_status()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user TEXT := auth.uid()::text;
  v_today DATE := (now() AT TIME ZONE 'utc')::date;
  v_done BOOLEAN;
  v_meta JSONB;
  v_after RECORD;
BEGIN
  IF v_user IS NULL OR v_user = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  v_done := public.one_shot_claimed(v_user, 'lucky_wheel');
  SELECT metadata INTO v_meta
  FROM public.reward_points_ledger
  WHERE user_id = v_user AND event_type = 'lucky_wheel'
  ORDER BY created_at DESC
  LIMIT 1;
  SELECT coins, points, stars, level INTO v_after
  FROM public.user_reward_balances WHERE user_id = v_user;
  RETURN jsonb_build_object(
    'claim_date', v_today,
    'once_only', true,
    'claimed_ever', v_done,
    'claimed_today', v_done,
    'segment_index', CASE WHEN v_meta IS NOT NULL
      THEN (v_meta->>'segment_index')::integer END,
    'prize', CASE WHEN v_meta IS NOT NULL THEN jsonb_build_object(
      'type', v_meta->>'type',
      'amount', (v_meta->>'amount')::integer
    ) END,
    'coins', coalesce(v_after.coins, 0),
    'points', coalesce(v_after.points, 0),
    'level', coalesce(v_after.level, 1),
    'stars', coalesce(v_after.stars, 0)
  );
END;
$$;
REVOKE ALL ON FUNCTION public.lucky_wheel_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lucky_wheel_status() TO authenticated;

-- ---------------------------------------------------------------------------
-- 6) Box once-ever on the gift paths (web + mobile rewrites, same payout
--    table; the guard insert replaces the daily gate).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.claim_daily_gift()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_today DATE := (now() AT TIME ZONE 'Africa/Cairo')::date;
  v_last DATE;
  v_streak INTEGER;
  v_day INTEGER;
  v_points INTEGER;
  v_coins INTEGER;
  v_bonus INTEGER := 0;
  v_inserted INTEGER := 0;
  v_guard INTEGER := 0;
  v_tier TEXT;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  INSERT INTO public.user_reward_balances (user_id, points, level, vip_tier)
  VALUES (v_user_id, 0, 1, 'none')
  ON CONFLICT (user_id) DO NOTHING;
  SELECT last_daily_claim, daily_streak, vip_tier
  INTO v_last, v_streak, v_tier
  FROM public.user_reward_balances
  WHERE user_id = v_user_id
  FOR UPDATE;
  INSERT INTO public.one_shot_claims (user_id, station)
  VALUES (v_user_id, 'mystery_box')
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_guard = row_count;
  IF v_guard = 0 THEN
    RETURN jsonb_build_object(
      'claimed', false, 'once_only', true, 'claimed_ever', true,
      'claim_date', v_today, 'streak', coalesce(v_streak, 0),
      'message', 'Already claimed'
    );
  END IF;
  v_streak := 1;
  v_day := 1;
  v_points := 10;
  v_coins := 20;
  SELECT daily_coin_bonus INTO v_bonus
  FROM public.vip_tiers WHERE id = v_tier;
  v_coins := v_coins + coalesce(v_bonus, 0);
  INSERT INTO public.daily_gift_claims
    (user_id, claim_date, day_number, points_reward, coins_reward)
  VALUES (v_user_id, v_today, v_day, v_points, v_coins)
  ON CONFLICT (user_id, claim_date) DO NOTHING;
  GET DIAGNOSTICS v_inserted = row_count;
  IF v_inserted = 0 THEN
    RETURN jsonb_build_object('claimed', false, 'once_only', true,
      'claimed_ever', true, 'claim_date', v_today, 'streak', v_streak);
  END IF;
  INSERT INTO public.reward_points_ledger
    (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (
    v_user_id, v_points, 'daily_gift', 'daily_gift:' || v_today,
    v_today::text,
    jsonb_build_object('day_number', v_day, 'coins', v_coins)
  );
  UPDATE public.user_reward_balances
  SET points = points + v_points,
      coins = coins + v_coins,
      daily_streak = v_streak,
      last_daily_claim = v_today,
      level = public.reward_level_for_points(points + v_points),
      vip_tier = public.vip_tier_for_points(points + v_points),
      vip_updated_at = now(),
      updated_at = now()
  WHERE user_id = v_user_id;
  RETURN jsonb_build_object(
    'claimed', true,
    'once_only', true,
    'claim_date', v_today,
    'day_number', v_day,
    'streak', v_streak,
    'points', v_points,
    'coins', v_coins
  );
END;
$$;
REVOKE ALL ON FUNCTION public.claim_daily_gift() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_daily_gift() TO authenticated;

CREATE OR REPLACE FUNCTION public.mobile_claim_daily_gift(p_user TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := nullif(btrim(coalesce(p_user, '')), '');
  v_today DATE := (now() AT TIME ZONE 'Africa/Cairo')::date;
  v_last DATE;
  v_streak INTEGER;
  v_day INTEGER;
  v_points INTEGER;
  v_coins INTEGER;
  v_bonus INTEGER := 0;
  v_inserted INTEGER := 0;
  v_guard INTEGER := 0;
  v_tier TEXT;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'invalid_user';
  END IF;
  INSERT INTO public.user_reward_balances (user_id, points, level, vip_tier)
  VALUES (v_user_id, 0, 1, 'none')
  ON CONFLICT (user_id) DO NOTHING;
  SELECT last_daily_claim, daily_streak, vip_tier
  INTO v_last, v_streak, v_tier
  FROM public.user_reward_balances
  WHERE user_id = v_user_id
  FOR UPDATE;
  INSERT INTO public.one_shot_claims (user_id, station)
  VALUES (v_user_id, 'mystery_box')
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_guard = row_count;
  IF v_guard = 0 THEN
    RETURN jsonb_build_object(
      'claimed', false, 'once_only', true, 'claimed_ever', true,
      'claim_date', v_today, 'streak', coalesce(v_streak, 0),
      'message', 'Already claimed'
    );
  END IF;
  v_streak := 1;
  v_day := 1;
  v_points := 10;
  v_coins := 20;
  SELECT daily_coin_bonus INTO v_bonus
  FROM public.vip_tiers WHERE id = v_tier;
  v_coins := v_coins + coalesce(v_bonus, 0);
  INSERT INTO public.daily_gift_claims
    (user_id, claim_date, day_number, points_reward, coins_reward)
  VALUES (v_user_id, v_today, v_day, v_points, v_coins)
  ON CONFLICT (user_id, claim_date) DO NOTHING;
  GET DIAGNOSTICS v_inserted = row_count;
  IF v_inserted = 0 THEN
    RETURN jsonb_build_object('claimed', false, 'once_only', true,
      'claimed_ever', true, 'claim_date', v_today, 'streak', v_streak);
  END IF;
  INSERT INTO public.reward_points_ledger
    (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (
    v_user_id, v_points, 'daily_gift', 'daily_gift:' || v_today,
    v_today::text,
    jsonb_build_object('day_number', v_day, 'coins', v_coins)
  );
  UPDATE public.user_reward_balances
  SET points = points + v_points,
      coins = coins + v_coins,
      daily_streak = v_streak,
      last_daily_claim = v_today,
      level = public.reward_level_for_points(points + v_points),
      vip_tier = public.vip_tier_for_points(points + v_points),
      vip_updated_at = now(),
      updated_at = now()
  WHERE user_id = v_user_id;
  RETURN jsonb_build_object(
    'claimed', true,
    'once_only', true,
    'claim_date', v_today,
    'day_number', v_day,
    'streak', v_streak,
    'points', v_points,
    'coins', v_coins
  );
END;
$$;
REVOKE ALL ON FUNCTION public.mobile_claim_daily_gift(TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mobile_claim_daily_gift(TEXT) TO service_role;

-- ---------------------------------------------------------------------------
-- 7) Box draw functions: surgical gate patch (bodies are large; anchors
--    must exist or this fails loud). Gate becomes once-ever, the guard
--    row is inserted with the claim row, next_available_at goes null.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_def TEXT;
  v_new TEXT;
  v_name TEXT;
BEGIN
  FOR v_name, v_def IN
    SELECT p.proname, pg_get_functiondef(p.oid)
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('claim_daily_reward_box', 'claim_daily_reward_box_for')
  LOOP
    IF position('one_shot_claimed' IN v_def) > 0 THEN
      CONTINUE;
    END IF;
    v_new := replace(v_def,
      'IF (v_last_at IS NOT NULL AND v_last >= v_today) OR EXISTS (SELECT 1 FROM public.daily_gift_claims dc WHERE dc.user_id = v_user_id AND dc.claim_date >= v_today) THEN',
      'IF public.one_shot_claimed(v_user_id, ''mystery_box'') THEN');
    IF v_new = v_def THEN
      v_new := replace(v_def,
        'IF v_last_at IS NOT NULL AND v_last >= v_today THEN',
        'IF public.one_shot_claimed(v_user_id, ''mystery_box'') THEN');
    END IF;
    IF v_new = v_def THEN
      RAISE EXCEPTION 'box once-ever gate anchor not found in %', v_name;
    END IF;
    v_def := v_new;
    v_new := replace(v_def,
      'INSERT INTO public.daily_gift_claims (',
      'INSERT INTO public.one_shot_claims (user_id, station) VALUES (v_user_id, ''mystery_box''); INSERT INTO public.daily_gift_claims (');
    IF v_new = v_def THEN
      RAISE EXCEPTION 'box claim-row anchor not found in %', v_name;
    END IF;
    v_def := replace(v_new,
      '''next_available_at'', v_next',
      '''next_available_at'', NULL, ''once_only'', true, ''claimed_ever'', true');
    EXECUTE v_def;
  END LOOP;
END $$;

-- Box status (web + app): done means done, no next-open time.
CREATE OR REPLACE FUNCTION public.daily_reward_box_status()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_today DATE := (now() AT TIME ZONE 'Africa/Cairo')::date;
  v_done BOOLEAN;
  v_claim public.daily_gift_claims%ROWTYPE;
  v_streak INTEGER := 0;
  v_plan TEXT;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  v_done := public.one_shot_claimed(v_user_id, 'mystery_box');
  SELECT daily_streak INTO v_streak
  FROM public.user_reward_balances WHERE user_id = v_user_id;
  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;
  SELECT * INTO v_claim FROM public.daily_gift_claims
  WHERE user_id = v_user_id
  ORDER BY created_at DESC
  LIMIT 1;
  RETURN jsonb_build_object(
    'claimed_today', v_done,
    'claimed_ever', v_done,
    'once_only', true,
    'claim_date', v_today,
    'streak', coalesce(v_streak, 0),
    'plan_id', v_plan,
    'next_available_at', NULL,
    'prize', CASE WHEN v_done AND v_claim.id IS NOT NULL THEN
      jsonb_build_object(
        'rarity', v_claim.rarity,
        'item_id', v_claim.item_id,
        'duration_days', v_claim.item_duration_days,
        'points', v_claim.points_reward,
        'coins', v_claim.coins_reward
      ) ELSE NULL END
  );
END;
$$;
REVOKE ALL ON FUNCTION public.daily_reward_box_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.daily_reward_box_status() TO authenticated;

CREATE OR REPLACE FUNCTION public.daily_reward_box_status_for(p_actor_uid TEXT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_today DATE := (now() AT TIME ZONE 'Africa/Cairo')::date;
  v_done BOOLEAN;
  v_claim public.daily_gift_claims%ROWTYPE;
  v_streak INTEGER := 0;
  v_plan TEXT;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  v_done := public.one_shot_claimed(v_user_id, 'mystery_box');
  SELECT daily_streak INTO v_streak
  FROM public.user_reward_balances WHERE user_id = v_user_id;
  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;
  SELECT * INTO v_claim FROM public.daily_gift_claims
  WHERE user_id = v_user_id
  ORDER BY created_at DESC
  LIMIT 1;
  RETURN jsonb_build_object(
    'claimed_today', v_done,
    'claimed_ever', v_done,
    'once_only', true,
    'claim_date', v_today,
    'streak', coalesce(v_streak, 0),
    'plan_id', v_plan,
    'next_available_at', NULL,
    'prize', CASE WHEN v_done AND v_claim.id IS NOT NULL THEN
      jsonb_build_object(
        'rarity', v_claim.rarity,
        'item_id', v_claim.item_id,
        'duration_days', v_claim.item_duration_days,
        'points', v_claim.points_reward,
        'coins', v_claim.coins_reward
      ) ELSE NULL END
  );
END;
$$;
REVOKE ALL ON FUNCTION public.daily_reward_box_status_for(TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.daily_reward_box_status_for(TEXT)
  TO service_role;

-- Legacy one-shot paths stay revoked (20270101040000); re-assert so this
-- file alone also closes them, and once-ever unique index for spin plays
-- (guarded: skipped if historical duplicates exist).
DO $$
BEGIN
  IF to_regprocedure('public.claim_lucky_spin()') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.claim_lucky_spin()
             FROM PUBLIC, anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.claim_lucky_spin()
             TO service_role';
  END IF;
  IF to_regprocedure('public.claim_mystery_box()') IS NOT NULL THEN
    EXECUTE 'REVOKE ALL ON FUNCTION public.claim_mystery_box()
             FROM PUBLIC, anon, authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.claim_mystery_box()
             TO service_role';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.mini_game_plays
    WHERE game_id = 'spin_wheel'
    GROUP BY user_id HAVING count(*) > 1
  ) THEN
    CREATE UNIQUE INDEX IF NOT EXISTS mini_game_plays_spin_wheel_once_idx
      ON public.mini_game_plays (user_id)
      WHERE game_id = 'spin_wheel';
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
