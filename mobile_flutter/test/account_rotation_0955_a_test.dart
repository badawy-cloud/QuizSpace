// Rotation 09:55 slice A — auth screen audit fixes: structural email
// validation, context-honest error copy, the website-link offer's
// lifetime (busy guard + the address it was earned by), revealed
// passwords hiding on mode switches, and the typed password leaving
// the sheet after a successful sign-in.
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/services/account_security_service.dart';
import 'package:quizspace_mobile/services/onboarding_store.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({this.signInError, this.googleGate})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final String? signInError;
  final Completer<void>? googleGate;
  String? signedInEmail;
  String? resetEmail;
  String? resetErrorCode;

  @override
  Future<void> signIn({required String email, required String password}) async {
    signedInEmail = email;
    if (signInError != null) throw FirebaseAuthException(code: signInError!);
  }

  @override
  Future<void> signInWithGoogle() async {
    if (googleGate != null) await googleGate!.future;
  }

  @override
  Future<void> sendPasswordReset({required String email}) async {
    resetEmail = email;
    if (resetErrorCode != null) {
      throw FirebaseAuthException(code: resetErrorCode!);
    }
  }
}

/// Onboarding already done, so sign-up lands straight on verify.
class _DoneOnboarding extends OnboardingStore {
  const _DoneOnboarding();
  @override
  Future<bool> isDone() async => true;
  @override
  Future<String?> pendingName({String? email}) async => null;
}

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
}

Future<void> _pump(WidgetTester tester, _Stub stub) async {
  tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Scaffold(
      body: AuthScreen(repository: stub, onboardingStore: const _DoneOnboarding()),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 900));
}

Future<void> _fillAndSignIn(WidgetTester tester,
    {String email = 'member@example.com', String password = 'secret123'}) async {
  await tester.enterText(find.byType(TextFormField).at(0), email);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.enterText(find.byType(TextFormField).at(1), password);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(find.text('تسجيل الدخول').last);
  await tester.pump(const Duration(milliseconds: 900));
}

void main() {
  setUpAll(_loadFonts);

  group('qsAuthEmailError', () {
    test('accepts real addresses, plus-tags and subdomains included', () {
      for (final email in [
        'member@example.com',
        'first.last+quiz@mail.example.co.uk',
        '  member@example.com  ',
        'user_name-1@sub-domain.example.org',
      ]) {
        expect(qsAuthEmailError(email), isNull, reason: email);
      }
    });

    test('rejects the shapes the old @-and-dot test waved through', () {
      for (final email in [
        '@.',
        'a b@c.d',
        'a@@example.com',
        'member@example',
        'member@.example.com',
        'member@example..com',
        'member@example.c',
        '.member@example.com',
        'member.@example.com',
        'mem..ber@example.com',
        'member@exam_ple.com',
        'member@-example.com',
        '',
        '   ',
        null,
      ]) {
        expect(qsAuthEmailError(email), isNotNull, reason: '$email');
      }
    });
  });

  group('qsAuthErrorMessage', () {
    test('a Google credential refusal is not a wrong password', () {
      final message =
          qsAuthErrorMessage('invalid-credential', google: true);
      expect(message, isNot(contains('كلمة المرور غير صحيحة')));
      expect(message, contains('Google'));
    });

    test('sign-in keeps the plain credential truth', () {
      expect(qsAuthErrorMessage('invalid-credential'),
          'البريد الإلكتروني أو كلمة المرور غير صحيحة.');
    });

    test('register never blames a password it just created', () {
      expect(qsAuthErrorMessage('user-not-found', register: true),
          isNot(contains('غير صحيحة')));
      expect(qsAuthErrorMessage('email-already-in-use', register: true),
          contains('بدّل إلى تسجيل الدخول'));
    });

    test('server and config refusals do not blame the member data', () {
      for (final code in ['internal-error', 'quota-exceeded']) {
        expect(qsAuthErrorMessage(code), isNot(contains('راجع البيانات')),
            reason: code);
      }
      expect(qsAuthErrorMessage('invalid-api-key'), contains('حدّث التطبيق'));
      expect(qsAuthErrorMessage('credential-already-in-use', google: true),
          contains('مرتبط بحساب تاني'));
      expect(qsAuthErrorMessage('some-future-code', google: true),
          isNot(contains('Firebase')));
    });
  });

  group('qsAuthUnexpectedErrorMessage', () {
    test('surfaces the repository Arabic message verbatim', () {
      expect(
        qsAuthUnexpectedErrorMessage(
            const MobileSessionException('رسالة الخادم بالعربي.'),
            fallback: 'بديل'),
        'رسالة الخادم بالعربي.',
      );
      expect(
        qsAuthUnexpectedErrorMessage(
            const AccountSecurityException('رسالة الأمان.'),
            fallback: 'بديل'),
        'رسالة الأمان.',
      );
    });

    test('unknown failures use the honest fallback, not a connection claim',
        () {
      expect(
          qsAuthUnexpectedErrorMessage(StateError('boom'),
              fallback: 'تعذر الآن. حاول مرة أخرى بعد شوية.'),
          'تعذر الآن. حاول مرة أخرى بعد شوية.');
    });
  });

  test('recovery keeps the sent face for account-state codes only', () {
    expect(qsRecoveryKeepsSentFace('user-not-found'), isTrue);
    expect(qsRecoveryKeepsSentFace('user-disabled'), isTrue);
    expect(qsRecoveryKeepsSentFace('too-many-requests'), isFalse);
    expect(qsRecoveryKeepsSentFace('network-request-failed'), isFalse);
    expect(qsRecoveryKeepsSentFace('invalid-email'), isFalse);
  });

  test('Google unknownError does not blame the connection', () {
    const error =
        GoogleSignInException(code: GoogleSignInExceptionCode.unknownError);
    expect(googleSignInErrorMessage(error), isNot(contains('الإنترنت')));
  });

  testWidgets('editing the email retires the website-link offer',
      (tester) async {
    await _pump(tester, _Stub(signInError: 'invalid-credential'));
    await _fillAndSignIn(tester);
    expect(find.text('اربط حساب الموقع: سجّل بنفس البريد'), findsOneWidget);

    await tester.enterText(
        find.byType(TextFormField).at(0), 'someone-else@example.com');
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('اربط حساب الموقع: سجّل بنفس البريد'), findsNothing);
  });

  testWidgets('the website-link offer cannot switch modes mid-Google',
      (tester) async {
    final gate = Completer<void>();
    await _pump(
        tester, _Stub(signInError: 'invalid-credential', googleGate: gate));
    await _fillAndSignIn(tester);
    expect(find.text('اربط حساب الموقع: سجّل بنفس البريد'), findsOneWidget);

    await tester.tap(find.text('المتابعة باستخدام Google'));
    await tester.pump(const Duration(milliseconds: 500));
    // Google is in flight: the offer is disabled, the form stays sign-in.
    await tester.tap(find.text('اربط حساب الموقع: سجّل بنفس البريد'),
        warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('إنشاء حساب'), findsNothing);

    gate.complete();
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('a successful sign-in clears the typed password',
      (tester) async {
    final stub = _Stub();
    await _pump(tester, stub);
    await _fillAndSignIn(tester, email: '  member@example.com  ');
    // Trimmed on the way to the repository, gone from the sheet after.
    expect(stub.signedInEmail, 'member@example.com');
    final passwordField =
        tester.widget<TextField>(find.byType(TextField).at(1));
    expect(passwordField.controller!.text, isEmpty);
  });

  testWidgets('a revealed password hides again on a mode switch',
      (tester) async {
    await _pump(tester, _Stub());
    await tester.enterText(find.byType(TextFormField).at(1), 'Secret1234');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('إظهار كلمة المرور'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
        tester
            .widget<TextField>(find.byType(TextField).at(1))
            .obscureText,
        isFalse);

    await tester.tap(find.text('حساب جديد'));
    await tester.pump(const Duration(milliseconds: 900));
    final field = tester.widget<TextField>(find.byType(TextField).at(1));
    expect(field.obscureText, isTrue);
    // Register asks the password manager for a new password, sign-in
    // for the existing one; neither field lets the keyboard rewrite it.
    expect(field.autofillHints, [AutofillHints.newPassword]);
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    expect(field.textDirection, TextDirection.ltr);
  });

  testWidgets('recovery refuses a structurally broken email client-side',
      (tester) async {
    final stub = _Stub();
    await _pump(tester, stub);
    await tester.enterText(find.byType(TextFormField).at(0), 'a b@c.d');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('نسيت كلمة المرور؟'));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('إرسال رابط الاستعادة'));
    await tester.pump(const Duration(milliseconds: 900));
    expect(stub.resetEmail, isNull);
    expect(find.textContaining('بريدًا إلكترونيًا صحيحًا'), findsOneWidget);
  });

  testWidgets('a disabled account keeps the recovery sent face',
      (tester) async {
    final stub = _Stub()..resetErrorCode = 'user-disabled';
    await _pump(tester, stub);
    await tester.enterText(
        find.byType(TextFormField).at(0), 'member@example.com');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('نسيت كلمة المرور؟'));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('إرسال رابط الاستعادة'));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('اتبعت رابط الاستعادة'), findsOneWidget);
    expect(find.textContaining('الحساب متوقف'), findsNothing);
  });
}
