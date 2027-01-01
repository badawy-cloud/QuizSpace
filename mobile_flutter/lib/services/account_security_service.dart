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
import 'package:google_sign_in/google_sign_in.dart';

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
    'email-already-in-use' =>
      'البريد ده مستخدم في حساب تاني. جرّب بريدًا مختلفًا.',
    'credential-already-in-use' =>
      'حساب Google ده مرتبط بحساب تاني. اختار حساب Google مختلف أو سجّل بيه مباشرة.',
    'provider-already-linked' => 'طريقة الدخول دي مرتبطة بحسابك بالفعل.',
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

  /// Starts an email change: re-authenticates, then Firebase mails a
  /// verification link to [newEmail]; the address changes only when
  /// that link is tapped. [currentPassword] is required for password
  /// accounts; Google accounts re-authenticate through Google.
  Future<void> changeEmail({
    required String newEmail,
    String? currentPassword,
  });

  /// Adds email+password sign-in to an account that only has Google,
  /// so the member is not locked to one provider.
  Future<void> addPassword({required String newPassword});

  /// Links the Google account the member picks to this account, so
  /// both doors open the same account (the auth screen already
  /// promises this after an account-exists refusal).
  Future<void> linkGoogle();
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
      // Never leave the unverified session this call created
      // standing: the server refuses it and the shell would only show
      // errors. But a failed sign-in created nothing — signing out
      // then would end whatever session already existed.
      if (user != null) {
        try {
          await firebase.FirebaseAuth.instance.signOut();
        } catch (_) {}
      }
    }
  }

  static bool _googleInitialized = false;

  Future<firebase.AuthCredential> _googleCredential() async {
    if (!_googleInitialized) {
      const defined = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');
      final serverClientId = defined.isEmpty
          ? '14310881484-jf8mf8hj33boe7jmc0lajp4fbi74nh12.apps.googleusercontent.com'
          : defined;
      await GoogleSignIn.instance.initialize(serverClientId: serverClientId);
      _googleInitialized = true;
    }
    final googleUser = await GoogleSignIn.instance.authenticate();
    final idToken = googleUser.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw const AccountSecurityException(
          'Google ما رجّعش رمز التحقق. حدّث التطبيق وحاول مرة أخرى.');
    }
    return firebase.GoogleAuthProvider.credential(idToken: idToken);
  }

  Future<firebase.User> _reauthenticated({
    String? currentPassword,
    required String fallback,
  }) async {
    final user = _user;
    if (user == null) {
      throw const AccountSecurityException(
          'مفيش جلسة دخول نشطة. سجّل دخولك الأول ثم حاول مرة أخرى.');
    }
    try {
      if (currentPassword != null && currentPassword.isNotEmpty) {
        final email = user.email;
        if (email == null || email.isEmpty) {
          throw const AccountSecurityException(
              'تعذر التأكد من حسابك دلوقتي. سجّل دخولك من جديد وحاول مرة أخرى.');
        }
        await user.reauthenticateWithCredential(
          firebase.EmailAuthProvider.credential(
              email: email, password: currentPassword),
        );
      } else if (user.providerData
          .any((info) => info.providerId == 'google.com')) {
        await user.reauthenticateWithCredential(await _googleCredential());
      } else {
        throw const AccountSecurityException(
            'اكتب كلمة المرور الحالية للتأكد إنك صاحب الحساب.');
      }
    } on AccountSecurityException {
      rethrow;
    } on firebase.FirebaseAuthException catch (error) {
      throw AccountSecurityException(
          accountSecurityErrorMessage(error.code, fallback: fallback));
    } on GoogleSignInException {
      throw const AccountSecurityException(
          'اتلغى اختيار حساب Google أو تعذر فتحه. حاول مرة أخرى.');
    } catch (_) {
      throw AccountSecurityException(fallback);
    }
    return user;
  }

  @override
  Future<void> changeEmail({
    required String newEmail,
    String? currentPassword,
  }) async {
    final email = newEmail.trim();
    if (!email.contains('@') || !email.contains('.')) {
      throw const AccountSecurityException(
          'اكتب بريدًا إلكترونيًا صحيحًا، زي name@example.com');
    }
    final user = await _reauthenticated(
      currentPassword: currentPassword,
      fallback: 'تعذر تغيير البريد الآن. راجع البيانات وحاول مرة أخرى.',
    );
    if (email.toLowerCase() == (user.email ?? '').toLowerCase()) {
      throw const AccountSecurityException(
          'ده بريدك الحالي بالفعل. اكتب بريدًا مختلفًا.');
    }
    try {
      // The address changes only when the link mailed to the new
      // address is tapped; until then the old email keeps working.
      await user.verifyBeforeUpdateEmail(email);
    } on firebase.FirebaseAuthException catch (error) {
      throw AccountSecurityException(accountSecurityErrorMessage(
        error.code,
        fallback: 'تعذر تغيير البريد الآن. راجع البيانات وحاول مرة أخرى.',
      ));
    } catch (_) {
      throw const AccountSecurityException(
          'تعذر تغيير البريد الآن. راجع اتصالك وحاول مرة أخرى.');
    }
  }

  @override
  Future<void> addPassword({required String newPassword}) async {
    final user = _user;
    final email = user?.email;
    if (user == null || email == null || email.isEmpty) {
      throw const AccountSecurityException(
          'مفيش جلسة دخول نشطة ببريد. سجّل دخولك الأول ثم حاول مرة أخرى.');
    }
    Future<void> link() => user.linkWithCredential(
          firebase.EmailAuthProvider.credential(
              email: email, password: newPassword),
        );
    try {
      await link();
    } on firebase.FirebaseAuthException catch (error) {
      if (error.code != 'requires-recent-login') {
        throw AccountSecurityException(accountSecurityErrorMessage(
          error.code,
          fallback: 'تعذر إضافة كلمة المرور الآن. حاول مرة أخرى.',
        ));
      }
      // Stale session: prove it is really the owner, then link.
      await _reauthenticated(
        fallback: 'تعذر إضافة كلمة المرور الآن. حاول مرة أخرى.',
      );
      try {
        await link();
      } on firebase.FirebaseAuthException catch (retryError) {
        throw AccountSecurityException(accountSecurityErrorMessage(
          retryError.code,
          fallback: 'تعذر إضافة كلمة المرور الآن. حاول مرة أخرى.',
        ));
      }
    } catch (_) {
      throw const AccountSecurityException(
          'تعذر إضافة كلمة المرور الآن. راجع اتصالك وحاول مرة أخرى.');
    }
  }

  @override
  Future<void> linkGoogle() async {
    final user = _user;
    if (user == null) {
      throw const AccountSecurityException(
          'مفيش جلسة دخول نشطة. سجّل دخولك الأول ثم حاول مرة أخرى.');
    }
    try {
      await user.linkWithCredential(await _googleCredential());
    } on AccountSecurityException {
      rethrow;
    } on firebase.FirebaseAuthException catch (error) {
      throw AccountSecurityException(accountSecurityErrorMessage(
        error.code,
        fallback: 'تعذر ربط حساب Google الآن. حاول مرة أخرى.',
      ));
    } on GoogleSignInException {
      throw const AccountSecurityException(
          'اتلغى اختيار حساب Google أو تعذر فتحه. حاول مرة أخرى.');
    } catch (_) {
      throw const AccountSecurityException(
          'تعذر ربط حساب Google الآن. راجع اتصالك وحاول مرة أخرى.');
    }
  }
}
