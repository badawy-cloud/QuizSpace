// Harness-only stand-in for @supabase/supabase-js, for the daily box frames.
// It answers the three daily-box RPCs with the shapes the real functions return,
// so the reveal can be shot without a database.
const nextAvailableAt = () => {
  const d = new Date();
  d.setHours(24, 0, 0, 0);
  return d.toISOString();
};

// The harness page says which day it is: ?state=locked is a box already opened today.
let claimed =
  typeof window !== 'undefined' && new URLSearchParams(window.location.search).get('state') === 'locked';

const PRIZE = {
  id: 'prize-gold-coins',
  type: 'coins',
  points: 250,
  coins: 120,
  item_id: 'frame_neon_orbit',
  item_name: 'مدار نيون',
  duration_days: 7,
  label: 'مدار نيون لمدة 7 أيام',
};

export function createClient() {
  return {
    rpc: async (name: string) => {
      if (name === 'daily_reward_box_status') {
        return {
          data: { claimed_today: claimed, streak: 4, plan_id: 'plus', next_available_at: nextAvailableAt(), prize: null },
          error: null,
        };
      }
      if (name === 'daily_reward_box_odds') {
        return {
          data: {
            rarities: [
              { rarity: 'ordinary', percent: 70 },
              { rarity: 'gold', percent: 25 },
              { rarity: 'diamond', percent: 5 },
            ],
            prizes: [],
          },
          error: null,
        };
      }
      if (name === 'claim_daily_reward_box') {
        if (claimed) {
          return { data: { claimed: false, streak: 4, next_available_at: nextAvailableAt() }, error: null };
        }
        claimed = true;
        return {
          data: {
            claimed: true,
            streak: 5,
            day_number: 12,
            rarity: 'gold',
            prize: PRIZE,
            balance: { points: 1250, coins: 480, level: 7 },
            next_available_at: nextAvailableAt(),
          },
          error: null,
        };
      }
      return { data: null, error: null };
    },
    from: () => ({
      select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: null, error: null }) }) }),
    }),
    auth: { getSession: async () => ({ data: { session: null }, error: null }) },
  };
}
export default { createClient };
