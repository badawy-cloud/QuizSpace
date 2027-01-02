// Roles rotation 12:25, agent A: admin overview/reports/widgets.
// Malformed server values must not print as facts, a demotion code
// must be read from the code field, receipt data URLs from real
// upload paths must decode (and hostile ones must not), duplicated
// report ids collapse to one card, and admin sheets cannot stack.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/admin_reports_screen.dart';
import 'package:quizspace_mobile/screens/admin_widgets.dart';

AdminContentReport _report(String id) => AdminContentReport(
      id: id,
      reporterName: 'عضو',
      targetType: 'post',
      targetId: 'p$id',
      targetUserName: '',
      reason: 'spam',
      details: '',
      targetText: 'نص',
      targetExists: true,
    );

void main() {
  group('adminErrorText', () {
    test('blank and bare-code messages fall back', () {
      expect(adminErrorText(const MobileSessionException(''), 'بديل'), 'بديل');
      expect(
          adminErrorText(const MobileSessionException('  '), 'بديل'), 'بديل');
      expect(adminErrorText(const MobileSessionException('not_found'), 'بديل'),
          'بديل');
    });

    test('an Arabic sentence passes through, trimmed', () {
      expect(
        adminErrorText(
            const MobileSessionException('  الصلاحية مطلوبة. '), 'بديل'),
        'الصلاحية مطلوبة.',
      );
    });

    test('non-session errors fall back', () {
      expect(adminErrorText(StateError('boom'), 'بديل'), 'بديل');
    });
  });

  group('isAdminAccessLost', () {
    test('reads the stable code field, not only the sentence', () {
      expect(
        isAdminAccessLost(const MobileSessionException('مش مسموح هنا.',
            code: 'admin_required')),
        isTrue,
      );
      expect(
        isAdminAccessLost(
            const MobileSessionException('مش مسموح هنا.', code: 'forbidden')),
        isTrue,
      );
    });

    test('other refusals are not a demotion', () {
      expect(
        isAdminAccessLost(
            const MobileSessionException('مش موجود.', code: 'not_found')),
        isFalse,
      );
      expect(isAdminAccessLost(StateError('admin_required')), isFalse);
    });
  });

  group('adminDisplayCount', () {
    test('negative counts read as zero, unknown stays unknown', () {
      expect(adminDisplayCount(-3), 0);
      expect(adminDisplayCount(0), 0);
      expect(adminDisplayCount(7), 7);
      expect(adminDisplayCount(null), isNull);
    });
  });

  group('decodeAdminReceiptDataUrl', () {
    final png = base64Encode([137, 80, 78, 71, 1, 2, 3]);

    test('decodes a plain data URL', () {
      expect(decodeAdminReceiptDataUrl('data:image/png;base64,$png'),
          [137, 80, 78, 71, 1, 2, 3]);
    });

    test('tolerates line breaks, URL-safe alphabet and missing padding', () {
      final bytes = [251, 255, 254, 0, 1];
      final urlSafe = base64UrlEncode(bytes).replaceAll('=', '');
      final wrapped = '${urlSafe.substring(0, 3)}\n${urlSafe.substring(3)}';
      expect(
          decodeAdminReceiptDataUrl('data:image/jpeg;base64,$wrapped'), bytes);
    });

    test('rejects SVG, non-base64 payloads and non-images', () {
      expect(
          decodeAdminReceiptDataUrl('data:image/svg+xml;base64,$png'), isNull);
      expect(decodeAdminReceiptDataUrl('data:image/png,%89PNG'), isNull);
      expect(decodeAdminReceiptDataUrl('data:text/html;base64,$png'), isNull);
      expect(decodeAdminReceiptDataUrl('https://example.com/r.png'), isNull);
      expect(decodeAdminReceiptDataUrl('data:image/png;base64,'), isNull);
      expect(decodeAdminReceiptDataUrl('data:image/png;base64,!!!'), isNull);
    });

    test('rejects an oversized payload before decoding it', () {
      final huge = 'A' * (((12 * 1024 * 1024 + 2) ~/ 3) * 4 + 4);
      expect(decodeAdminReceiptDataUrl('data:image/png;base64,$huge'), isNull);
    });
  });

  group('dedupeAdminReports', () {
    test('one card per id, first row wins, order kept', () {
      final rows =
          dedupeAdminReports([_report('1'), _report('2'), _report('1')]);
      expect(rows.map((row) => row.id), ['1', '2']);
    });
  });

  group('groupAdminKeyProblems', () {
    test('trims ids and titles so one quiz is one group', () {
      final groups = groupAdminKeyProblems([
        {'quiz_id': ' q1 ', 'quiz_title': ' اختبار ', 'text': 'س١'},
        {'quiz_id': 'q1', 'quiz_title': 'اختبار', 'text': 'س٢'},
        {'quiz_id': '  ', 'quiz_title': '  ', 'text': 'س٣'},
      ]);
      expect(groups, hasLength(2));
      expect(groups.first.quizId, 'q1');
      expect(groups.first.title, 'اختبار');
      expect(groups.first.problems, hasLength(2));
      expect(groups.last.quizId, isEmpty);
    });
  });

  testWidgets('negative queue count never prints as a waiting number',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: QsTheme.light(),
        home: const Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: AdminQueueHeader(title: 'قائمة', body: 'نص', count: -3),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('لا شيء منتظر'), findsOneWidget);
    expect(find.textContaining('-3'), findsNothing);
  });

  testWidgets('an empty admin fact says it is missing', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: QsTheme.light(),
        home: const Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: AdminFact(label: 'ملاحظة', value: '  ')),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('غير مذكور'), findsOneWidget);
  });

  testWidgets('a second admin confirm cannot stack over the first',
      (tester) async {
    late BuildContext host;
    await tester.pumpWidget(
      MaterialApp(
        theme: QsTheme.light(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Builder(builder: (context) {
            host = context;
            return const Scaffold(body: SizedBox());
          }),
        ),
      ),
    );
    final first = showAdminConfirm(host,
        title: 'تأكيد؟', body: 'نص', confirmLabel: 'نفّذ');
    final second = showAdminConfirm(host,
        title: 'تأكيد تاني؟', body: 'نص', confirmLabel: 'نفّذ تاني');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    // The double tap's twin is refused as a cancel, not stacked.
    expect(await second, isFalse);
    expect(find.text('تأكيد؟'), findsOneWidget);
    expect(find.text('تأكيد تاني؟'), findsNothing);
    await tester.tap(find.text('نفّذ'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(await first, isTrue);
  });
}
