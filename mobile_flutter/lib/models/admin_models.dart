/// Admin-on-phone queue shapes (Parity: Admin-on-phone).
///
/// The session function shapes every row server-side — receipt images
/// never ride in a list, an AI verdict is present only when one was
/// actually stored — so these models stay thin parsers with honest
/// nulls instead of invented defaults.
library;

int? _intOrNull(dynamic value) =>
    value is num ? value.round() : int.tryParse('${value ?? ''}');

double? _doubleOrNull(dynamic value) =>
    value is num ? value.toDouble() : double.tryParse('${value ?? ''}');

String _text(dynamic value) => (value ?? '').toString().trim();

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
        isGuest: map['is_guest'] == true,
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
        ? Map<String, dynamic>.from(verdict)
        : const <String, dynamic>{};
    return AdminEssayQuestion(
      index: _intOrNull(map['index']) ?? 0,
      text: _text(map['text']),
      studentAnswer: (map['student_answer'] ?? '').toString(),
      modelAnswer: _text(map['model_answer']).isEmpty
          ? null
          : (map['model_answer'] ?? '').toString(),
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
                  AdminEssayQuestion.fromMap(Map<String, dynamic>.from(row)))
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

  bool get isTrial => trialDays != null;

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
        hasReceipt: map['has_receipt'] == true,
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
        hasReceipt: map['has_receipt'] == true,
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

  bool get canDeleteTarget =>
      targetExists && (targetType == 'post' || targetType == 'message');

  factory AdminContentReport.fromMap(Map<String, dynamic> map) =>
      AdminContentReport(
        id: _text(map['id']),
        reporterName: _text(map['reporter_name']),
        targetType: _text(map['target_type']),
        targetId: _text(map['target_id']),
        targetUserName: _text(map['target_user_name']),
        reason: _text(map['reason']),
        details: _text(map['details']),
        targetText: map['target_text'] == null
            ? null
            : (map['target_text'] ?? '').toString(),
        targetExists: map['target_exists'] == true,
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
        maintenanceMode: map['maintenance_mode'] == true,
        allowRegistrations: map['allow_registrations'] != false,
        updatedAt:
            _text(map['updated_at']).isEmpty ? null : _text(map['updated_at']),
      );
}

/// Arabic label for a report reason code.
String adminReportReasonLabel(String reason) => switch (reason) {
      'spam' => 'محتوى مزعج أو مكرر',
      'harassment' => 'مضايقة أو تنمر',
      'hate' => 'خطاب كراهية',
      'sexual' => 'محتوى جنسي',
      'violence' => 'عنف أو تهديد',
      'scam' => 'احتيال أو نصب',
      _ => 'سبب آخر',
    };

/// Arabic label for a reported target kind.
String adminReportTargetLabel(String targetType) => switch (targetType) {
      'post' => 'منشور مجتمع',
      'message' => 'رسالة مباشرة',
      'user' => 'حساب عضو',
      _ => 'محتوى',
    };

/// Arabic label for a payment method code, as stored by web and app.
String adminPaymentMethodLabel(String? method) =>
    switch ((method ?? '').trim().toLowerCase()) {
      'vodafone_cash' || 'vodafone' => 'فودافون كاش',
      'instapay' => 'إنستاباي',
      'points' => 'نقاط',
      'request' || '' => 'طلب اشتراك',
      _ => method!.trim(),
    };

/// «منذ ٣ ساعات»-style relative time for queue rows, in the 12-hour
/// world the owner reads; older than a week falls back to the date.
String adminRelativeTime(String? iso, {DateTime? now}) {
  final parsed = DateTime.tryParse(iso ?? '');
  if (parsed == null) return '';
  final diff = (now ?? DateTime.now()).difference(parsed.toLocal());
  if (diff.isNegative || diff.inMinutes < 1) return 'دلوقتي';
  if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} دقيقة';
  if (diff.inHours < 24) {
    return diff.inHours == 1 ? 'منذ ساعة' : 'منذ ${diff.inHours} ساعة';
  }
  if (diff.inDays < 7) {
    return diff.inDays == 1 ? 'منذ يوم' : 'منذ ${diff.inDays} يوم';
  }
  final local = parsed.toLocal();
  return '${local.day}/${local.month}/${local.year}';
}
