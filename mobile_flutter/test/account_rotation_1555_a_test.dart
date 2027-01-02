// Account rotation 15:55 slice A — auth screen + profile store:
// empty/malformed id stamps shadowing real ids (dropped saves, blind
// owner checks, cross-account merges), the pending auth notice
// replaying on a later fresh screen / landing on the register form,
// password clear after the shell disposed the screen, the onboarding
// pending name writing without a proven owner session or clearing a
// re-captured slot, and email shapes Firebase would refuse downstream.
import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/services/onboarding_store.dart';
import 'package:quizspace_mobile/services/profile_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUser implements firebase.User {
  _FakeUser(this.uid, this.email);

  @override
  final String uid;

  @override
  final String? email;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubRepo extends QuizSpaceRepository {
  _StubRepo()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  MobileAuthNotice? pendingNotice;
  _FakeUser? user;
  String? signInErrorCode;
  void Function()? onUpdateProfile;
  int updateCalls = 0;

  @override
  firebase.User? get currentUser => user;

  @override
  MobileAuthNotice? takePendingAuthNotice() {
    final notice = pendingNotice;
    pendingNotice = null;
    return notice;
  }

  @override
  Future<void> signIn({required String email, required String password}) async {
    if (signInErrorCode == 'email-not-verified') {
      pendingNotice = MobileAuthNotice(
        email: email,
        message: 'الحساب غير مؤكّد.',
        kind: MobileAuthNoticeKind.error,
      );
      throw firebase.FirebaseAuthException(code: 'email-not-verified');
    }
  }

  @override
  Future<void> signUp({required String email, required String password}) async {
    pendingNotice = MobileAuthNotice(
      email: email,
      message: 'تم إرسال رسالة تأكيدية للحساب.',
      kind: MobileAuthNoticeKind.success,
    );
  }

  @override
  Future<Map<String, dynamic>> updateOwnProfile({
    String? name,
    String? customId,
    String? bio,
    String? location,
    String? photoUrl,
    String? coverUrl,
    String? activeFrameId,
    String? activeQuizFrameId,
    String? gender,
    String? birthdate,
    bool? onboarded,
    bool? socialVisible,
  }) async {
    updateCalls++;
    onUpdateProfile?.call();
    return {'name': name};
  }
}

class _FakeOnboarding extends OnboardingStore {
  _FakeOnboarding({this.name});

  String? name;
  Completer<String?>? nameGate;
  int clearCalls = 0;

  @override
  Future<bool> isDone() async => true;

  @override
  Future<String?> pendingName({String? email}) async {
    if (nameGate != null) return nameGate!.future;
    return name;
  }

  @override
  Future<void> clearPendingName() async {
    clearCalls++;
    name = null;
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

Future<void> _pump(
    WidgetTester tester, _StubRepo repo, _FakeOnboarding onboarding) async {
  tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Scaffold(
      body: AuthScreen(repository: repo, onboardingStore: onboarding),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 900));
}

Future<void> _fill(WidgetTester tester,
    {String email = 'member@example.com',
    String password = 'Secret123!'}) async {
  await tester.enterText(find.byType(TextFormField).at(0), email);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.enterText(find.byType(TextFormField).at(1), password);
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ProfileStore malformed id stamps', () {
    Map<String, dynamic> envelope(Object? ownerUid, String appUid) => {
          'owner_uid': ownerUid,
          'app_user_uid': appUid,
          'profile': {
            'user': {'uid': appUid, 'name': 'A', 'plan': 'free'},
          },
        };

    test('empty owner_uid falls back to app_user_uid instead of dropping',
        () async {
      const store = ProfileStore();
      await store.save(envelope('', 'app-a'));
      expect(await store.load(ownerUid: 'app-a'), isNotNull);
      expect(await store.load(ownerUid: 'app-b'), isNull);
    });

    test('bool/map owner_uid is no stamp, not a garbage slot key', () async {
      const store = ProfileStore();
      await store.save(envelope(true, 'app-a'));
      await store.save(envelope({'x': 1}, 'app-b'));
      expect(await store.load(ownerUid: 'app-a'), isNotNull);
      expect(await store.load(ownerUid: 'app-b'), isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => k.contains('{')), isEmpty);
      expect(prefs.getKeys(), isNot(contains('profile_envelope_v2_true')));
    });

    test('slot contents naming another account are refused on load',
        () async {
      SharedPreferences.setMockInitialValues({
        'profile_envelope_v2_uid-a':
            jsonEncode(envelope('', 'app-b')),
      });
      const store = ProfileStore();
      expect(await store.load(ownerUid: 'uid-a'), isNull);
    });

    test('merge row with empty uid but foreign id does not fold in',
        () async {
      const store = ProfileStore();
      await store.save(envelope('uid-a', 'app-a'));
      await store.mergeUser(
        {'uid': '', 'id': 'app-b', 'name': 'B', 'plan': 'diamond'},
        ownerUid: 'uid-a',
      );
      await store.mergeUser(
        {
          'uid': {'bad': 1},
          'id': 'app-b',
          'name': 'B2',
        },
        ownerUid: 'uid-a',
      );
      final loaded = await store.load(ownerUid: 'uid-a');
      final user = (loaded!['profile'] as Map)['user'] as Map;
      expect(user['name'], 'A');
      expect(user['plan'], 'free');
    });

    test('merge row empty uid merges without wiping stored identity',
        () async {
      const store = ProfileStore();
      await store.save(envelope('uid-a', 'app-a'));
      await store.mergeUser({'uid': '', 'name': 'A2'}, ownerUid: 'uid-a');
      final loaded = await store.load(ownerUid: 'uid-a');
      final user = (loaded!['profile'] as Map)['user'] as Map;
      expect(user['name'], 'A2');
      expect(user['uid'], 'app-a');
    });
  });

  group('qsAuthEmailError downstream-refused shapes', () {
    test('rejects symbol domains, numeric TLDs, quoted locals, invisibles',
        () {
      for (final email in [
        'member@exa\$mple.com',
        'member@123.456',
        'mem"ber@example.com',
        'member\u200B@example.com',
        'member@${'a' * 64}.com',
        'member@example.c_m',
      ]) {
        expect(qsAuthEmailError(email), isNotNull, reason: email);
      }
    });

    test('still accepts plus-tags, subdomains and unicode domains', () {
      for (final email in [
        'first.last+quiz@mail.example.co.uk',
        'member@مثال.com',
        'user_name-1@sub-domain.example.org',
      ]) {
        expect(qsAuthEmailError(email), isNull, reason: email);
      }
    });
  });

  group('pending auth notice', () {
    testWidgets('success notice lands on sign-in, not the register form',
        (tester) async {
      final repo = _StubRepo()
        ..pendingNotice = const MobileAuthNotice(
          email: 'member@example.com',
          message: 'تم إرسال رسالة تأكيدية للحساب.',
          kind: MobileAuthNoticeKind.success,
        );
      await _pump(tester, repo, _FakeOnboarding());
      expect(find.text('تم إرسال رسالة تأكيدية للحساب.'), findsOneWidget);
      // Primary action is sign-in; the create-account button is absent.
      expect(find.text('إنشاء حساب'), findsNothing);
      expect(find.text('اكتب كلمة المرور'), findsOneWidget);
    });

    testWidgets('sign-up drains the notice it already shows live',
        (tester) async {
      final repo = _StubRepo();
      await _pump(tester, repo, _FakeOnboarding());
      await tester.tap(find.text('حساب جديد'));
      await tester.pump(const Duration(milliseconds: 500));
      await _fill(tester);
      await tester.tap(find.text('إنشاء حساب'));
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('أكّد بريدك الإلكتروني'), findsOneWidget);
      expect(repo.pendingNotice, isNull);
    });

    testWidgets('unverified sign-in drains the notice it shows live',
        (tester) async {
      final repo = _StubRepo()..signInErrorCode = 'email-not-verified';
      await _pump(tester, repo, _FakeOnboarding());
      await _fill(tester);
      await tester.tap(find.text('تسجيل الدخول').last);
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('أكّد بريدك الإلكتروني'), findsOneWidget);
      expect(repo.pendingNotice, isNull);
    });
  });

  group('onboarding pending name ownership', () {
    testWidgets('no proven session: name is not written or cleared',
        (tester) async {
      final repo = _StubRepo(); // currentUser null
      final onboarding = _FakeOnboarding(name: 'يوسف');
      await _pump(tester, repo, onboarding);
      await _fill(tester);
      await tester.tap(find.text('تسجيل الدخول').last);
      await tester.pump(const Duration(milliseconds: 900));
      expect(repo.updateCalls, 0);
      expect(onboarding.clearCalls, 0);
    });

    testWidgets('owner session: name applied and slot cleared',
        (tester) async {
      final repo = _StubRepo()
        ..user = _FakeUser('uid-a', 'Member@Example.com');
      final onboarding = _FakeOnboarding(name: 'يوسف');
      await _pump(tester, repo, onboarding);
      await _fill(tester);
      await tester.tap(find.text('تسجيل الدخول').last);
      await tester.pump(const Duration(milliseconds: 900));
      expect(repo.updateCalls, 1);
      expect(onboarding.clearCalls, 1);
    });

    testWidgets('slot re-captured during update is not cleared',
        (tester) async {
      final onboarding = _FakeOnboarding(name: 'يوسف');
      final repo = _StubRepo()
        ..user = _FakeUser('uid-a', 'member@example.com')
        ..onUpdateProfile = () => onboarding.name = 'اسم حساب تاني';
      await _pump(tester, repo, onboarding);
      await _fill(tester);
      await tester.tap(find.text('تسجيل الدخول').last);
      await tester.pump(const Duration(milliseconds: 900));
      expect(repo.updateCalls, 1);
      expect(onboarding.clearCalls, 0);
      expect(onboarding.name, 'اسم حساب تاني');
    });

    testWidgets('screen disposed mid-sign-in: no clear on dead controller',
        (tester) async {
      final repo = _StubRepo()
        ..user = _FakeUser('uid-a', 'member@example.com');
      final onboarding = _FakeOnboarding()..nameGate = Completer<String?>();
      await _pump(tester, repo, onboarding);
      await _fill(tester);
      await tester.tap(find.text('تسجيل الدخول').last);
      await tester.pump(const Duration(milliseconds: 300));
      // The shell swaps the auth screen out while the name read hangs.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      onboarding.nameGate!.complete(null);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });
  });
}
