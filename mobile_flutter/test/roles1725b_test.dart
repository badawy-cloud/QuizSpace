import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/screens/admin_broadcast_screen.dart';
import 'package:quizspace_mobile/screens/admin_payments_screen.dart';
import 'package:quizspace_mobile/screens/admin_reports_screen.dart';

AdminPaymentRequest _payment({
  String id = 'p1',
  double? amount = 150,
  double? planPrice = 150,
  int? trialDays,
  bool hasReceipt = true,
  String name = 'عضو',
}) =>
    AdminPaymentRequest(
      id: id,
      userId: 'u1',
      name: name,
      email: 'a@b.c',
      planName: 'الذهبية',
      planPrice: planPrice,
      amount: amount,
      paymentMethod: 'vodafone_cash',
      trialDays: trialDays,
      receiptKind: hasReceipt ? 'image' : 'none',
      hasReceipt: hasReceipt,
    );

AdminStoreOrder _order({
  String id = 'o1',
  int points = 500,
  double egp = 50,
  bool hasReceipt = true,
  String? reference,
  String userName = 'عضو',
}) =>
    AdminStoreOrder(
      id: id,
      userId: 'u1',
      userName: userName,
      itemId: 'bundle',
      itemName: 'باقة',
      amountPoints: points,
      amountEgp: egp,
      paymentMethod: 'instapay',
      paymentReference: reference,
      notes: '',
      receiptKind: hasReceipt ? 'image' : 'none',
      hasReceipt: hasReceipt,
    );

AdminContentReport _report({
  String id = 'r1',
  String targetText = 'نص مبلغ عنه',
  String targetType = 'post',
  bool targetExists = true,
}) =>
    AdminContentReport(
      id: id,
      reporterName: 'مبلغ',
      targetType: targetType,
      targetId: 't1',
      targetUserName: 'صاحب المحتوى',
      reason: 'spam',
      details: '',
      targetText: targetText,
      targetExists: targetExists,
    );

void main() {
  group('adminPaymentApprovable (fail-closed)', () {
    test('normal paid request with receipt approves', () {
      expect(adminPaymentApprovable(_payment()), isTrue);
    });
    test('no receipt blocks approval (web review first)', () {
      expect(adminPaymentApprovable(_payment(hasReceipt: false)), isFalse);
    });
    test('malformed amounts block approval', () {
      expect(adminPaymentApprovable(_payment(amount: double.nan)), isFalse);
      expect(
          adminPaymentApprovable(_payment(amount: double.infinity)), isFalse);
      expect(adminPaymentApprovable(_payment(amount: -150)), isFalse);
      expect(adminPaymentApprovable(_payment(amount: 1e12)), isFalse);
      expect(adminPaymentApprovable(_payment(amount: null, planPrice: null)),
          isFalse);
    });
    test('plan price stands in when amount is absent', () {
      expect(adminPaymentApprovable(_payment(amount: null)), isTrue);
    });
    test('trial needs a sane length, no receipt needed', () {
      expect(
          adminPaymentApprovable(
              _payment(trialDays: 7, hasReceipt: false, amount: null)),
          isTrue);
      // trialDays <= 0 is not a trial marker (model getter): the row
      // falls back to the paid path and still needs its receipt.
      expect(adminPaymentApprovable(_payment(trialDays: 0)), isTrue);
      expect(
          adminPaymentApprovable(_payment(trialDays: -3, hasReceipt: false)),
          isFalse);
      expect(adminPaymentApprovable(_payment(trialDays: 9999)), isFalse);
    });
    test('empty id never approves', () {
      expect(adminPaymentApprovable(_payment(id: ' ')), isFalse);
    });
  });

  group('adminStoreOrderApprovable (fail-closed)', () {
    test('receipt-backed sane order approves', () {
      expect(adminStoreOrderApprovable(_order()), isTrue);
    });
    test('reference alone is evidence enough', () {
      expect(
          adminStoreOrderApprovable(
              _order(hasReceipt: false, reference: 'TXN-1')),
          isTrue);
    });
    test('no receipt and no reference blocks approval', () {
      expect(adminStoreOrderApprovable(_order(hasReceipt: false)), isFalse);
      expect(
          adminStoreOrderApprovable(_order(hasReceipt: false, reference: '  ')),
          isFalse);
    });
    test('insane points or amount blocks approval', () {
      expect(adminStoreOrderApprovable(_order(points: 0)), isFalse);
      expect(adminStoreOrderApprovable(_order(points: -5)), isFalse);
      expect(adminStoreOrderApprovable(_order(egp: double.nan)), isFalse);
      expect(adminStoreOrderApprovable(_order(egp: double.infinity)), isFalse);
      expect(adminStoreOrderApprovable(_order(egp: -1)), isFalse);
    });
  });

  group('snapshot unchanged checks', () {
    test('payment row swapped behind same id is detected', () {
      expect(adminPaymentRequestUnchanged(_payment(), _payment()), isTrue);
      expect(adminPaymentRequestUnchanged(_payment(), _payment(amount: 999)),
          isFalse);
      expect(adminPaymentRequestUnchanged(_payment(), _payment(name: 'غيره')),
          isFalse);
      expect(
          adminPaymentRequestUnchanged(_payment(), _payment(hasReceipt: false)),
          isFalse);
    });
    test('store order swapped behind same id is detected', () {
      expect(adminStoreOrderUnchanged(_order(), _order()), isTrue);
      expect(adminStoreOrderUnchanged(_order(), _order(points: 5000)), isFalse);
      expect(adminStoreOrderUnchanged(_order(), _order(egp: 5)), isFalse);
    });
    test('report content edited behind same id is detected', () {
      expect(adminReportUnchanged(_report(), _report()), isTrue);
      expect(adminReportUnchanged(_report(), _report(targetText: 'نص جديد')),
          isFalse);
      expect(adminReportUnchanged(_report(), _report(targetExists: false)),
          isFalse);
    });
  });

  group('dedupeAdminReports', () {
    test('empty and padded-duplicate ids are dropped', () {
      final rows = dedupeAdminReports([
        _report(id: ''),
        _report(id: '  '),
        _report(id: 'r1'),
        _report(id: ' r1 '),
        _report(id: 'r2'),
      ]);
      expect(rows.map((r) => r.id.trim()), ['r1', 'r2']);
    });
  });

  group('broadcast visible text', () {
    test('control characters are stripped by cleaning', () {
      expect(adminBroadcastCleanText('\u0000\u0007عنوان\u001F'), 'عنوان');
      expect(adminBroadcastCleanText('سطر\nتاني'), 'سطر\nتاني');
    });
    test('diacritics-only title is not sendable', () {
      expect(adminBroadcastReady('\u064B\u064C\u0652', 'نص'), isFalse);
      expect(adminBroadcastHasVisibleText('\u0301\uFE0F'), isFalse);
    });
    test('real text with diacritics is sendable', () {
      expect(adminBroadcastReady('تحديثٌ جديد', 'وصل دلوقتي'), isTrue);
      expect(adminBroadcastHasVisibleText('s'), isTrue);
      expect(adminBroadcastHasVisibleText('  \t '), isFalse);
    });
  });
}
