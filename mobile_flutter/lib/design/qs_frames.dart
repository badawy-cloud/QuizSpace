// Web profile frames, by the id the database stores in `users.active_frame_id`.
//
// The art is the web's own set (`public/clean-assets-replacement/frame-*.webp`),
// copied unchanged so the app draws the same ring the site does. Add a frame by
// dropping its webp in assets/frames and adding one row here.
abstract final class QsFrames {
  static const Map<String, String> _byId = {
  'frame_cyber_eagle': 'assets/frames/frame-cyber-eagle-transparent.webp',
  'frame_cyber_ice_ring': 'assets/frames/frame-cyber-ice-ring-transparent.webp',
  'frame_dual_dragon': 'assets/frames/frame-dual-dragon-transparent.webp',
  'frame_ice_dragon': 'assets/frames/frame-ice-dragon-transparent.webp',
  'frame_ice_frost': 'assets/frames/frame-ice-frost-transparent.webp',
  'frame_ice_glacier': 'assets/frames/frame-ice-glacier-transparent.webp',
  'frame_inferno_spike': 'assets/frames/frame-inferno-spike-transparent.webp',
  'frame_rose_thorn': 'assets/frames/frame-rose-thorn-transparent.webp',
  'frame_royal_emerald': 'assets/frames/frame-royal-emerald-transparent.webp',
  'frame_sea_crown': 'assets/frames/frame-sea-crown-transparent.webp',
  'frame_stone_moon': 'assets/frames/frame-stone-moon-transparent.webp',
  'frame_stone_royal': 'assets/frames/frame-stone-royal-transparent.webp',
  'frame_wolf_guardian': 'assets/frames/frame-wolf-guardian-transparent.webp',
  };

  /// Asset for [frameId], or null when the account has no frame (or one the app
  /// does not ship yet), so callers fall back to the plain avatar.
  static String? assetFor(String? frameId) {
    final id = (frameId ?? '').trim();
    if (id.isEmpty) return null;
    return _byId[id];
  }
}
