import 'dart:async';

import 'package:flutter/services.dart';

/// What a shared link asks the app to open. The web's routes are the source
/// of truth (`#/quiz/<id>`, `#/profile/<id>`, `#/offer/<slug>`,
/// `#/join/<code>`, `#/dashboard/<tab>`, `#/legal/<page>`), and notification
/// rows store the same hash routes in `notifications.link`
/// (`/#/rewards`, `/#/profile`, `/#/offer/<slug>`), so one parser serves
/// app links, push taps and the inbox.
enum DeepLinkKind { quiz, profile, offer, classroomJoin, tab, legal, referral }

class DeepLinkTarget {
  const DeepLinkTarget(this.kind, this.value, {this.challenge = false});

  final DeepLinkKind kind;

  /// Quiz id, profile id, offer slug, classroom code, tab id or legal page
  /// key. Empty only for a bare `#/profile` (the member's own account) and
  /// a bare `#/offers` list.
  final String value;

  /// The share link carried `challenge=true`: open the quiz framed as a
  /// friend's challenge, with the share-back door at the result.
  final bool challenge;

  @override
  bool operator ==(Object other) =>
      other is DeepLinkTarget &&
      other.kind == kind &&
      other.value == value &&
      other.challenge == challenge;

  @override
  int get hashCode => Object.hash(kind, value, challenge);

  @override
  String toString() =>
      'DeepLinkTarget($kind, $value${challenge ? ', challenge' : ''})';
}

/// Tab ids the shell can open, plus the web sections that exist but have no
/// app destination yet. The parser recognises the second set so the shell
/// can say so honestly instead of silently dropping the link; anything
/// outside both sets is unknown and parses to null (fail-soft).
const _shellTabs = {
  'landing',
  'explore',
  'categories',
  'create',
  'my-quizzes',
  'study-hub',
  'bookmarks',
  'classrooms',
  'community',
  'messages',
  'billing',
  'notifications',
  'analytics',
  'admin',
  'leaderboard',
  'achievements',
  'rewards',
  'daily-tasks',
  'store',
  'offers',
  'aichat',
  'whiteboard',
  'mock-exam',
  'error-bank',
  'knowledge-duel',
  'customization',
  'settings',
  'support',
  'profile',
};

/// Web sections with no app destination yet. Empty today: customization
/// has been a shell tab since the profile pack, and the timed doors
/// (mock-exam / error-bank / knowledge-duel) are shell tabs too.
const _webOnlyTabs = <String>{};

/// Older or shorter names the web and shared links use for the same door.
const _tabAliases = {
  'home': 'landing',
  'discover': 'explore',
  'library': 'my-quizzes',
  'saved': 'bookmarks',
  'inbox': 'notifications',
  'games': 'rewards',
  'arcade': 'rewards',
  'daily': 'daily-tasks',
  'tasks': 'daily-tasks',
  'cosmo': 'aichat',
};

const _legalPages = {
  'terms',
  'privacy',
  'cookies',
  'acceptable-use',
  'contact',
  'portfolio',
};

String? _validId(String? value, {int maxLength = 128}) {
  final id = value?.trim() ?? '';
  if (id.isEmpty ||
      id.length > maxLength ||
      !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(id)) {
    return null;
  }
  return id;
}

/// The same id shape parsed links must pass, for callers building a
/// target from stored columns instead of a link.
bool isValidDeepLinkId(String value) => _validId(value) != null;

bool _isChallenge(Map<String, String> params) =>
    (params['challenge'] ?? '').toLowerCase() == 'true';

DeepLinkTarget? _referralTarget(Map<String, String> params) {
  final code = _validId(params['ref'] ?? params['referral'], maxLength: 256);
  return code == null ? null : DeepLinkTarget(DeepLinkKind.referral, code);
}

DeepLinkTarget? _targetFromSegments(List<String> segments,
    {bool challenge = false}) {
  if (segments.isEmpty) return null;
  final head = segments.first.toLowerCase();
  final second = segments.length >= 2 ? segments[1] : null;
  switch (head) {
    case 'quiz':
      final id = _validId(second);
      return id == null
          ? null
          : DeepLinkTarget(DeepLinkKind.quiz, id, challenge: challenge);
    case 'referral':
      final code = _validId(second, maxLength: 256);
      return code == null ? null : DeepLinkTarget(DeepLinkKind.referral, code);
    case 'profile':
      if (second == null) return const DeepLinkTarget(DeepLinkKind.profile, '');
      final id = _validId(second);
      return id == null ? null : DeepLinkTarget(DeepLinkKind.profile, id);
    case 'offer':
      final slug = _validId(second);
      return slug == null ? null : DeepLinkTarget(DeepLinkKind.offer, slug);
    case 'offers':
      return const DeepLinkTarget(DeepLinkKind.offer, '');
    case 'join':
      final code = _validId(second, maxLength: 32);
      return code == null
          ? null
          : DeepLinkTarget(DeepLinkKind.classroomJoin, code);
    case 'legal':
      final page = second?.trim().toLowerCase() ?? '';
      return _legalPages.contains(page)
          ? DeepLinkTarget(DeepLinkKind.legal, page)
          : null;
    case 'dashboard':
      return second == null ? null : _tabTarget(second);
    default:
      return _tabTarget(head);
  }
}

DeepLinkTarget? _tabTarget(String raw) {
  final name = raw.trim().toLowerCase();
  final tab = _tabAliases[name] ?? name;
  if (_shellTabs.contains(tab) || _webOnlyTabs.contains(tab)) {
    return DeepLinkTarget(DeepLinkKind.tab, tab);
  }
  return null;
}

/// Parses a shared link, a push payload link or a stored notification link
/// into the place it asks for, or null when the link is foreign, malformed
/// or points somewhere the app does not know. Never throws: an unknown link
/// is a no-op, not a crash.
DeepLinkTarget? parseDeepLink(String rawLink) {
  final raw = rawLink.trim();
  if (raw.isEmpty) return null;

  // Stored notification links are same-app hash routes (`/#/rewards`).
  // They carry no host to trust or distrust; the route itself is checked
  // against the known set below, so a stored link can never become an
  // open redirect.
  if (raw.startsWith('#/') || raw.startsWith('/#/')) {
    final hash = raw.startsWith('/#') ? raw.substring(2) : raw.substring(1);
    final uri = Uri.tryParse(hash);
    if (uri == null) return null;
    final queryQuiz = _validId(uri.queryParameters['quiz']);
    if (queryQuiz != null) {
      return DeepLinkTarget(DeepLinkKind.quiz, queryQuiz,
          challenge: _isChallenge(uri.queryParameters));
    }
    final segments =
        uri.pathSegments.where((part) => part.trim().isNotEmpty).toList();
    return _targetFromSegments(segments,
            challenge: _isChallenge(uri.queryParameters)) ??
        _referralTarget(uri.queryParameters);
  }

  final uri = Uri.tryParse(raw);
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (uri.scheme != 'https' && uri.scheme != 'quizspace') return null;
  const trustedHosts = {
    'quiz-space.live',
    'www.quiz-space.live',
    'quiz-space-app.pages.dev',
    'quiz-space-share.pages.dev',
  };
  if (uri.scheme == 'https' && !trustedHosts.contains(host)) return null;

  final queryQuiz = _validId(uri.queryParameters['quiz']);
  if (queryQuiz != null) {
    return DeepLinkTarget(DeepLinkKind.quiz, queryQuiz,
        challenge: _isChallenge(uri.queryParameters));
  }
  final referral = _referralTarget(uri.queryParameters);
  if (referral != null) return referral;
  final queryProfile = _validId(uri.queryParameters['profile']);
  if (queryProfile != null) {
    return DeepLinkTarget(DeepLinkKind.profile, queryProfile);
  }
  final queryTab = uri.queryParameters['tab'];
  if (queryTab != null && queryTab.trim().isNotEmpty) {
    final target = _tabTarget(queryTab);
    if (target != null) return target;
  }

  final fragments = uri.fragment
      .split('/')
      .where((part) => part.trim().isNotEmpty)
      .toList(growable: false);
  if (fragments.isNotEmpty) {
    // A fragment may carry its own query (`#/dashboard/explore?tab=…`);
    // only the route part names the place.
    final cleaned = [
      for (final part in fragments) part.split('?').first,
    ].where((part) => part.trim().isNotEmpty).toList(growable: false);
    // A malformed fragment query (`?x=%`) made splitQueryString throw,
    // breaking the never-throws contract; it simply names no place.
    Map<String, String> fragmentQuery = const {};
    if (uri.fragment.contains('?')) {
      try {
        fragmentQuery =
            Uri.splitQueryString(uri.fragment.split('?').sublist(1).join('?'));
      } catch (_) {
        return null;
      }
    }
    final target =
        _targetFromSegments(cleaned, challenge: _isChallenge(fragmentQuery));
    if (target != null) return target;
    final fragmentReferral = _referralTarget(fragmentQuery);
    if (fragmentReferral != null) return fragmentReferral;
  }

  // The custom scheme carries the route as its host:
  // quizspace://quiz/<id>, quizspace://join/<code>.
  final segments = [
    if (uri.scheme == 'quizspace' && host.isNotEmpty) host,
    ...uri.pathSegments.where((part) => part.trim().isNotEmpty),
  ];
  // The share pages live under /share/quiz?quiz=… (handled by the query
  // above); a bare /share/… path names no place on its own.
  if (segments.isNotEmpty && segments.first == 'share') return null;
  return _targetFromSegments(segments,
      challenge: _isChallenge(uri.queryParameters));
}

/// The login-approval challenge a push tap asks for, or null when the link
/// is not an approval link. Kept out of [DeepLinkKind] on purpose: the
/// shell's router is exhaustive over that enum and an approval is not a
/// shell destination - the security gate owns it, and the shell treats the
/// link as a quiet no-op while the gate opens the number choices.
/// Accepted shapes: `quizspace://security-approval/<id>`,
/// `https://www.quiz-space.live/#/security-approval/<id>` and the stored
/// hash route `/#/security-approval/<id>`. The id is validated, never
/// trusted: the gate re-fetches pending approvals from the server and only
/// shows one the server still lists.
String? securityApprovalChallengeIdFromLink(String rawLink) {
  final raw = rawLink.trim();
  if (raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null) return null;
  List<String> segments;
  if (uri.scheme == 'quizspace') {
    segments = [
      uri.host.toLowerCase(),
      ...uri.pathSegments.where((part) => part.trim().isNotEmpty),
    ];
  } else if (raw.startsWith('#/') || raw.startsWith('/#/')) {
    final hash = raw.startsWith('/#') ? raw.substring(2) : raw.substring(1);
    final hashUri = Uri.tryParse(hash);
    if (hashUri == null) return null;
    segments =
        hashUri.pathSegments.where((part) => part.trim().isNotEmpty).toList();
  } else if (uri.scheme == 'https') {
    const trustedHosts = {
      'quiz-space.live',
      'www.quiz-space.live',
      'quiz-space-app.pages.dev',
      'quiz-space-share.pages.dev',
    };
    if (!trustedHosts.contains(uri.host.toLowerCase())) return null;
    segments = uri.fragment
        .split('/')
        .map((part) => part.split('?').first)
        .where((part) => part.trim().isNotEmpty)
        .toList();
  } else {
    return null;
  }
  if (segments.length != 2 || segments.first.toLowerCase() != 'security-approval') {
    return null;
  }
  return _validId(segments[1], maxLength: 64);
}

String securityApprovalLink(String challengeId) =>
    'quizspace://security-approval/$challengeId';

String? quizIdFromLink(String rawLink) {
  final target = parseDeepLink(rawLink);
  return target != null && target.kind == DeepLinkKind.quiz
      ? target.value
      : null;
}

class DeepLinkService {
  DeepLinkService._();

  static final instance = DeepLinkService._();

  static const _channel = EventChannel('io.quizspace.mobile/deep-links');
  final _controller = StreamController<String>.broadcast();
  StreamSubscription<dynamic>? _platformSubscription;
  String? _pendingLink;
  bool _started = false;

  Stream<String> get links => _controller.stream;

  void start() {
    if (_started) return;
    _started = true;
    _platformSubscription = _channel.receiveBroadcastStream().listen(
      (event) {
        final raw = event?.toString().trim() ?? '';
        if (raw.isEmpty) return;
        _pendingLink = raw;
        _controller.add(raw);
      },
      onError: (_, __) {
        // Deep links are optional; the app remains usable from its native shell.
      },
    );
  }

  /// A push notification that carries a link hands it to the same router the
  /// app links use, so a tap lands on the same screen a shared link would.
  void deliver(String link) {
    final raw = link.trim();
    if (raw.isEmpty) return;
    _pendingLink = raw;
    _controller.add(raw);
  }

  String? takePendingLink() {
    final link = _pendingLink;
    _pendingLink = null;
    return link;
  }

  /// Clears the pending slot when the live shell already handled this exact
  /// link from the stream. Without it the pending copy survived and the
  /// next shell (next account after sign-out/in) replayed the previous
  /// account's target.
  void consumePendingIfMatches(String link) {
    if (_pendingLink == link) _pendingLink = null;
  }

  /// Consumes the pending link only when it is a login-approval link, so
  /// the security gate can claim a cold-start approval tap without stealing
  /// a shared quiz/profile link the shell is about to open.
  String? takePendingApprovalChallengeId() {
    final link = _pendingLink;
    if (link == null) return null;
    final challengeId = securityApprovalChallengeIdFromLink(link);
    if (challengeId == null) return null;
    _pendingLink = null;
    return challengeId;
  }

  void dispose() {
    _platformSubscription?.cancel();
    _controller.close();
  }
}
