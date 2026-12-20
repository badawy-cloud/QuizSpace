// A member who signed up on the website and cannot get in: the app says what is
// true, and offers the one route that works. A member who mistyped is not sent
// to sign up again.
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({required this.signInError, this.signUpError})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final String? signInError;
  final String? signUpError;
  String? signedUpEmail;

  @override
  Future<void> signIn({required String email, required String password}) async {
    if (signInError != null) throw FirebaseAuthException(code: signInError!);
  }

  @override
  Future<void> signUp({required String email, required String password}) async {
    if (signUpError != null) throw FirebaseAuthException(code: signUpError!);
    signedUpEmail = email;
  }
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

Future<void> _pump(WidgetTester tester, _Stub stub, {bool dark = false}) async {
  tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: dark ? QsTheme.dark() : QsTheme.light(),
    home: Scaffold(body: AuthScreen(repository: stub)),
  ));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _signIn(WidgetTester tester) async {
  await tester.enterText(find.byType(TextFormField).at(0), 'member@example.com');
  await tester.pump(const Duration(milliseconds: 200));
  await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(find.text('تسجيل الدخول').last);
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('a rejected sign-in keeps the honest error and offers the website route',
      (tester) async {
    await _pump(tester, _Stub(signInError: 'invalid-credential'));
    await _signIn(tester);

    // The plain truth first: the password as typed does not work here.
    expect(find.text('البريد الإلكتروني أو كلمة المرور غير صحيحة.'), findsOneWidget);
    // Then the condition that actually explains it for a website member.
    expect(find.textContaining('لو حسابك اتعمل على الموقع'), findsOneWidget);
    expect(find.text('اربط حساب الموقع: سجّل بنفس البريد'), findsOneWidget);
  });

  testWidgets('the route opens sign-up with the email already there',
      (tester) async {
    await _pump(tester, _Stub(signInError: 'invalid-credential'));
    await _signIn(tester);

    // The card grows to fit the offer (AnimatedSize); let it settle so
    // the link is inside the card's hit area, as a reader would.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('اربط حساب الموقع: سجّل بنفس البريد'));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('إنشاء حساب'), findsWidgets);
    expect(find.text('member@example.com'), findsOneWidget,
        reason: 'the email they typed must not be thrown away');
    // The offer is gone once it has been taken.
    expect(find.text('اربط حساب الموقع: سجّل بنفس البريد'), findsNothing);
  });

  testWidgets('a failed sign-up does not point at the website route',
      (tester) async {
    await _pump(tester, _Stub(signInError: null, signUpError: 'email-already-in-use'));
    // Move to the sign-up tab with the screen's own switcher. (Tapping the
    // already-lit segment is not a mode change any more.)
    await tester.tap(find.text('حساب جديد'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextFormField).at(0), 'member@example.com');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextFormField).at(1), 'Secret1234');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('إنشاء حساب').last);
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('البريد مسجّل بالفعل. بدّل إلى تسجيل الدخول.'), findsOneWidget);
    expect(find.text('اربط حساب الموقع: سجّل بنفس البريد'), findsNothing);
  });

  testWidgets('the offer reads on the dark tab too', (tester) async {
    await _pump(tester, _Stub(signInError: 'invalid-credential'), dark: true);
    await _signIn(tester);
    expect(find.text('اربط حساب الموقع: سجّل بنفس البريد'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
