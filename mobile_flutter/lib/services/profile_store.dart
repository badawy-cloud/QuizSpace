import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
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

  /// Every operation runs one at a time, in the order it was asked
  /// for. A save and sign-out's clearAll used to interleave their
  /// preference writes, so the save's slot (or its last-owner stamp)
  /// could land after the clear that was meant to drop it.
  static Future<void> _chain = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() operation) {
    final run = _chain.then((_) => operation());
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Whether an envelope stamped with auth uid [ownerUid] may be
  /// written now. A profile read that was still in flight when its
  /// account signed out (or the next account signed in) used to save
  /// on landing: the cleared cache resurrected, and the last-owner
  /// stamp pointed at the signed-out account. The envelope is only
  /// filed while its owner is the signed-in account. Before Firebase
  /// is ready (cold start, tests) there is no session to compare
  /// against, and the write proceeds as it always did.
  static bool _ownerMaySave(String ownerUid) {
    try {
      return firebase.FirebaseAuth.instance.currentUser?.uid == ownerUid;
    } catch (_) {
      return true;
    }
  }

  /// One id value as a usable string, or null. Only scalars count: an
  /// empty stamp, a bool, or a nested map/list from a malformed payload
  /// is no id at all — stringifying it used to file the envelope under
  /// a garbage key («{...}», «true»), and an empty `owner_uid` shadowed
  /// a perfectly good `app_user_uid` behind it, dropping the save and
  /// blinding the load-time owner check.
  static String? _idValue(Object? value) {
    if (value is! String && value is! num) return null;
    final id = value.toString().trim();
    return id.isEmpty ? null : id;
  }

  /// The first usable id among [keys] in [map], in order.
  static String? _firstId(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final id = _idValue(map[key]);
      if (id != null) return id;
    }
    return null;
  }

  /// The account a stored envelope belongs to: the auth uid the repository
  /// stamped on it, falling back to the app uid inside it.
  static String? _ownerOf(Map<String, dynamic> envelope) =>
      _firstId(envelope, const ['owner_uid', 'app_user_uid']);

  /// The cached envelope for [ownerUid] — and only that account's. With no
  /// uid (Firebase has not restored the session yet on a cold start) the
  /// last owner's slot is read; sign-out clears every slot, so a signed-out
  /// device holds nothing for this to find.
  Future<Map<String, dynamic>?> load({String? ownerUid}) =>
      _serialized(() => _load(ownerUid: ownerUid));

  Future<Map<String, dynamic>?> _load({String? ownerUid}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var owner = (ownerUid ?? '').trim();
      if (owner.isEmpty) {
        // Last-owner fallback, only while no account is known to be
        // signed in: if Firebase already has a user and it is not
        // the last owner, serving that slot would draw the previous
        // account's profile for this one. Before Firebase is ready
        // (cold start, tests) there is no session to compare against
        // and the cached copy still draws, as before.
        final stamped = prefs.get(_ownerKey);
        owner = stamped is String ? stamped.trim() : '';
        try {
          final signedIn = firebase.FirebaseAuth.instance.currentUser?.uid;
          if (signedIn != null && signedIn.isNotEmpty && signedIn != owner) {
            return null;
          }
        } catch (_) {
          // No Firebase yet: the fallback stands.
        }
      }
      if (owner.isEmpty) return null;
      final storedRaw = prefs.get(_keyFor(owner));
      final raw = storedRaw is String ? storedRaw : null;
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

  Future<void> save(Map<String, dynamic> envelope) =>
      _serialized(() => _save(envelope));

  Future<void> _save(Map<String, dynamic> envelope) async {
    try {
      final owner = _ownerOf(envelope);
      if (owner == null) return;
      // Only an explicit auth-uid stamp can be compared with the
      // session; an app-uid-only envelope (legacy shape, test seeds)
      // has nothing to compare and saves as before.
      final authOwner = _idValue(envelope['owner_uid']) ?? '';
      if (authOwner.isNotEmpty && !_ownerMaySave(authOwner)) return;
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
  Future<void> clearAll() => _serialized(_clearAll);

  Future<void> _clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (key == _legacyKey || key.startsWith(_keyPrefix)) {
          // Per key: one removal failing must not spare the remaining
          // accounts' slots on a sign-out.
          try {
            await prefs.remove(key);
          } catch (_) {}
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
  Future<void> mergeUser(Map<String, dynamic> user, {String? ownerUid}) =>
      _serialized(() => _mergeUser(user, ownerUid: ownerUid));

  Future<void> _mergeUser(Map<String, dynamic> user, {String? ownerUid}) async {
    if (user.isEmpty) return;
    final stored = await _load(ownerUid: ownerUid);
    if (stored == null) return;
    // A row naming a different account (a response that landed after an
    // account switch, a server mix-up) must not fold its plan, role or
    // photo into this account's cached envelope. A row with no id, or a
    // stored envelope with none to compare, merges as before.
    // An empty/malformed `uid` must not shadow a real `id` behind it:
    // `{'uid': '', 'id': 'app-b'}` used to read as id-less and fold
    // another account's row straight into this cache.
    final rowUid = _firstId(user, const ['uid', 'id']) ?? '';
    final storedProfile = stored['profile'];
    final storedUserRow = storedProfile is Map ? storedProfile['user'] : null;
    final storedUid = _idValue(stored['app_user_uid']) ??
        (storedUserRow is Map
            ? _firstId(storedUserRow, const ['uid', 'id'])
            : null) ??
        '';
    if (rowUid.isNotEmpty && storedUid.isNotEmpty && rowUid != storedUid) {
      return;
    }
    final profile = stored['profile'];
    if (profile is! Map) return;
    final envelope = Map<String, dynamic>.from(profile);
    final storedUser = envelope['user'];
    // The row's own empty/malformed id keys never overwrite the stored
    // identity: a merged `uid: ''` would blind every later merge check
    // that reads the user row.
    final row = Map<String, dynamic>.from(user);
    for (final key in const ['uid', 'id']) {
      if (row.containsKey(key) && _idValue(row[key]) == null) {
        row.remove(key);
      }
    }
    envelope['user'] = <String, dynamic>{
      if (storedUser is Map) ...Map<String, dynamic>.from(storedUser),
      ...row,
    };
    stored['profile'] = envelope;
    await _save(stored);
  }
}
