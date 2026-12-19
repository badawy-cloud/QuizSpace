// Bookmarks and the notifications inbox: the two lists the web keeps in
// `bookmarks` and `notifications` (see src/lib/db.ts and
// src/components/NotificationCenter.tsx), read in the app through the
// mobile-firebase-session-v2 edge actions of the same names.
import 'profile_models.dart';

/// One saved quiz: the quiz as the catalog shows it, plus when it was saved.
/// [quiz] is null only when the saved row outlived its quiz (the web list
/// silently drops those; the app keeps the row visible so the member can
/// remove it instead of wondering where it went).
class BookmarkedQuiz {
  const BookmarkedQuiz({required this.quizId, this.quiz, this.savedAt});

  final String quizId;
  final QuizModel? quiz;
  final DateTime? savedAt;

  factory BookmarkedQuiz.fromMap(Map<String, dynamic> map) {
    final rawQuiz = map['quiz'];
    return BookmarkedQuiz(
      quizId: (map['quiz_id'] ?? '').toString().trim(),
      quiz: rawQuiz is Map
          ? QuizModel.fromMap(Map<String, dynamic>.from(rawQuiz))
          : null,
      savedAt: DateTime.tryParse((map['saved_at'] ?? '').toString()),
    );
  }
}

/// The bookmarks answer: every saved id (what card toggles check against)
/// and the saved quizzes in saved order, newest first.
class BookmarksResult {
  const BookmarksResult({required this.quizIds, required this.items});

  final List<String> quizIds;
  final List<BookmarkedQuiz> items;

  factory BookmarksResult.fromPayload(Map<String, dynamic> payload) {
    final rawIds = payload['quiz_ids'];
    final rawItems = payload['bookmarks'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map(
                (row) => BookmarkedQuiz.fromMap(Map<String, dynamic>.from(row)))
            .where((item) => item.quizId.isNotEmpty)
            .toList(growable: false)
        : const <BookmarkedQuiz>[];
    final ids = rawIds is List
        ? rawIds
            .map((id) => id.toString().trim())
            .where((id) => id.isNotEmpty)
            .toList(growable: false)
        : items.map((item) => item.quizId).toList(growable: false);
    return BookmarksResult(quizIds: ids, items: items);
  }
}

/// One inbox row, as `notifications` stores it. [link] is the web's own
/// hash route (`/#/offer/<slug>`, `/#/rewards`, …) and [resourceType] /
/// [resourceId] point at the quiz or member the row is about; either may be
/// absent, and a row with neither is read in place.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.title,
    this.body = '',
    this.type = '',
    this.senderName = '',
    this.isRead = false,
    this.createdAt,
    this.link = '',
    this.resourceType = '',
    this.resourceId = '',
  });

  final String id;
  final String title;
  final String body;
  final String type;
  final String senderName;
  final bool isRead;
  final DateTime? createdAt;
  final String link;
  final String resourceType;
  final String resourceId;

  AppNotification copyWith({bool? isRead}) => AppNotification(
        id: id,
        title: title,
        body: body,
        type: type,
        senderName: senderName,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt,
        link: link,
        resourceType: resourceType,
        resourceId: resourceId,
      );

  factory AppNotification.fromMap(Map<String, dynamic> map) => AppNotification(
        id: (map['id'] ?? '').toString().trim(),
        title: (map['title'] ?? '').toString().trim(),
        body: (map['body'] ?? map['message'] ?? '').toString().trim(),
        type: (map['type'] ?? '').toString().trim(),
        senderName: (map['sender_name'] ?? '').toString().trim(),
        isRead: map['is_read'] == true,
        createdAt: DateTime.tryParse((map['created_at'] ?? '').toString()),
        link: (map['link'] ?? '').toString().trim(),
        resourceType: (map['resource_type'] ?? '').toString().trim(),
        resourceId: (map['resource_id'] ?? '').toString().trim(),
      );
}

/// The inbox answer: the newest rows plus the unread total across the whole
/// inbox (the list is capped, the badge must not be).
class NotificationsResult {
  const NotificationsResult({required this.items, required this.unreadCount});

  final List<AppNotification> items;
  final int unreadCount;

  factory NotificationsResult.fromPayload(Map<String, dynamic> payload) {
    final raw = payload['notifications'];
    final items = raw is List
        ? raw
            .whereType<Map>()
            .map((row) =>
                AppNotification.fromMap(Map<String, dynamic>.from(row)))
            .where((item) => item.id.isNotEmpty)
            .toList(growable: false)
        : const <AppNotification>[];
    final rawCount = payload['unread_count'];
    final count = rawCount is num
        ? rawCount.round()
        : int.tryParse('${rawCount ?? ''}') ??
            items.where((item) => !item.isRead).length;
    return NotificationsResult(
        items: items, unreadCount: count < 0 ? 0 : count);
  }
}

/// Arabic relative time for an inbox row («منذ ٥ دقائق» in western digits,
/// matching the rest of the app). [now] is passed in so build() never reads
/// the clock and tests can pin the wording.
String notificationRelativeTime(DateTime? createdAt, DateTime now) {
  if (createdAt == null) return '';
  final diff = now.difference(createdAt.toLocal());
  if (diff.isNegative || diff.inMinutes < 1) return 'الآن';
  if (diff.inMinutes < 60) {
    final minutes = diff.inMinutes;
    return minutes == 1 ? 'منذ دقيقة' : 'منذ $minutes دقيقة';
  }
  if (diff.inHours < 24) {
    final hours = diff.inHours;
    return hours == 1
        ? 'منذ ساعة'
        : hours == 2
            ? 'منذ ساعتين'
            : 'منذ $hours ساعة';
  }
  if (diff.inDays < 7) {
    final days = diff.inDays;
    return days == 1
        ? 'منذ يوم'
        : days == 2
            ? 'منذ يومين'
            : 'منذ $days أيام';
  }
  if (diff.inDays < 30) {
    final weeks = diff.inDays ~/ 7;
    return weeks == 1 ? 'منذ أسبوع' : 'منذ $weeks أسابيع';
  }
  final local = createdAt.toLocal();
  return '${local.day}/${local.month}/${local.year}';
}
