// Parity Pack 4 models: community posts, direct messages, report/block,
// as the session function returns them.
//
// Parsers are fail-soft in the house style: a missing or mistyped field
// reads as empty/null, never as the word "null" and never as an invented
// zero where the server did not answer. The server strips what the web
// leaks (the whole liked_by array, viewer lists for non-admins), so the
// models only carry counts and the member's own state.

int _int(dynamic value) =>
    value is num ? value.round() : int.tryParse('${value ?? ''}') ?? 0;

int? _intOrNull(dynamic value) => value == null
    ? null
    : (value is num ? value.round() : int.tryParse('$value'));

String _text(dynamic value) => value is String ? value.trim() : '';

DateTime? _date(dynamic value) =>
    value is String ? DateTime.tryParse(value) : null;

List<Map<String, dynamic>> _maps(dynamic value) => value is List
    ? value
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false)
    : const [];

/// The six reactions, in the web's picker order, with the Arabic labels
/// the web prints (ExtraFeatures REACTION_META).
const communityReactionOrder = ['like', 'love', 'laugh', 'wow', 'sad', 'fire'];

const communityReactionLabels = <String, String>{
  'like': 'إعجاب',
  'love': 'حب',
  'laugh': 'ضحك',
  'wow': 'إعجاب شديد',
  'sad': 'حزن',
  'fire': 'نار',
};

/// Report reasons, matching the content_reports check constraint.
const contentReportReasons = <String, String>{
  'spam': 'محتوى مزعج أو مكرر',
  'harassment': 'مضايقة أو تنمر',
  'hate': 'خطاب كراهية',
  'sexual': 'محتوى جنسي',
  'violence': 'عنف أو تهديد',
  'scam': 'احتيال أو نصب',
  'other': 'سبب آخر',
};

/// One community post. [viewsCount] is null for non-admins — viewer
/// insights are admin-only on the web and stay that way here.
class CommunityPost {
  const CommunityPost({
    required this.id,
    required this.text,
    required this.authorId,
    required this.authorName,
    this.authorPhotoUrl = '',
    this.authorCustomId = '',
    this.authorFrameId = '',
    this.authorBadgeTier = 'none',
    this.likeCount = 0,
    this.likedByMe = false,
    this.reactions = const {},
    this.myReaction,
    this.isMine = false,
    this.canEdit = false,
    this.canDelete = false,
    this.canEditUntil,
    this.viewsCount,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String text;
  final String authorId;
  final String authorName;
  final String authorPhotoUrl;
  final String authorCustomId;
  final String authorFrameId;
  final String authorBadgeTier;
  final int likeCount;
  final bool likedByMe;

  /// Reaction name → count, only the reactions somebody used.
  final Map<String, int> reactions;
  final String? myReaction;
  final bool isMine;

  /// The web's 2-minute owner window (admins any time), decided
  /// server-side so the buttons never promise what the RPC refuses.
  final bool canEdit;
  final bool canDelete;
  final DateTime? canEditUntil;
  final int? viewsCount;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Whether edit is still open at [now]. The server's [canEdit] is a
  /// snapshot from load time; a feed kept alive past the owner's
  /// 2-minute window must stop offering edit/delete instead of
  /// promising what the RPC now refuses. Admins are exempt from the
  /// window (the server sets [canEditUntil] for owners regardless).
  bool canEditAt(DateTime now, {required bool isAdmin}) =>
      canEdit &&
      (isAdmin || canEditUntil == null || now.isBefore(canEditUntil!));

  /// Delete shares the owner's window; see [canEditAt].
  bool canDeleteAt(DateTime now, {required bool isAdmin}) =>
      canDelete &&
      (isAdmin || canEditUntil == null || now.isBefore(canEditUntil!));

  int get reactionTotal =>
      reactions.values.fold(0, (sum, count) => sum + count);

  /// What the reaction row prints: the six-reaction total, falling back
  /// to the older like count for posts that predate reactions (the web's
  /// own total rule).
  int get displayTotal => reactionTotal > 0 ? reactionTotal : likeCount;

  factory CommunityPost.fromMap(Map<String, dynamic> map) {
    final rawReactions = map['reactions'];
    final reactions = <String, int>{};
    if (rawReactions is Map) {
      for (final entry in rawReactions.entries) {
        final name = '${entry.key}';
        final count = _int(entry.value);
        if (communityReactionOrder.contains(name) && count > 0) {
          reactions[name] = count;
        }
      }
    }
    final myReaction = _text(map['my_reaction']);
    return CommunityPost(
      id: _text(map['id']),
      text: _text(map['text']),
      authorId: _text(map['author_id']),
      authorName: _text(map['author_name']).isEmpty
          ? 'عضو QuizSpace'
          : _text(map['author_name']),
      authorPhotoUrl: _text(map['author_photo_url']),
      authorCustomId: _text(map['author_custom_id']),
      authorFrameId: _text(map['author_frame_id']),
      authorBadgeTier: _text(map['author_badge_tier']).isEmpty
          ? 'none'
          : _text(map['author_badge_tier']),
      likeCount: _int(map['like_count']),
      likedByMe: map['liked_by_me'] == true,
      reactions: reactions,
      myReaction:
          communityReactionOrder.contains(myReaction) ? myReaction : null,
      isMine: map['is_mine'] == true,
      canEdit: map['can_edit'] == true,
      canDelete: map['can_delete'] == true,
      canEditUntil: _date(map['can_edit_until']),
      viewsCount: _intOrNull(map['views_count']),
      createdAt: _date(map['created_at']),
      updatedAt: _date(map['updated_at']),
    );
  }

  CommunityPost copyWith({
    String? text,
    Map<String, int>? reactions,
    String? myReaction,
    bool clearMyReaction = false,
    int? likeCount,
    bool? likedByMe,
    DateTime? updatedAt,
  }) =>
      CommunityPost(
        id: id,
        text: text ?? this.text,
        authorId: authorId,
        authorName: authorName,
        authorPhotoUrl: authorPhotoUrl,
        authorCustomId: authorCustomId,
        authorFrameId: authorFrameId,
        authorBadgeTier: authorBadgeTier,
        likeCount: likeCount ?? this.likeCount,
        likedByMe: likedByMe ?? this.likedByMe,
        reactions: reactions ?? this.reactions,
        myReaction: clearMyReaction ? null : (myReaction ?? this.myReaction),
        isMine: isMine,
        canEdit: canEdit,
        canDelete: canDelete,
        canEditUntil: canEditUntil,
        viewsCount: viewsCount,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  /// The optimistic local toggle, mirroring toggle_post_reaction: same
  /// reaction again removes it, a different one moves the count.
  CommunityPost toggledReaction(String reaction) {
    final next = Map<String, int>.from(reactions);
    final previous = myReaction;
    if (previous == reaction) {
      final count = (next[reaction] ?? 1) - 1;
      if (count <= 0) {
        next.remove(reaction);
      } else {
        next[reaction] = count;
      }
      return copyWith(reactions: next, clearMyReaction: true);
    }
    if (previous != null) {
      final count = (next[previous] ?? 1) - 1;
      if (count <= 0) {
        next.remove(previous);
      } else {
        next[previous] = count;
      }
    }
    next[reaction] = (next[reaction] ?? 0) + 1;
    return copyWith(reactions: next, myReaction: reaction);
  }
}

/// One feed page plus the cursor for the next, older page.
class CommunityFeedPage {
  const CommunityFeedPage({
    required this.posts,
    this.isAdmin = false,
    this.blocksAvailable = false,
    this.nextCursorCreatedAt,
    this.nextCursorId,
  });

  final List<CommunityPost> posts;
  final bool isAdmin;

  /// False until the report/block migration lands on the server; the
  /// report/block doors hide instead of promising what cannot land.
  final bool blocksAvailable;
  final String? nextCursorCreatedAt;
  final String? nextCursorId;

  bool get hasMore => nextCursorId != null && nextCursorCreatedAt != null;

  factory CommunityFeedPage.fromPayload(Map<String, dynamic> payload) {
    final cursor = payload['next_cursor'];
    final cursorMap = cursor is Map ? Map<String, dynamic>.from(cursor) : null;
    return CommunityFeedPage(
      posts: _maps(payload['posts'])
          .map(CommunityPost.fromMap)
          .where((post) => post.id.isNotEmpty && post.text.isNotEmpty)
          .toList(growable: false),
      isAdmin: payload['is_admin'] == true,
      blocksAvailable: payload['blocks_available'] == true,
      nextCursorCreatedAt: cursorMap == null
          ? null
          : (_text(cursorMap['created_at']).isEmpty
              ? null
              : _text(cursorMap['created_at'])),
      nextCursorId: cursorMap == null
          ? null
          : (_text(cursorMap['id']).isEmpty ? null : _text(cursorMap['id'])),
    );
  }
}

/// Admin viewer insights for one post.
class CommunityInsights {
  const CommunityInsights({required this.viewsCount, required this.viewers});

  final int viewsCount;
  final List<({String userId, String userName, DateTime? createdAt})> viewers;

  factory CommunityInsights.fromPayload(Map<String, dynamic> payload) =>
      CommunityInsights(
        viewsCount: _int(payload['views_count']),
        viewers: _maps(payload['viewers'])
            .map((row) => (
                  userId: _text(row['user_id']),
                  userName: _text(row['user_name']).isEmpty
                      ? 'عضو QuizSpace'
                      : _text(row['user_name']),
                  createdAt: _date(row['created_at']),
                ))
            .toList(growable: false),
      );
}

/// A member as the social screens show them (thread contact, blocked row).
class SocialMember {
  const SocialMember({
    required this.uid,
    required this.name,
    this.photoUrl = '',
    this.customId = '',
    this.frameId = '',
  });

  final String uid;
  final String name;
  final String photoUrl;
  final String customId;
  final String frameId;

  factory SocialMember.fromMap(Map<String, dynamic> map) => SocialMember(
        uid: _text(map['uid']),
        name: _text(map['name']).isEmpty ? 'عضو QuizSpace' : _text(map['name']),
        photoUrl: _text(map['photo_url']),
        customId: _text(map['custom_id']),
        frameId: _text(map['frame_id']),
      );
}

/// One conversation in the inbox list.
class DmThread {
  const DmThread({
    required this.contact,
    required this.lastText,
    this.lastAt,
    this.lastIsMine = false,
    this.unreadCount = 0,
  });

  final SocialMember contact;
  final String lastText;
  final DateTime? lastAt;
  final bool lastIsMine;
  final int unreadCount;

  factory DmThread.fromMap(Map<String, dynamic> map) => DmThread(
        contact: SocialMember(
          uid: _text(map['contact_id']),
          name: _text(map['contact_name']).isEmpty
              ? 'عضو QuizSpace'
              : _text(map['contact_name']),
          photoUrl: _text(map['contact_photo_url']),
          customId: _text(map['contact_custom_id']),
          frameId: _text(map['contact_frame_id']),
        ),
        lastText: _text(map['last_text']),
        lastAt: _date(map['last_at']),
        lastIsMine: map['last_is_mine'] == true,
        unreadCount: _int(map['unread_count']),
      );
}

class DmThreadsResult {
  const DmThreadsResult({
    required this.threads,
    required this.unreadTotal,
    this.blocksAvailable = false,
  });

  final List<DmThread> threads;
  final int unreadTotal;
  final bool blocksAvailable;

  factory DmThreadsResult.fromPayload(Map<String, dynamic> payload) =>
      DmThreadsResult(
        threads: _maps(payload['threads'])
            .map(DmThread.fromMap)
            .where((thread) => thread.contact.uid.isNotEmpty)
            .toList(growable: false),
        unreadTotal: _int(payload['unread_total']),
        blocksAvailable: payload['blocks_available'] == true,
      );
}

/// One direct message. [pending]/[failed] are local-only states for the
/// optimistic bubble; a failed send stays visible with a retry and is
/// never dressed as sent (the web learned that the hard way).
class DmMessage {
  const DmMessage({
    required this.id,
    required this.senderId,
    required this.receiverId,
    required this.text,
    this.isRead = false,
    this.isMine = false,
    this.createdAt,
    this.pending = false,
    this.failed = false,
    this.clientKey,
  });

  final String id;
  final String senderId;
  final String receiverId;
  final String text;
  final bool isRead;
  final bool isMine;
  final DateTime? createdAt;
  final bool pending;
  final bool failed;

  /// The idempotency key a retry reuses, so a send that landed but timed
  /// out returns the stored message instead of writing a twin.
  final String? clientKey;

  factory DmMessage.fromMap(Map<String, dynamic> map) => DmMessage(
        id: _text(map['id']),
        senderId: _text(map['sender_id']),
        receiverId: _text(map['receiver_id']),
        text: _text(map['text']),
        isRead: map['is_read'] == true,
        isMine: map['is_mine'] == true,
        createdAt: _date(map['created_at']),
      );

  DmMessage copyWith({bool? isRead, bool? pending, bool? failed}) => DmMessage(
        id: id,
        senderId: senderId,
        receiverId: receiverId,
        text: text,
        isRead: isRead ?? this.isRead,
        isMine: isMine,
        createdAt: createdAt,
        pending: pending ?? this.pending,
        failed: failed ?? this.failed,
        clientKey: clientKey,
      );
}

/// One conversation page: the contact, oldest-first messages, and the
/// cursor for the next, older page.
class DmConversationPage {
  const DmConversationPage({
    required this.contact,
    required this.messages,
    this.nextCursorCreatedAt,
    this.nextCursorId,
  });

  final SocialMember contact;
  final List<DmMessage> messages;
  final String? nextCursorCreatedAt;
  final String? nextCursorId;

  bool get hasMore => nextCursorId != null && nextCursorCreatedAt != null;

  factory DmConversationPage.fromPayload(Map<String, dynamic> payload) {
    final contact = payload['contact'];
    final cursor = payload['next_cursor'];
    final cursorMap = cursor is Map ? Map<String, dynamic>.from(cursor) : null;
    return DmConversationPage(
      contact: SocialMember.fromMap(
          contact is Map ? Map<String, dynamic>.from(contact) : const {}),
      messages: _maps(payload['messages'])
          .map(DmMessage.fromMap)
          .where((message) => message.id.isNotEmpty)
          .toList(growable: false),
      nextCursorCreatedAt: cursorMap == null
          ? null
          : (_text(cursorMap['created_at']).isEmpty
              ? null
              : _text(cursorMap['created_at'])),
      nextCursorId: cursorMap == null
          ? null
          : (_text(cursorMap['id']).isEmpty ? null : _text(cursorMap['id'])),
    );
  }
}

/// Relative Arabic time for posts and messages: «دلوقتي»، «من ٥ دقائق»
/// in words with plain digits, then the parity date for older rows.
/// [now] is injectable so tests never depend on the wall clock.
String socialTimeLabel(DateTime? value, {DateTime? now}) {
  if (value == null) return '';
  final reference = now ?? DateTime.now();
  final diff = reference.difference(value);
  if (diff.inSeconds < 60) return 'دلوقتي';
  if (diff.inMinutes < 60) {
    final minutes = diff.inMinutes;
    return minutes == 1 ? 'من دقيقة' : 'من $minutes دقيقة';
  }
  if (diff.inHours < 24) {
    final hours = diff.inHours;
    return hours == 1 ? 'من ساعة' : 'من $hours ساعة';
  }
  if (diff.inDays < 7) {
    final days = diff.inDays;
    return days == 1 ? 'من يوم' : 'من $days أيام';
  }
  final local = value.toLocal();
  const months = [
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];
  final base = '${local.day} ${months[local.month - 1]}';
  return local.year == reference.year ? base : '$base ${local.year}';
}

/// Clock label for a message bubble, 12-hour as the member reads time.
String socialClockLabel(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final period = local.hour < 12 ? 'صباحًا' : 'مساءً';
  return '$hour12:$minute $period';
}
