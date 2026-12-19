// Account security on Firebase Auth, client-side only — the app has no
// Supabase session, so everything here talks to the same Firebase user
// the repository signed in (PARITY-BACKEND-MAP §5.4: change password =
// reauthenticate + updatePassword, no Edge).
//
// The password policy mirrors the web's `src/lib/passwordPolicy.ts`
// exactly (10+ chars, lowercase, uppercase, digit) so a password the
// app accepts is one the website accepts, and the checklist wording
// matches `passwordRequirementMessage('ar')`.
import 'package:firebase_auth/firebase_auth.dart' as firebase;

/// Minimum length from the web policy (`PASSWORD_MIN_LENGTH`).
const int qsPasswordMinLength = 10;

/// The web requirement line, verbatim.
const String qsPasswordRequirementMessage =
    'استخدم 10 أحرف على الأقل، مع حرف صغير وحرف كبير ورقم واحد.';

enum QsPasswordRule { length, lowercase, uppercase, number }

extension QsPasswordRuleLabel on QsPasswordRule {
  String get label => switch (this) {
        QsPasswordRule.length => '10 أحرف على الأقل',
        QsPasswordRule.lowercase => 'حرف صغير (a-z)',
        QsPasswordRule.uppercase => 'حرف كبير (A-Z)',
        QsPasswordRule.number => 'رقم واحد على الأقل',
      };
}

/// Rules [password] still fails, in the web's order. Empty = strong.
List<QsPasswordRule> qsPasswordRuleFailures(String password) {
  final failures = <QsPasswordRule>[];
  if (password.length < qsPasswordMinLength) {
    failures.add(QsPasswordRule.length);
  }
  if (!RegExp(r'[a-z]').hasMatch(password)) {
    failures.add(QsPasswordRule.lowercase);
  }
  if (!RegExp(r'[A-Z]').hasMatch(password)) {
    failures.add(QsPasswordRule.uppercase);
  }
  if (!RegExp(r'\d').hasMatch(password)) {
    failures.add(QsPasswordRule.number);
  }
  return failures;
}

bool qsIsStrongPassword(String password) =>
    qsPasswordRuleFailures(password).isEmpty;

/// Arabic name for a Firebase provider id, as shown in settings.
String qsProviderLabel(String providerId) => switch (providerId) {
      'password' => 'البريد وكلمة المرور',
      'google.com' => 'Google',
      'apple.com' => 'Apple',
      'facebook.com' => 'Facebook',
      'phone' => 'رقم الهاتف',
      _ => providerId,
    };

/// What settings can honestly show about the signed-in account.
class AccountSecurityInfo {
  const AccountSecurityInfo({
    required this.email,
    required this.emailVerified,
    required this.providerIds,
  });

  final String? email;
  final bool emailVerified;

  /// Firebase provider ids, e.g. `password`, `google.com`.
  final List<String> providerIds;

  bool get hasPassword => providerIds.contains('password');
  bool get googleOnly => !hasPassword && providerIds.contains('google.com');
}

/// An account-security failure with the Arabic line to show the member.
class AccountSecurityException implements Exception {
  const AccountSecurityException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Arabic copy for the Firebase codes these flows can hit. Unknown codes
/// fall back to [fallback] rather than leaking an English SDK message.
String accountSecurityErrorMessage(String code, {required String fallback}) {
  return switch (code) {
    'wrong-password' ||
    'invalid-credential' =>
      'كلمة المرور الحالية غير صحيحة. راجعها وحاول مرة أخرى.',
    'weak-password' => qsPasswordRequirementMessage,
    'requires-recent-login' =>
      'لأمان حسابك، سجّل خروجك وادخل مرة أخرى ثم غيّر كلمة المرور.',
    'network-request-failed' =>
      'مفيش اتصال بالإنترنت. راجع الشبكة وحاول مرة أخرى.',
    'too-many-requests' =>
      'محاولات كثيرة في وقت قصير. استنى شوية وحاول مرة أخرى.',
    'user-not-found' ||
    'user-disabled' =>
      'الحساب غير متاح حاليًا. تواصل مع الدعم من صفحة الدعم الفني.',
    'invalid-email' => 'اكتب بريدًا إلكترونيًا صحيحًا، زي name@example.com',
    'email-already-in-use' => 'البريد مسجّل بالفعل. بدّل إلى تسجيل الدخول.',
    _ => fallback,
  };
}

/// The account-security operations the auth and settings screens need.
/// An interface so widget tests drive fakes instead of Firebase.
abstract interface class AccountSecurityService {
  /// The signed-in account, or null when there is none / Firebase is
  /// not ready. Never throws: settings degrades to an honest note.
  Future<AccountSecurityInfo?> snapshot();

  /// Re-authenticates with [currentPassword], then sets [newPassword].
  /// Throws [AccountSecurityException] with Arabic copy on failure.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  });

  /// Sends a fresh verification email to the signed-in user.
  Future<void> resendVerification();

  /// Reloads the signed-in user and reports the verified flag after.
  Future<bool> refreshEmailVerified();

  /// Resends verification for an account that is not signed in (the
  /// post-sign-up step: the repository signs the new user out until
  /// the email is verified, and the server refuses unverified
  /// sessions). Firebase only sends verification mail for a signed-in
  /// user, so this signs in with the credentials just typed, sends,
  /// and signs straight back out — the same transient session the
  /// repository's own unverified sign-in check already creates.
  Future<void> resendVerificationForCredentials({
    required String email,
    required String password,
  });
}

class FirebaseAccountSecurityService implements AccountSecurityService {
  const FirebaseAccountSecurityService();

  firebase.User? get _user {
    try {
      return firebase.FirebaseAuth.instance.currentUser;
    } catch (_) {
      // Firebase not initialised (widget tests, early boot): no account
      // to describe, and settings must not crash over it.
      return null;
    }
  }

  AccountSecurityInfo? _infoOf(firebase.User? user) {
    if (user == null) return null;
    return AccountSecurityInfo(
      email: user.email,
      emailVerified: user.emailVerified,
      providerIds: [
        for (final info in user.providerData) info.providerId,
      ],
    );
  }

  @override
  Future<AccountSecurityInfo?> snapshot() async => _infoOf(_user);

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = _user;
    final email = user?.email;
    if (user == null || email == null || email.isEmpty) {
      throw const AccountSecurityException(
          'مفيش جلسة دخول نشطة. سجّل دخولك الأول ثم غيّر كلمة المرور.');
    }
    try {
      final credential = firebase.EmailAuthProvider.credential(
        email: email,
        password: currentPassword,
      );
      await user.reauthenticateWithCredential(credential);
      await user.updatePassword(newPassword);
    } on firebase.FirebaseAuthException catch (error) {
      throw AccountSecurityException(accountSecurityErrorMessage(
        error.code,
        fallback: 'تعذر تغيير كلمة المرور الآن. راجع البيانات وحاول مرة أخرى.',
      ));
    } catch (_) {
      throw const AccountSecurityException(
          'تعذر تغيير كلمة المرور الآن. راجع اتصالك وحاول مرة أخرى.');
    }
  }

  @override
  Future<void> resendVerification() async {
    final user = _user;
    if (user == null) {
      throw const AccountSecurityException(
          'مفيش جلسة دخول نشطة. سجّل دخولك الأول ثم اطلب رسالة التأكيد.');
    }
    try {
      await user.sendEmailVerification();
    } on firebase.FirebaseAuthException catch (error) {
      throw AccountSecurityException(accountSecurityErrorMessage(
        error.code,
        fallback: 'تعذر إرسال رسالة التأكيد الآن. حاول مرة أخرى بعد شوية.',
      ));
    } catch (_) {
      throw const AccountSecurityException(
          'تعذر إرسال رسالة التأكيد الآن. راجع اتصالك وحاول مرة أخرى.');
    }
  }

  @override
  Future<bool> refreshEmailVerified() async {
    final user = _user;
    if (user == null) return false;
    try {
      await user.reload();
    } on firebase.FirebaseAuthException catch (error) {
      throw AccountSecurityException(accountSecurityErrorMessage(
        error.code,
        fallback: 'تعذر تحديث حالة التأكيد الآن. حاول مرة أخرى.',
      ));
    } catch (_) {
      throw const AccountSecurityException(
          'تعذر تحديث حالة التأكيد الآن. راجع اتصالك وحاول مرة أخرى.');
    }
    return _user?.emailVerified ?? false;
  }

  @override
  Future<void> resendVerificationForCredentials({
    required String email,
    required String password,
  }) async {
    firebase.User? user;
    try {
      final credential =
          await firebase.FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      user = credential.user;
      if (user == null) {
        throw const AccountSecurityException(
            'تعذر إرسال رسالة التأكيد الآن. حاول مرة أخرى.');
      }
      if (user.emailVerified) {
        throw const AccountSecurityException(
            'بريدك مؤكّد بالفعل. سجّل دخولك على طول.');
      }
      await user.sendEmailVerification();
    } on AccountSecurityException {
      rethrow;
    } on firebase.FirebaseAuthException catch (error) {
      throw AccountSecurityException(accountSecurityErrorMessage(
        error.code,
        fallback: 'تعذر إرسال رسالة التأكيد الآن. حاول مرة أخرى بعد شوية.',
      ));
    } catch (_) {
      throw const AccountSecurityException(
          'تعذر إرسال رسالة التأكيد الآن. راجع اتصالك وحاول مرة أخرى.');
    } finally {
      // Never leave the unverified session standing: the server
      // refuses it and the shell would only show errors.
      try {
        await firebase.FirebaseAuth.instance.signOut();
      } catch (_) {}
    }
  }
}
