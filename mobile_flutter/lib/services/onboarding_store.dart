// Post-register onboarding, kept on the device.
//
// The web modal (`PostRegisterOnboardingModal`) captures display name,
// gender and birthdate and saves them through `saveUserProfile`
// (users.gender / birthdate / onboarded). The app's existing profile
// update (`QuizSpaceRepository.updateOwnProfile`, Edge
// `update_profile`) carries name/bio/location/photo/cover/frame only —
// there is no gender/birthdate/onboarded field to write to, and at
// sign-up time there is not even a session yet (the new account is
// signed out until its email is verified, and the server refuses
// unverified sessions).
//
// So: the sheet shows once after a fresh sign-up (local flag, like the
// web's `quiz_profile_onboarded_<uid>` localStorage key), everything
// is stored locally, and the display name is marked pending so the
// first verified session applies it through the existing profile
// update. Gender/birthdate now have account fields (Edge update_profile
// carries them, with onboarded): «تخصيص الملف» prefills the local
// answers, saves them to the account, then clears the device copy —
// they are never silently dropped, and never claimed as saved before
// that save lands.
import 'package:shared_preferences/shared_preferences.dart';

/// What the onboarding sheet captured. Gender is `male`/`female`
/// (the web's values) or empty; birthdate is `yyyy-mm-dd` or empty.
class OnboardingAnswers {
  const OnboardingAnswers({
    this.name = '',
    this.gender = '',
    this.birthdate = '',
    this.email = '',
  });

  final String name;
  final String gender;
  final String birthdate;

  /// The sign-up email these answers belong to. They are captured
  /// while signed out (email not yet verified), so without the stamp
  /// they applied to whoever signed in next on a shared phone —
  /// renaming that account to the previous sign-up's name.
  final String email;
}

String _normalizeEmail(String? email) => (email ?? '').trim().toLowerCase();

class OnboardingStore {
  const OnboardingStore();

  static const _doneKey = 'qs_onboarding_done';
  static const _nameKey = 'qs_onboarding_name';
  static const _genderKey = 'qs_onboarding_gender';
  static const _birthdateKey = 'qs_onboarding_birthdate';
  static const _pendingNameKey = 'qs_onboarding_pending_name';
  static const _emailKey = 'qs_onboarding_email';

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  /// True once the sheet was saved or skipped on this device.
  Future<bool> isDone() async => (await _prefs())?.getBool(_doneKey) ?? false;

  /// Records the answers locally and marks the sheet done. A non-empty
  /// name also becomes the pending display name for the first verified
  /// session to apply to the account.
  Future<void> save(OnboardingAnswers answers) async {
    final prefs = await _prefs();
    if (prefs == null) return;
    await prefs.setBool(_doneKey, true);
    await prefs.setString(_emailKey, _normalizeEmail(answers.email));
    await prefs.setString(_nameKey, answers.name.trim());
    await prefs.setString(_genderKey, answers.gender);
    await prefs.setString(_birthdateKey, answers.birthdate);
    if (answers.name.trim().isNotEmpty) {
      await prefs.setString(_pendingNameKey, answers.name.trim());
    } else {
      // No name this time means no pending name: leaving an earlier
      // capture's pending name in place re-stamped it with this
      // save's email above, so it would rename this account to the
      // previous sign-up's name on its first verified session.
      await prefs.remove(_pendingNameKey);
    }
  }

  /// Skipping is a decision too: the sheet does not come back.
  Future<void> skip() async {
    final prefs = await _prefs();
    await prefs?.setBool(_doneKey, true);
  }

  Future<OnboardingAnswers> answers() async {
    final prefs = await _prefs();
    return OnboardingAnswers(
      name: prefs?.getString(_nameKey) ?? '',
      gender: prefs?.getString(_genderKey) ?? '',
      birthdate: prefs?.getString(_birthdateKey) ?? '',
      email: prefs?.getString(_emailKey) ?? '',
    );
  }

  /// Answers for [email] only. A mismatch means they belong to a
  /// different sign-up on this device: they are dropped, never
  /// applied. Legacy answers captured before the stamp existed carry
  /// no email and are honoured once, as before.
  Future<OnboardingAnswers> answersFor(String? email) async {
    final stored = await answers();
    if (stored.email.isEmpty) return stored;
    if (stored.email == _normalizeEmail(email)) return stored;
    await clearAnswers();
    return const OnboardingAnswers();
  }

  /// The display name still waiting for a verified session, if any.
  /// When [email] is given and the answers were stamped for a
  /// different sign-up, the pending name is dropped instead of
  /// renaming the wrong account.
  Future<String?> pendingName({String? email}) async {
    final prefs = await _prefs();
    final stamped = prefs?.getString(_emailKey) ?? '';
    if (email != null &&
        stamped.isNotEmpty &&
        stamped != _normalizeEmail(email)) {
      await clearAnswers();
      return null;
    }
    final name = prefs?.getString(_pendingNameKey)?.trim();
    return (name == null || name.isEmpty) ? null : name;
  }

  Future<void> clearPendingName() async {
    await (await _prefs())?.remove(_pendingNameKey);
  }

  /// Drops everything, done flag included. Sign-out calls this so the next
  /// account on this device is asked its own questions and never inherits
  /// the previous account's name, gender or birthdate.
  Future<void> clearAll() async {
    final prefs = await _prefs();
    await prefs?.remove(_doneKey);
    await prefs?.remove(_nameKey);
    await prefs?.remove(_genderKey);
    await prefs?.remove(_birthdateKey);
    await prefs?.remove(_pendingNameKey);
    await prefs?.remove(_emailKey);
  }

  /// Drops the captured answers once they live on the account (the
  /// customization screen saved them through update_profile). The done
  /// flag stays: the sheet does not come back.
  Future<void> clearAnswers() async {
    final prefs = await _prefs();
    await prefs?.remove(_nameKey);
    await prefs?.remove(_genderKey);
    await prefs?.remove(_birthdateKey);
    await prefs?.remove(_pendingNameKey);
    await prefs?.remove(_emailKey);
  }
}
