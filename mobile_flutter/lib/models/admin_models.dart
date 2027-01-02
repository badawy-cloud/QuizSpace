/// Admin-on-phone queue shapes (Parity: Admin-on-phone).
///
/// The session function shapes every row server-side — receipt images
/// never ride in a list, an AI verdict is present only when one was
/// actually stored — so these models stay thin parsers with honest
/// nulls instead of invented defaults.
library;

/// A count/score/index as an int, or null when the row does not carry
/// a usable one. Non-finite numbers are malformed, not facts:
/// `double.nan.round()` throws, and a JSON `1e999` decodes to
/// Infinity, so either used to crash the queue parse outright. The
/// magnitude cap keeps an absurd exponent from saturating into a
/// count the admin would read as real.
int? _intOrNull(dynamic value) {
  final parsed = value is num
      ? value.toDouble()
      : double.tryParse('${value ?? ''}'.trim());
  if (parsed == null || !parsed.isFinite || parsed.abs() > 1e15) return null;
  // A fractional string ('3.5') is not a count the server meant; a
  // fractional number (3.0 from JSON) still rounds as before.
  if (value is! num && parsed != parsed.roundToDouble()) return null;
  return parsed.round();
}

double? _doubleOrNull(dynamic value) {
  final parsed = value is num
      ? value.toDouble()
      : double.tryParse('${value ?? ''}'.trim());
  return parsed == null || !parsed.isFinite ? null : parsed;
}

/// A short field as text. A nested map/list in a name/id/title slot is
/// a malformed row: its `toString()` used to render as a raw
/// `{key: value}` dump on the card (and in the spoken label).
String _text(dynamic value) =>
    value == null || value is Map || value is List
        ? ''
        : value.toString().trim();

/// A long field (an answer, a model answer) with its own whitespace
/// kept, under the same malformed-row rule as [_text].
String _longText(dynamic value) =>
    value == null || value is Map || value is List ? '' : value.toString();

/// A boolean the server may have stored as a bool, a 0/1 number, or a
/// 'true'/'false' string (older rows and RPC casts do all three).
/// Null when the row says nothing recognisable, so each field keeps
/// its own honest default instead of a string 'false' reading as
/// true merely for not being the bool `false`.
bool? _boolOrNull(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  return switch ('${value ?? ''}'.trim().toLowerCase()) {
    'true' || '1' => true,
    'false' || '0' => false,
    _ => null,
  };
}

/// [row] with only its string keys kept: `Map<String, dynamic>.from`
/// throws on a non-string key, and one malformed nested row must not
/// take the whole queue down with it.
Map<String, dynamic> _stringKeyMap(Map<dynamic, dynamic> row) => {
      for (final entry in row.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };

/// The four waiting counters behind the overview entry cards. A null
/// count means that queue could not be read (its table or migration
/// is not there yet) — the card shows no badge rather than a fake 0.
class AdminQueueCounts {
  const AdminQueueCounts({
    this.essayPending,
    this.paymentsPending,
    this.storeOrdersPending,
    this.reportsOpen,
  });

  final int? essayPending;
  final int? paymentsPending;
  final int? storeOrdersPending;
  final int? reportsOpen;

  factory AdminQueueCounts.fromMap(Map<String, dynamic> map) =>
      AdminQueueCounts(
        essayPending: _intOrNull(map['essay_pending']),
        paymentsPending: _intOrNull(map['payments_pending']),
        storeOrdersPending: _intOrNull(map['store_orders_pending']),
        reportsOpen: _intOrNull(map['reports_open']),
      );
}

/// One pending essay attempt in the grading queue.
class AdminEssayAttempt {
  const AdminEssayAttempt({
    required this.completionId,
    required this.quizId,
    required this.quizTitle,
    required this.takerName,
    required this.isGuest,
    required this.score,
    required this.totalQuestions,
    required this.essayCount,
    this.attemptNumber,
    this.createdAt,
  });

  final String completionId;
  final String quizId;
  final String quizTitle;
  final String takerName;
  final bool isGuest;

  /// The objective score so far; the final grade replaces it whole,
  /// exactly as the web review modal awards a total.
  final int score;
  final int totalQuestions;
  final int essayCount;
  final int? attemptNumber;
  final String? createdAt;

  factory AdminEssayAttempt.fromMap(Map<String, dynamic> map) =>
      AdminEssayAttempt(
        completionId: _text(map['completion_id']),
        quizId: _text(map['quiz_id']),
        quizTitle: _text(map['quiz_title']),
        takerName: _text(map['taker_name']).isEmpty
            ? 'طالب'
            : _text(map['taker_name']),
        isGuest: _boolOrNull(map['is_guest']) ?? false,
        score: _intOrNull(map['score']) ?? 0,
        totalQuestions: _intOrNull(map['total_questions']) ?? 0,
        essayCount: _intOrNull(map['essay_count']) ?? 0,
        attemptNumber: _intOrNull(map['attempt_number']),
        createdAt:
            _text(map['created_at']).isEmpty ? null : _text(map['created_at']),
      );
}

/// One essay question opened for grading.
class AdminEssayQuestion {
  const AdminEssayQuestion({
    required this.index,
    required this.text,
    required this.studentAnswer,
    this.modelAnswer,
    this.aiCorrect,
    this.aiFeedback,
  });

  final int index;
  final String text;
  final String studentAnswer;

  /// From the server's private key table; null when the quiz stored
  /// no model answer for this question.
  final String? modelAnswer;

  /// An AI verdict only when one was stored on the answer itself.
  /// The web keeps AI verdicts in page state, so this is usually
  /// absent and the screen says nothing about AI at all.
  final bool? aiCorrect;
  final String? aiFeedback;

  bool get hasAiVerdict => aiCorrect != null || (aiFeedback ?? '').isNotEmpty;

  factory AdminEssayQuestion.fromMap(Map<String, dynamic> map) {
    final verdict = map['ai_verdict'];
    final verdictMap = verdict is Map
        ? _stringKeyMap(verdict)
        : const <String, dynamic>{};
    return AdminEssayQuestion(
      index: _intOrNull(map['index']) ?? 0,
      text: _text(map['text']),
      studentAnswer: _longText(map['student_answer']),
      modelAnswer: _text(map['model_answer']).isEmpty
          ? null
          : _longText(map['model_answer']),
      aiCorrect:
          verdictMap['correct'] is bool ? verdictMap['correct'] as bool : null,
      aiFeedback: _text(verdictMap['feedback']).isEmpty
          ? null
          : _text(verdictMap['feedback']),
    );
  }
}

/// The opened attempt: header facts plus its essay questions.
class AdminEssayDetail {
  const AdminEssayDetail({
    required this.attempt,
    required this.reviewStatus,
    required this.creatorFeedback,
    required this.questions,
  });

  final AdminEssayAttempt attempt;
  final String reviewStatus;
  final String creatorFeedback;
  final List<AdminEssayQuestion> questions;

  bool get isPending => reviewStatus == 'pending_creator_review';

  factory AdminEssayDetail.fromMap(Map<String, dynamic> map) {
    final rawQuestions = map['questions'];
    return AdminEssayDetail(
      attempt: AdminEssayAttempt.fromMap(map),
      reviewStatus: _text(map['review_status']),
      creatorFeedback: _text(map['creator_feedback']),
      questions: rawQuestions is List
          ? rawQuestions
              .whereType<Map>()
              .map((row) =>
                  AdminEssayQuestion.fromMap(_stringKeyMap(row)))
              .toList(growable: false)
          : const [],
    );
  }
}

/// One pending premium (subscription) payment request.
class AdminPaymentRequest {
  const AdminPaymentRequest({
    required this.id,
    required this.userId,
    required this.name,
    required this.email,
    required this.planName,
    this.planId,
    this.planPrice,
    this.amount,
    this.paymentMethod,
    this.trialDays,
    this.durationMonths,
    required this.receiptKind,
    required this.hasReceipt,
    this.createdAt,
  });

  final String id;
  final String userId;
  final String name;
  final String email;
  final String planName;
  final String? planId;
  final double? planPrice;
  final double? amount;
  final String? paymentMethod;

  /// Set when the request is a free-trial marker instead of a payment.
  final int? trialDays;

  /// The plan's length from subscription_plans, when the plan row
  /// still exists; approval itself grants 30 days (or the trial
  /// length) exactly as the web RPC does.
  final int? durationMonths;

  /// image | url | trial | none | other — what the row holds.
  final String receiptKind;
  final bool hasReceipt;
  final String? createdAt;

  /// A trial marker with a real length. A stored 0 or negative
  /// `trial_days` is a malformed row, not a trial: it used to hide
  /// the amount, payment method and missing-receipt warning behind
  /// the trial card, so the admin approved a payment row blind.
  bool get isTrial => trialDays != null && trialDays! > 0;

  factory AdminPaymentRequest.fromMap(Map<String, dynamic> map) =>
      AdminPaymentRequest(
        id: _text(map['id']),
        userId: _text(map['user_id']),
        name: _text(map['name']),
        email: _text(map['email']),
        planName: _text(map['plan_name']).isEmpty
            ? 'الباقة المميزة'
            : _text(map['plan_name']),
        planId: _text(map['plan_id']).isEmpty ? null : _text(map['plan_id']),
        planPrice: _doubleOrNull(map['plan_price']),
        amount: _doubleOrNull(map['amount']),
        paymentMethod: _text(map['payment_method']).isEmpty
            ? null
            : _text(map['payment_method']),
        trialDays: _intOrNull(map['trial_days']),
        durationMonths: _intOrNull(map['duration_months']),
        receiptKind: _text(map['receipt_kind']).isEmpty
            ? 'none'
            : _text(map['receipt_kind']),
        hasReceipt: _boolOrNull(map['has_receipt']) ?? false,
        createdAt:
            _text(map['created_at']).isEmpty ? null : _text(map['created_at']),
      );
}

/// One pending store cash order (points bundle paid by transfer).
class AdminStoreOrder {
  const AdminStoreOrder({
    required this.id,
    required this.userId,
    required this.userName,
    required this.itemId,
    required this.itemName,
    required this.amountPoints,
    required this.amountEgp,
    required this.paymentMethod,
    this.paymentReference,
    required this.notes,
    required this.receiptKind,
    required this.hasReceipt,
    this.createdAt,
  });

  final String id;
  final String userId;
  final String userName;
  final String itemId;
  final String itemName;
  final int amountPoints;
  final double amountEgp;
  final String paymentMethod;
  final String? paymentReference;
  final String notes;
  final String receiptKind;
  final bool hasReceipt;
  final String? createdAt;

  factory AdminStoreOrder.fromMap(Map<String, dynamic> map) => AdminStoreOrder(
        id: _text(map['id']),
        userId: _text(map['user_id']),
        userName: _text(map['user_name']),
        itemId: _text(map['item_id']),
        itemName: _text(map['item_name']),
        amountPoints: _intOrNull(map['amount_points']) ?? 0,
        amountEgp: _doubleOrNull(map['amount_egp']) ?? 0,
        paymentMethod: _text(map['payment_method']),
        paymentReference: _text(map['payment_reference']).isEmpty
            ? null
            : _text(map['payment_reference']),
        notes: _text(map['notes']),
        receiptKind: _text(map['receipt_kind']).isEmpty
            ? 'none'
            : _text(map['receipt_kind']),
        hasReceipt: _boolOrNull(map['has_receipt']) ?? false,
        createdAt:
            _text(map['created_at']).isEmpty ? null : _text(map['created_at']),
      );
}

/// One open content report, with the target's own words when the
/// target still exists.
class AdminContentReport {
  const AdminContentReport({
    required this.id,
    required this.reporterName,
    required this.targetType,
    required this.targetId,
    required this.targetUserName,
    required this.reason,
    required this.details,
    required this.targetText,
    required this.targetExists,
    this.createdAt,
  });

  final String id;
  final String reporterName;

  /// post | message | user
  final String targetType;
  final String targetId;
  final String targetUserName;

  /// spam | harassment | hate | sexual | violence | scam | other
  final String reason;
  final String details;

  /// The reported post/message text; null when already deleted.
  final String? targetText;
  final bool targetExists;
  final String? createdAt;

  /// The delete-and-close action needs both ids it sends: a row
  /// whose target (or report) id came back blank used to offer the
  /// destructive button anyway, and the tap could only fail — or,
  /// worse, aim at whatever an empty id resolves to server-side.
  bool get canDeleteTarget {
    final kind = targetType.trim().toLowerCase();
    return targetExists &&
        id.trim().isNotEmpty &&
        targetId.trim().isNotEmpty &&
        (kind == 'post' || kind == 'message');
  }

  factory AdminContentReport.fromMap(Map<String, dynamic> map) =>
      AdminContentReport(
        id: _text(map['id']),
        reporterName: _text(map['reporter_name']),
        targetType: _text(map['target_type']).toLowerCase(),
        targetId: _text(map['target_id']),
        targetUserName: _text(map['target_user_name']),
        reason: _text(map['reason']).toLowerCase(),
        details: _text(map['details']),
        targetText: map['target_text'] == null ||
                map['target_text'] is Map ||
                map['target_text'] is List
            ? null
            : _longText(map['target_text']),
        targetExists: _boolOrNull(map['target_exists']) ?? false,
        createdAt:
            _text(map['created_at']).isEmpty ? null : _text(map['created_at']),
      );
}

/// Platform settings as the phone may read them; only the maintenance
/// switch is writable here, the registration gate stays on the web.
class AdminPlatformSettings {
  const AdminPlatformSettings({
    required this.maintenanceMode,
    required this.allowRegistrations,
    this.updatedAt,
  });

  final bool maintenanceMode;
  final bool allowRegistrations;
  final String? updatedAt;

  factory AdminPlatformSettings.fromMap(Map<String, dynamic> map) =>
      AdminPlatformSettings(
        maintenanceMode: _boolOrNull(map['maintenance_mode']) ?? false,
        allowRegistrations: _boolOrNull(map['allow_registrations']) ?? true,
        updatedAt:
            _text(map['updated_at']).isEmpty ? null : _text(map['updated_at']),
      );
}

/// Arabic label for a report reason code. Codes are matched trimmed
/// and lowercased: a row stored as ' Spam ' read as «سبب آخر» and
/// hid the actual complaint from the admin deciding on it.
String adminReportReasonLabel(String reason) =>
    switch (reason.trim().toLowerCase()) {
      'spam' => 'محتوى مزعج أو مكرر',
      'harassment' => 'مضايقة أو تنمر',
      'hate' => 'خطاب كراهية',
      'sexual' => 'محتوى جنسي',
      'violence' => 'عنف أو تهديد',
      'scam' => 'احتيال أو نصب',
      _ => 'سبب آخر',
    };

/// Arabic label for a reported target kind, matched like the reason.
String adminReportTargetLabel(String targetType) =>
    switch (targetType.trim().toLowerCase()) {
      'post' => 'منشور مجتمع',
      'message' => 'رسالة مباشرة',
      'user' => 'حساب عضو',
      _ => 'محتوى',
    };

/// Arabic label for a payment method code, as stored by web and app.
/// `bank_transfer` is a code the billing side stores and labels, but
/// this label missed it, so the raw English code printed on the
/// approval card. Any other unmapped code-shaped value
/// (`orange_cash`, …) reads as another method instead of leaking the
/// stored code; a free-text value a human typed keeps its words.
String adminPaymentMethodLabel(String? method) {
  final code = (method ?? '').trim().toLowerCase();
  return switch (code) {
    'vodafone_cash' || 'vodafone' => 'فودافون كاش',
    'instapay' => 'إنستاباي',
    'bank_transfer' => 'تحويل بنكي',
    'points' => 'نقاط',
    'request' || '' => 'طلب اشتراك',
    _ => RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(code)
        ? 'طريقة دفع أخرى'
        : method!.trim(),
  };
}

/// «منذ 3 ساعة»-style relative time for queue rows, in the 12-hour
/// world the owner reads; older than a week falls back to the date.
/// A stamp further in the future than clock skew explains is a
/// malformed row, not «دلوقتي»: it used to read as brand new
/// however far ahead it sat, so a broken `created_at` jumped the
/// queue visually.
String adminRelativeTime(String? iso, {DateTime? now}) {
  final parsed = DateTime.tryParse(iso ?? '');
  if (parsed == null) return '';
  final local = parsed.toLocal();
  final diff = (now ?? DateTime.now()).difference(local);
  if (diff < const Duration(minutes: -5)) {
    return '${local.day}/${local.month}/${local.year}';
  }
  if (diff.inMinutes < 1) return 'دلوقتي';
  if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} دقيقة';
  if (diff.inHours < 24) {
    return diff.inHours == 1 ? 'منذ ساعة' : 'منذ ${diff.inHours} ساعة';
  }
  if (diff.inDays < 7) {
    return diff.inDays == 1 ? 'منذ يوم' : 'منذ ${diff.inDays} يوم';
  }
  return '${local.day}/${local.month}/${local.year}';
}
