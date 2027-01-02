// Roles rotation 17:25 slice C: essay grading identity/blind-grade
// guards, drawer role visibility/search, platform gate note/sign-out.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/admin_essay_screen.dart';
import 'package:quizspace_mobile/screens/platform_gate_screen.dart';
import 'package:quizspace_mobile/widgets/nav_drawer.dart';

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      builder: (context, inner) => Directionality(
        textDirection: TextDirection.rtl,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Scaffold(body: SafeArea(child: child)),
    );

QsNavDestination _dest(String id, String label,
        {bool stamped = false, int badgeCount = 0}) =>
    QsNavDestination(
      id: id,
      label: label,
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      stamped: stamped,
      badgeCount: badgeCount,
    );

void main() {
  group('essay identity', () {
    test('guest and member rows sharing an id are distinct attempts', () {
      expect(adminEssayAttemptKey('c1', true),
          isNot(adminEssayAttemptKey('c1', false)));
      expect(adminEssayAttemptKey(' c1 ', false),
          adminEssayAttemptKey('c1', false));
    });

    test('detail must be the opened attempt, same table', () {
      expect(
          adminEssayDetailMatches(
              openedCompletionId: 'c1',
              openedIsGuest: false,
              detailCompletionId: 'c1',
              detailIsGuest: false),
          isTrue);
      // Another student, or the same id from the guest table: refuse.
      expect(
          adminEssayDetailMatches(
              openedCompletionId: 'c1',
              openedIsGuest: false,
              detailCompletionId: 'c2',
              detailIsGuest: false),
          isFalse);
      expect(
          adminEssayDetailMatches(
              openedCompletionId: 'c1',
              openedIsGuest: false,
              detailCompletionId: 'c1',
              detailIsGuest: true),
          isFalse);
      expect(
          adminEssayDetailMatches(
              openedCompletionId: ' ',
              openedIsGuest: false,
              detailCompletionId: ' ',
              detailIsGuest: false),
          isFalse);
    });

    test('nameless rows get honest labels', () {
      expect(adminEssayTakerLabel('  '), 'طالب');
      expect(adminEssayTakerLabel(' سارة '), 'سارة');
      expect(adminEssayQuizTitleLabel(''), 'اختبار من غير اسم');
      expect(adminEssayQuizTitleLabel(' أحياء '), 'أحياء');
    });
  });

  group('essay grade lock and parsing', () {
    test('no visible questions locks grading, with a reason', () {
      expect(adminEssayGradeLockReason(total: 10, questionCount: 0),
          contains('مقفول'));
      expect(adminEssayGradeLockReason(total: 0, questionCount: 2),
          contains('مش مسجل'));
      expect(adminEssayGradeLockReason(total: 10, questionCount: 2), isNull);
    });

    test('Arabic-Indic digits parse as a grade', () {
      expect(adminEssayParseGrade('٧'), 7);
      expect(adminEssayParseGrade('١٠'), 10);
      expect(adminEssayParseGrade(' 5 '), 5);
      expect(adminEssayParseGrade(''), isNull);
      expect(adminEssayParseGrade('خمسة'), isNull);
      expect(adminEssayGradeError('٧', 10), isNull);
      expect(adminEssayGradeError('١١', 10), isNotNull);
    });
  });

  group('drawer visibility and search', () {
    final groups = [
      QsNavGroup(label: 'تعلّم', destinations: [_dest('landing', 'الرئيسية')]),
      QsNavGroup(label: 'حساب', destinations: [
        _dest('settings', 'الإعدادات'),
        _dest('notifications', 'الإشعارات', badgeCount: 3),
      ]),
      QsNavGroup(label: 'الإدارة', destinations: [
        _dest('admin', 'لوحة الإدارة', stamped: true),
      ]),
    ];

    test('search folds hamza and ة/ه as members type them', () {
      expect(qsDrawerSearchNormalize('الإدارة'), 'الاداره');
      final admin = qsDrawerVisibleGroups(groups, 'الاداره');
      expect(admin.single.destinations.single.id, 'admin');
      final settings = qsDrawerVisibleGroups(groups, 'اعدادات');
      expect(settings.single.destinations.single.id, 'settings');
    });

    test('group-name search shows the whole group', () {
      final account = qsDrawerVisibleGroups(groups, 'حساب');
      expect(account.single.destinations.map((d) => d.id),
          ['settings', 'notifications']);
    });

    test('dead and duplicated rows drop, empty groups drop', () {
      final visible = qsDrawerVisibleGroups([
        QsNavGroup(label: 'أ', destinations: [
          _dest('admin', 'لوحة الإدارة', stamped: true),
          _dest('', 'من غير معرف'),
          _dest('x', '  '),
        ]),
        QsNavGroup(label: 'ب', destinations: [
          _dest('admin', 'لوحة الإدارة', stamped: true),
        ]),
        const QsNavGroup(label: 'فاضية', destinations: []),
      ], '');
      expect(visible, hasLength(1));
      expect(visible.single.destinations.single.id, 'admin');
    });

    test('folded badge ignores malformed negative counts', () {
      expect(
          qsDrawerFoldedBadge([
            _dest('a', 'أ', badgeCount: -5),
            _dest('b', 'ب', badgeCount: 3),
          ]),
          3);
    });

    test('handle label carries exactly one @', () {
      expect(qsDrawerHandleLabel('youssef'), '@youssef');
      expect(qsDrawerHandleLabel('@@youssef'), '@youssef');
      expect(qsDrawerHandleLabel('  '), isNull);
      expect(qsDrawerHandleLabel('@'), isNull);
    });

    testWidgets('admin group appearing while open unfolds itself',
        (tester) async {
      Widget drawer(List<QsNavGroup> g) => _app(QsNavDrawer(
            groups: g,
            selectedId: 'landing',
            profile: const QsDrawerProfile(name: 'يوسف', handle: '@@jo'),
          ));
      await tester.pumpWidget(drawer(groups.sublist(0, 2)));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('لوحة الإدارة'), findsNothing);
      // Bidi-isolated in the header, so match the visible core.
      expect(find.textContaining('@jo'), findsOneWidget);
      expect(find.textContaining('@@'), findsNothing);

      // Promotion lands: the shell adds the admin group in place.
      await tester.pumpWidget(drawer(groups));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('الإدارة'), findsOneWidget);
      // The row sits below the fold of the lazy list; scroll it in.
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('لوحة الإدارة'), findsOneWidget);
    });
  });

  group('platform gate', () {
    test('blank retry note is no note', () {
      expect(platformGateRetryNote(null), isNull);
      expect(platformGateRetryNote('   '), isNull);
      expect(
          platformGateRetryNote(' لسه الصيانة شغالة. '), 'لسه الصيانة شغالة.');
    });

    testWidgets(
        'blank note renders no orphan row; sign-out waits '
        'out a retry, support stays live', (tester) async {
      var signOuts = 0;
      var supports = 0;
      await tester.pumpWidget(_app(PlatformGateView(
        kind: PlatformGateKind.suspension,
        retrying: true,
        retryNote: '   ',
        onRetry: () {},
        onSupport: () => supports++,
        onSignOut: () => signOuts++,
      )));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byIcon(Icons.info_outline_rounded), findsNothing);

      await tester.tap(find.text('تسجيل الخروج'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(signOuts, 0);

      await tester.tap(find.text('الدعم والمساعدة'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(supports, 1);
    });
  });
}
