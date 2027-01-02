// Explore ordering, ported from the web: the five sorts of
// ExploreSection (newest / topRated / mostSolved / alpha / forYou) and
// the forYouFeed scoring, run over the public page the phone holds.
// Pure functions over QuizModel so tests pin the web's arithmetic.

import 'dart:math' as math;

import '../models/parity_depth3b_models.dart';
import '../models/profile_models.dart';

enum ExploreSort { forYou, newest, topRated, mostSolved, alpha }

const Map<ExploreSort, String> exploreSortLabels = {
  // «لك» alone was a word nobody can read as a control; the chip says what
  // it does (main, 2026-12-27).
  ExploreSort.forYou: 'مقترح لك',
  ExploreSort.newest: 'الأحدث',
  ExploreSort.topRated: 'الأعلى تقييمًا',
  ExploreSort.mostSolved: 'الأكثر حلًا',
  ExploreSort.alpha: 'أبجديًا',
};

ExploreSort exploreSortFromName(String name) => switch (name) {
      'newest' => ExploreSort.newest,
      'topRated' => ExploreSort.topRated,
      'mostSolved' => ExploreSort.mostSolved,
      'alpha' => ExploreSort.alpha,
      'forYou' => ExploreSort.forYou,
      _ => ExploreSort.newest,
    };

/// Arabic-aware title key for the alpha sort: the web leans on
/// Intl.Collator('ar'); Dart has none, so titles fold hamza/taa-marbuta/
/// alef-maqsura variants and strip diacritics/tatweel before comparing,
/// which lands everyday titles in the order a reader expects.
String arabicSortKey(String raw) {
  final buffer = StringBuffer();
  // Rune ints, not one-char strings: this runs per title on the
  // discover page, and allocating a String per rune (plus a string
  // switch) was the bulk of its cost.
  for (final rune in raw.trim().toLowerCase().runes) {
    switch (rune) {
      case 0x0625 || 0x0623 || 0x0622 || 0x0671: // إ أ آ ٱ
        buffer.writeCharCode(0x0627); // ا
      case 0x0629: // ة
        buffer.writeCharCode(0x0647); // ه
      case 0x0649 || 0x0626: // ى ئ
        buffer.writeCharCode(0x064A); // ي
      case 0x0624: // ؤ
        buffer.writeCharCode(0x0648); // و
      case 0x0640: // ـ tatweel carries no order
        break;
      default:
        // Arabic diacritics U+064B..U+0652 and superscript alef U+0670.
        if (rune >= 0x064B && rune <= 0x0652 || rune == 0x0670) break;
        buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

int _newestFirst(QuizModel a, QuizModel b) {
  final left = a.createdAt;
  final right = b.createdAt;
  if (left == null && right == null) return 0;
  if (left == null) return 1;
  if (right == null) return -1;
  return right.compareTo(left);
}

/// One ranked quiz with the reason it sits where it sits in «لك».
class RankedQuiz {
  const RankedQuiz({required this.quiz, this.reasonLabel});

  final QuizModel quiz;
  final String? reasonLabel;
}

const Map<String, String> _reasonLabels = {
  'followed': 'من صانع تتابعه',
  'subject': 'قريب من موادك',
  'popular': 'ناس كتير حلّته',
  'new': 'جديد على المنصة',
};

/// The web's forYouFeed score for one quiz. [subjectAffinity] counts how
/// often the member completed/bookmarked each subject; [now] is injected
/// so tests are deterministic and build() never reads the clock.
({double score, String? reason}) forYouScore(
  QuizModel quiz, {
  required ExploreSignals signals,
  required Map<String, int> subjectAffinity,
  required DateTime now,
}) {
  var score = 0.0;
  String? reason;
  var bestReasonWeight = 0.0;
  void offer(String candidate, double weight) {
    if (weight > bestReasonWeight) {
      bestReasonWeight = weight;
      reason = candidate;
    }
  }

  if (quiz.creatorId.isNotEmpty &&
      signals.followedCreatorIds.contains(quiz.creatorId)) {
    score += 4;
    offer('followed', 4);
  }
  final subject = quiz.category.trim();
  final affinity = subject.isEmpty ? 0 : (subjectAffinity[subject] ?? 0);
  if (affinity > 0) {
    final weight = math.min(3.0, 1 + _log2(1 + affinity));
    score += weight;
    offer('subject', weight);
  }
  final popularity = math.min(1.5, _log10(1 + quiz.totalPlays) * 0.5);
  score += popularity;
  if (quiz.totalPlays >= 20) offer('popular', popularity);
  if (quiz.ratingsCount >= 3) {
    score += math.max(0.0, quiz.averageRating - 3) * 0.4;
  }
  final created = quiz.createdAt;
  if (created != null) {
    final ageDays = now.difference(created).inHours / 24;
    if (ageDays >= 0 && ageDays <= 14) {
      final weight = 1 - ageDays / 14;
      score += weight;
      offer('new', weight);
    }
  }
  if (signals.completedQuizIds.contains(quiz.id)) score -= 2.5;
  if (signals.bookmarkedQuizIds.contains(quiz.id)) score += 0.5;
  if (quiz.questionsCount == 0) score -= 3;
  return (score: score, reason: reason);
}

double _log2(num value) => math.log(value) / math.ln2;
double _log10(num value) => math.log(value) / math.ln10;

/// Subject affinity from the loaded page: completed + bookmarked quizzes
/// vote for their subject, as the web counts them.
Map<String, int> subjectAffinityOf(
    List<QuizModel> catalog, ExploreSignals signals) {
  final affinity = <String, int>{};
  for (final quiz in catalog) {
    if (!signals.completedQuizIds.contains(quiz.id) &&
        !signals.bookmarkedQuizIds.contains(quiz.id)) {
      continue;
    }
    final subject = quiz.category.trim();
    if (subject.isEmpty) continue;
    affinity[subject] = (affinity[subject] ?? 0) + 1;
  }
  return affinity;
}

/// Orders [quizzes] by [sort]. Ties keep the server's newest-first
/// order (stable by original index), as the web's sorts do.
List<RankedQuiz> rankExploreQuizzes(
  List<QuizModel> quizzes,
  ExploreSort sort, {
  ExploreSignals signals = const ExploreSignals(),
  DateTime? now,
}) {
  final indexed = [
    for (var i = 0; i < quizzes.length; i++) (index: i, quiz: quizzes[i]),
  ];
  int stable(int order, int a, int b) => order != 0 ? order : a.compareTo(b);

  switch (sort) {
    case ExploreSort.newest:
      indexed.sort(
          (a, b) => stable(_newestFirst(a.quiz, b.quiz), a.index, b.index));
      return [for (final row in indexed) RankedQuiz(quiz: row.quiz)];
    case ExploreSort.topRated:
      indexed.sort((a, b) {
        final byRating = b.quiz.averageRating.compareTo(a.quiz.averageRating);
        if (byRating != 0) return byRating;
        final byCount = b.quiz.ratingsCount.compareTo(a.quiz.ratingsCount);
        if (byCount != 0) return byCount;
        return stable(_newestFirst(a.quiz, b.quiz), a.index, b.index);
      });
      return [for (final row in indexed) RankedQuiz(quiz: row.quiz)];
    case ExploreSort.mostSolved:
      indexed.sort((a, b) {
        final byPlays = b.quiz.totalPlays.compareTo(a.quiz.totalPlays);
        if (byPlays != 0) return byPlays;
        return stable(_newestFirst(a.quiz, b.quiz), a.index, b.index);
      });
      return [for (final row in indexed) RankedQuiz(quiz: row.quiz)];
    case ExploreSort.alpha:
      // Each title's key is folded once, up front: folding inside the
      // comparator re-ran the whole normalization O(n log n) times —
      // two fresh keys per comparison — on every discover rebuild.
      final keyed = [
        for (final row in indexed)
          (
            index: row.index,
            quiz: row.quiz,
            key: arabicSortKey(row.quiz.title)
          ),
      ]..sort((a, b) {
          final byTitle = a.key.compareTo(b.key);
          if (byTitle != 0) return byTitle;
          return stable(_newestFirst(a.quiz, b.quiz), a.index, b.index);
        });
      return [for (final row in keyed) RankedQuiz(quiz: row.quiz)];
    case ExploreSort.forYou:
      final affinity = subjectAffinityOf(quizzes, signals);
      final at = now ?? DateTime.now();
      final scored = [
        for (final row in indexed)
          (
            index: row.index,
            quiz: row.quiz,
            scored: forYouScore(row.quiz,
                signals: signals, subjectAffinity: affinity, now: at),
          ),
      ];
      scored.sort((a, b) {
        final byScore = b.scored.score.compareTo(a.scored.score);
        return byScore != 0 ? byScore : a.index.compareTo(b.index);
      });
      return [
        for (final row in scored)
          RankedQuiz(
            quiz: row.quiz,
            reasonLabel: row.scored.reason == null
                ? null
                : _reasonLabels[row.scored.reason],
          ),
      ];
  }
}

/// The tag chips: the catalog's own tags by frequency, top ten, as the
/// web derives them. A chip therefore always has results behind it.
List<String> exploreTopTags(List<QuizModel> quizzes, {int cap = 10}) {
  final counts = <String, int>{};
  for (final quiz in quizzes) {
    for (final tag in quiz.tags) {
      final trimmed = tag.trim();
      if (trimmed.isEmpty) continue;
      counts[trimmed] = (counts[trimmed] ?? 0) + 1;
    }
  }
  final tags = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : a.compareTo(b);
    });
  return tags.take(cap < 0 ? 0 : cap).toList(growable: false);
}
