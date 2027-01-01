// Fail-closed gate: when the security check cannot run and this
// installation has not proved itself, the app waits at a retry door
// instead of opening unverified. Retry re-registers and opens.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/services/account_security_api.dart';
import 'package:quizspace_mobile/widgets/security_gate.dart';

class _FlakyApi extends AccountSecurityApi {
  _FlakyApi()
      : super(supabaseUrl: 'https://example.invalid', supabaseAnonKey: 'anon');

  int registers = 0;

  @override
  Future<SecurityGateState> register() async {
    registers += 1;
    if (registers == 1) {
      return const SecurityGateState(
        twoFactorEnabled: false,
        trusted: false,
        needsVerification: false,
        unverified: true,
        unverifiedMessage: 'مفيش اتصال بالإنترنت. راجع الشبكة وحاول مرة أخرى.',
      );
    }
    return const SecurityGateState(
      twoFactorEnabled: false,
      trusted: true,
      needsVerification: false,
    );
  }

  @override
  Future<List<PendingApprovalInfo>> pendingApprovals() async =>
      <PendingApprovalInfo>[];
}

void main() {
  testWidgets('unverified gate blocks, retry opens', (tester) async {
    final api = _FlakyApi();
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: QsSecurityGate(
        api: api,
        onSignOut: () async {},
        child: const Text('HOME'),
      ),
    ));
    await tester.pump();
    await tester.pump();

    expect(find.text('HOME'), findsNothing);
    expect(find.text('تعذر التأكد من أمان الجهاز'), findsOneWidget);
    expect(find.textContaining('مفيش اتصال'), findsOneWidget);

    await tester.tap(find.text('حاول مرة أخرى'));
    await tester.pump();
    await tester.pump();

    expect(find.text('HOME'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
