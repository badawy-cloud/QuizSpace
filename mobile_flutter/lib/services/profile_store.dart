import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The last profile the server gave this device, kept as the envelope it sent.
///
/// A cold start on a slow connection used to show nothing (or, worse, a Free
/// account) until the first read came back. The envelope is stored raw so the
/// same parser reads it: whatever the server said is what the device shows
/// while it asks again.
///
/// The raw envelope is also what makes the cache tolerant of shape changes:
/// a copy written before `cover_url` reached the app simply has no cover key
/// (the parser reads that as the drawn default cover), and a copy written
/// after carries cover and frame with no migration of the stored shape.
class ProfileStore {
  const ProfileStore();

  /// The pre-scoping key: one slot for whoever signed in last. Never read
  /// again; removed on save and on sign-out so it cannot answer for anyone.
  static const _legacyKey = 'profile_envelope_v1';
  static const _keyPrefix = 'profile_envelope_v2_';
  static const _ownerKey = 'profile_envelope_v2_owner';

  static String _keyFor(String ownerUid) => '$_keyPrefix$ownerUid';

  /// The account a stored envelope belongs to: the auth uid the repository
  /// stamped on it, falling back to the app uid inside it.
  static String? _ownerOf(Map<String, dynamic> envelope) {
    final owner = (envelope['owner_uid'] ?? envelope['app_user_uid'] ?? '')
        .toString()
        .trim();
    return owner.isEmpty ? null : owner;
  }

  /// The cached envelope for [ownerUid] — and only that account's. With no
  /// uid (Firebase has not restored the session yet on a cold start) the
  /// last owner's slot is read; sign-out clears every slot, so a signed-out
  /// device holds nothing for this to find.
  Future<Map<String, dynamic>?> load({String? ownerUid}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final owner = (ownerUid ?? prefs.getString(_ownerKey) ?? '').trim();
      if (owner.isEmpty) return null;
      final raw = prefs.getString(_keyFor(owner));
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final envelope = Map<String, dynamic>.from(decoded);
      // A slot whose contents name a different account is not this
      // account's profile, whatever key it was found under.
      final storedOwner = _ownerOf(envelope);
      if (storedOwner != null && storedOwner != owner) return null;
      return envelope;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(Map<String, dynamic> envelope) async {
    try {
      final owner = _ownerOf(envelope);
      if (owner == null) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyFor(owner), jsonEncode(envelope));
      await prefs.setString(_ownerKey, owner);
      await prefs.remove(_legacyKey);
    } catch (_) {
      // A copy that cannot be written costs a slow start, not a broken one.
    }
  }

  /// Drops every account's cached profile. Sign-out calls this: nothing one
  /// account left on the device may be drawn for the next.
  Future<void> clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (key == _legacyKey || key.startsWith(_keyPrefix)) {
          await prefs.remove(key);
        }
      }
    } catch (_) {
      // Best effort; the uid-scoped read still refuses another account.
    }
  }

  /// Folds a user row the server just returned (an edit, a new photo, a
  /// frame equip) into the stored envelope, so the next cold start draws
  /// the new cover/frame/photo instead of yesterday's. Keys the row does
  /// not carry keep their stored values; with no stored envelope there is
  /// nothing to fold into and the next full read writes one.
  Future<void> mergeUser(Map<String, dynamic> user, {String? ownerUid}) async {
    if (user.isEmpty) return;
    final stored = await load(ownerUid: ownerUid);
    if (stored == null) return;
    final profile = stored['profile'];
    if (profile is! Map) return;
    final envelope = Map<String, dynamic>.from(profile);
    final storedUser = envelope['user'];
    envelope['user'] = <String, dynamic>{
      if (storedUser is Map) ...Map<String, dynamic>.from(storedUser),
      ...user,
    };
    stored['profile'] = envelope;
    await save(stored);
  }
}
