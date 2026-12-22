// The challenge screen can take a recovery code. Six boxes alone cannot hold
// one, and the authenticator is exactly what is missing when a recovery code
// is needed, so without this link the boxed screen is a lockout.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/services/account_security_api.dart';
import 'package:quizspace_mobile/widgets/code_boxes.dart';
import 'package:quizspace_mobile/widgets/security_gate.dart';

class _FakeApi extends AccountSecurityApi {
  _FakeApi()
      : super(supabaseUrl: 'https://example.invalid', supabaseAnonKey: 'anon');

  final List<String> verified = <String>[];

  @override
  Future<SecurityGateState> register() async => const SecurityGateState(
        twoFactorEnabled: true,
        trusted: false,
        needsVerification: true,
        challengeId: 'challenge-1',
        matchNumber: '42',
        emailAvailable: true,
      );

  @override
  Future<List<PendingApprovalInfo>> pendingApprovals() async =>
      <PendingApprovalInfo>[];

  @override
  Future<String> pollChallenge(String challengeId) async => 'pending';

  @override
  Future<void> verifyCode(String method, String code,
      {String? challengeId}) async {
    verified.add('$method:$code');
  }
}

void main() {
  testWidgets('the six boxes give way to a field for a recovery code',
      (tester) async {
    final api = _FakeApi();
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: QsSecurityGate(
        api: api,
        onSignOut: () async {},
        child: const SizedBox.shrink(),
      ),
    ));
    await tester.pump();
    await tester.pump();

    expect(find.byType(QsCodeBoxes), findsOneWidget);
    expect(find.text('عندك كود استرداد أطول؟'), findsOneWidget);

    await tester.ensureVisible(find.text('عندك كود استرداد أطول؟'));
    await tester.pump();
    await tester.tap(find.text('عندك كود استرداد أطول؟'));
    await tester.pump();

    expect(find.byType(QsCodeBoxes), findsNothing);
    expect(find.text('كود الاسترداد اللي حفظته وقت التفعيل'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'abcd-efgh-1234');
    await tester.pump();
    await tester.ensureVisible(find.text('تأكيد والدخول'));
    await tester.pump();
    await tester.tap(find.text('تأكيد والدخول'));
    await tester.pump();

    expect(api.verified, ['totp:ABCD-EFGH-1234']);

    // Back to the boxes, and the field is gone.
    await tester.ensureVisible(find.text('رجوع لخانات الكود'));
    await tester.pump();
    await tester.tap(find.text('رجوع لخانات الكود'));
    await tester.pump();
    expect(find.byType(QsCodeBoxes), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
