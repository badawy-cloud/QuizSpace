import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/app_update_service.dart';
import 'package:quizspace_mobile/services/background_download_service.dart';
import 'package:quizspace_mobile/design/qs_splash.dart';
import 'package:quizspace_mobile/widgets/update_gate.dart';

class FakeService extends AppUpdateService {
  FakeService(this.info, {this.pending, this.cacheThrows = false});
  final AppUpdateInfo? info;

  /// When set, the check waits for this to complete before answering.
  final Future<AppUpdateInfo?>? pending;

  /// The native status call failing must not hide an update that was found.
  final bool cacheThrows;

  @override
  Future<UpdateCheckResult> checkForUpdateDetailed() async {
    final resolved = pending == null ? info : await pending!;
    return resolved == null
        ? const UpdateCheckResult.upToDate()
        : UpdateCheckResult.update(resolved);
  }

  @override
  Future<CachedUpdateDownload?> cachedDownload(AppUpdateInfo update) async {
    if (cacheThrows) throw StateError('channel unavailable');
    return null;
  }
}

AppUpdateInfo update({required bool mandatory, int releasesBehind = 0}) =>
    AppUpdateInfo(
      version: '200',
      tagName: 'native-uat-200',
      apkUrl:
          'https://github.com/badawy-cloud/QuizSpace/releases/download/native-uat-200/a.apk',
      checksumUrl:
          'https://github.com/badawy-cloud/QuizSpace/releases/download/native-uat-200/a.apk.sha256',
      releaseUrl:
          'https://github.com/badawy-cloud/QuizSpace/releases/tag/native-uat-200',
      notes: '',
      buildNumber: 200,
      mandatory: mandatory,
      releasesBehind: releasesBehind,
    );

Widget host(AppUpdateInfo? info) => MaterialApp(
      home: UpdateGate(
          service: FakeService(info),
          child: const Scaffold(body: Text('APP-CONTENT'))),
    );

Widget hostWith(FakeService service) => MaterialApp(
      home: UpdateGate(
          service: service, child: const Scaffold(body: Text('APP-CONTENT'))),
    );

void main() {
  testWidgets(
      'mandatory update blocks the app: no content, no dismiss, back does nothing, install and browser actions present',
      (tester) async {
    await tester.pumpWidget(host(update(mandatory: true)));
    await tester.pumpAndSettle();

    expect(find.text('APP-CONTENT'), findsNothing);
    expect(find.byKey(const ValueKey('update-title')), findsOneWidget);
    expect(find.text('تحديث مهم متاح'), findsOneWidget);
    expect(find.byKey(const ValueKey('update-dismiss')), findsNothing);
    expect(find.byKey(const ValueKey('optional-update-later')), findsNothing);
    expect(find.text('تحميل التحديث في الخلفية'), findsOneWidget);
    expect(find.byKey(const ValueKey('update-open-release')), findsOneWidget);

    // system back and tapping outside do nothing
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('APP-CONTENT'), findsNothing);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.text('APP-CONTENT'), findsNothing);
    expect(find.text('تحديث مهم متاح'), findsOneWidget);
  });

  testWidgets('optional update shows a dismissible banner over a working app',
      (tester) async {
    await tester.pumpWidget(host(update(mandatory: false)));
    await tester.pumpAndSettle();

    expect(find.text('APP-CONTENT'), findsOneWidget);
    expect(
        find.byKey(const ValueKey('optional-update-banner')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('optional-update-later')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('optional-update-banner')), findsNothing);
    expect(find.text('APP-CONTENT'), findsOneWidget);
  });

  testWidgets(
      'optional update can be opened, then put away from the full screen',
      (tester) async {
    await tester.pumpWidget(host(update(mandatory: false)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('optional-update-now')));
    await tester.pumpAndSettle();
    expect(find.text('APP-CONTENT'), findsNothing);
    expect(find.byKey(const ValueKey('update-dismiss')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('update-dismiss')));
    await tester.pumpAndSettle();
    expect(find.text('APP-CONTENT'), findsOneWidget);
  });

  testWidgets('no update leaves the app untouched', (tester) async {
    await tester.pumpWidget(host(null));
    await tester.pumpAndSettle();
    expect(find.text('APP-CONTENT'), findsOneWidget);
    expect(find.byKey(const ValueKey('optional-update-banner')), findsNothing);
  });

  testWidgets(
      'the app is not built until the update check answers, so a forced update loads it once',
      (tester) async {
    final answer = Completer<AppUpdateInfo?>();
    final service = FakeService(null, pending: answer.future);

    await tester.pumpWidget(hostWith(service));
    await tester.pump();

    // Nothing of the app is mounted while the answer is unknown: no session, no
    // data, nothing to throw away if the answer turns out to be mandatory.
    expect(find.text('APP-CONTENT'), findsNothing);
    expect(find.byType(QsSplashView), findsOneWidget);

    answer.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('APP-CONTENT'), findsOneWidget);
  });

  testWidgets('a download cache that fails does not hide an optional update',
      (tester) async {
    await tester.pumpWidget(
        hostWith(FakeService(update(mandatory: false), cacheThrows: true)));
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey('optional-update-banner')), findsOneWidget);
    expect(find.text('APP-CONTENT'), findsOneWidget);
  });

  testWidgets('a download cache that fails does not hide a mandatory update',
      (tester) async {
    await tester.pumpWidget(
        hostWith(FakeService(update(mandatory: true), cacheThrows: true)));
    await tester.pumpAndSettle();

    expect(find.text('تحديث مهم متاح'), findsOneWidget);
    expect(find.text('APP-CONTENT'), findsNothing);
  });

  testWidgets('a block from being too far behind says so, a flagged one does not',
      (tester) async {
    // The admin marked this release: the card says what it always said.
    await tester.pumpWidget(host(update(mandatory: true, releasesBehind: 1)));
    await tester.pumpAndSettle();
    expect(find.textContaining('أقدم من'), findsNothing);
    expect(find.text('لازم تحدّث QuizSpace قبل ما تكمل استخدام التطبيق.'), findsOneWidget);

    // Nobody marked this one; the install is three releases behind, and the card
    // gives that as the reason instead of a bare order. A fresh tree, because the
    // gate keeps its service and its answer for the life of the state.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(host(update(mandatory: true, releasesBehind: 3)));
    await tester.pumpAndSettle();
    expect(find.textContaining('أقدم من 3 تحديثات'), findsOneWidget);
  });
}
