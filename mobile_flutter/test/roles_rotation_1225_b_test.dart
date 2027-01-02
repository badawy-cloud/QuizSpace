import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/screens/admin_broadcast_screen.dart';
import 'package:quizspace_mobile/screens/admin_essay_screen.dart';
import 'package:quizspace_mobile/screens/admin_payments_screen.dart';

void main() {
  group('adminMoneyLabel', () {
    test('formats whole and fractional amounts', () {
      expect(adminMoneyLabel(150), '150 ج.م');
      expect(adminMoneyLabel(150.5), '150.50 ج.م');
      expect(adminMoneyLabel(0), '0 ج.م');
      // Sub-piastre noise rounds instead of showing long decimals.
      expect(adminMoneyLabel(10.004), '10 ج.م');
    });
    test('never shows NaN/Infinity/negative/absurd, never throws', () {
      for (final v in [
        null,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        -5.0,
        1e12
      ]) {
        expect(adminMoneyLabel(v), 'مش مسجل في الطلب');
      }
    });
  });

  group('payment row gating', () {
    test('actionable only when fresh, idle, real id', () {
      expect(
          adminRowActionable(
              id: 'a', busy: false, confirming: false, stale: false),
          isTrue);
      expect(
          adminRowActionable(
              id: 'a', busy: true, confirming: false, stale: false),
          isFalse);
      expect(
          adminRowActionable(
              id: 'a', busy: false, confirming: true, stale: false),
          isFalse);
      expect(
          adminRowActionable(
              id: 'a', busy: false, confirming: false, stale: true),
          isFalse);
      expect(
          adminRowActionable(
              id: '  ', busy: false, confirming: false, stale: false),
          isFalse);
    });
    test('dedupe drops empty and duplicate ids, keeps order', () {
      expect(adminDedupeById(['a', '', 'b', 'a', ' '], (r) => r), ['a', 'b']);
    });
    test('points/trial labels reject malformed values', () {
      expect(adminPointsLabel(500), '500 نقطة');
      expect(adminPointsLabel(0), 'نقاط غير مسجلة');
      expect(adminPointsLabel(-10), 'نقاط غير مسجلة');
      expect(adminSanePoints(999999999), isFalse);
      expect(adminTrialLabel(7), 'لمدة 7 يوم');
      expect(adminTrialLabel(0), contains('غير مسجلة'));
      expect(adminTrialLabel(-3), contains('غير مسجلة'));
      expect(adminTrialLabel(null), contains('غير مسجلة'));
    });
  });

  group('broadcast text', () {
    test('invisible-only content is not sendable', () {
      final zw = adminBroadcastCleanText('\u200B\u200C\uFEFF');
      expect(zw, isEmpty);
      expect(adminBroadcastReady(zw, 'نص'), isFalse);
      expect(adminBroadcastReady('عنوان', '  '), isFalse);
    });
    test('bidi controls stripped, real text kept', () {
      expect(adminBroadcastCleanText('\u202Eعنوان\u202C'), 'عنوان');
      expect(adminBroadcastReady('عنوان', 'نص الإشعار'), isTrue);
      expect(adminBroadcastReady('ع' * 121, 'نص'), isFalse);
      expect(adminBroadcastReady('عنوان', 'ن' * 801), isFalse);
    });
    test('draft unchanged detection protects new text', () {
      expect(adminBroadcastDraftUnchanged(' عنوان ', 'عنوان'), isTrue);
      expect(adminBroadcastDraftUnchanged('عنوان جديد', 'عنوان'), isFalse);
    });
    test('recipients label rejects implausible counts', () {
      expect(adminBroadcastRecipientsLabel(42), contains('42'));
      expect(adminBroadcastRecipientsLabel(-1), isNot(contains('-1')));
      expect(adminBroadcastRecipientsLabel(999999999), isNot(contains('999')));
    });
  });

  group('essay grading', () {
    test('grade validation', () {
      expect(adminEssayGradeError('5', 10), isNull);
      expect(adminEssayGradeError('0', 10), isNull);
      expect(adminEssayGradeError('10', 10), isNull);
      expect(adminEssayGradeError('11', 10), isNotNull);
      expect(adminEssayGradeError('-1', 10), isNotNull);
      expect(adminEssayGradeError('', 10), isNotNull);
      expect(adminEssayGradeError('99999999999999999999', 10), isNotNull);
      // Malformed total is not a gradeable 0/0.
      expect(adminEssayGradeError('0', 0), contains('مش مسجل'));
      expect(adminEssayGradeError('0', -4), contains('مش مسجل'));
    });
    test('score/count labels clamp malformed values', () {
      expect(adminEssayScoreLabel(7, 10), '7 من 10');
      expect(adminEssayScoreLabel(15, 10), '10 من 10');
      expect(adminEssayScoreLabel(-2, 10), '0 من 10');
      expect(adminEssayScoreLabel(3, 0), 'غير مسجلة');
      expect(adminEssayClampedScore(99, 10), 10);
      expect(adminEssayCountLabel(1), 'سؤال مقالي واحد');
      expect(adminEssayCountLabel(3), '3 أسئلة مقالية');
      expect(adminEssayCountLabel(0), 'أسئلة مقالية');
      expect(adminEssayCountLabel(-2), 'أسئلة مقالية');
    });
  });
}
