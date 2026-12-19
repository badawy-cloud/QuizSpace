// The artwork the reward store already ships for a reward item, keyed by the item id the
// database returns in a box claim.
//
// Read out of the store's own seed data (public.reward_store_items.image_url in
// supabase/migrations), and only the rows whose file is actually in public/. A reward that is
// not in this map has no artwork in the store, so nothing here invents one for it: the card
// prints its name instead.
export const REWARD_ARTWORK: Record<string, string> = {
  'frame_aurora': '/images/frame-aurora.webp',
  'frame_back_to_school': '/clean-assets-replacement/school-bus-transparent.webp',
  'frame_crystal_luxe': '/images/frame-crystal-luxe.webp',
  'frame_diamond_comet': '/clean-assets-replacement/galaxy-ring-transparent.webp',
  'frame_diamond_crown': '/clean-assets-replacement/cyber-orbit-transparent.webp',
  'frame_fire': '/images/frame-fire.webp',
  'frame_free_1': '/clean-assets-replacement/nature-leaf-transparent.webp',
  'frame_free_2': '/clean-assets-replacement/aurora-glass-transparent.webp',
  'frame_legendary_dragon': '/clean-assets-replacement/fire-trail-transparent.webp',
  'frame_neon_orbit': '/images/frame-neon-orbit.webp',
  'frame_ramadan_lantern': '/clean-assets-replacement/ramadan-green-transparent.webp',
  'frame_star_crown': '/images/frame-star-crown.webp',
};

export const rewardArtwork = (itemId?: string | null): string | null =>
  (itemId && REWARD_ARTWORK[itemId]) || null;
