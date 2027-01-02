import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';
import '../models/quiz_models.dart' show QuizDetailModel;
import '../services/creator_draft_store.dart';
import '../services/extraction_errors.dart';
import '../services/extraction_job_store.dart';
import '../services/extraction_service.dart';
import '../services/mobile_ai_service.dart';
import '../widgets/ai_depth_widgets.dart';
import 'quiz_creation_screens.dart';
import 'quiz_file_process_screen.dart';
import 'profile_screen.dart'
    show
        ProfileCropResult,
        ProfileCropSheet,
        ProfileImageRules,
        shrinkProfileImagePng;

/// Arabic-Indic (٠١٢٣) and Eastern Arabic (۰۱۲۳) digits as the Western
/// digits every parse in this screen reads. An Arabic keyboard's
/// number row produces the former, and a digits-only formatter used
/// to swallow those keystrokes whole, leaving the time limit
/// untypeable.
@visibleForTesting
String normalizeCreatorDigits(String input) =>
    String.fromCharCodes(input.runes.map((rune) {
      if (rune >= 0x660 && rune <= 0x669) return 0x30 + rune - 0x660;
      if (rune >= 0x6F0 && rune <= 0x6F9) return 0x30 + rune - 0x6F0;
      return rune;
    }));

/// Digits only for the time limit, in either digit script: Arabic
/// digits are converted as typed instead of rejected, anything else
/// is dropped, and the cursor stays after the digits it followed.
@visibleForTesting
final TextInputFormatter creatorDigitsFormatter =
    TextInputFormatter.withFunction((oldValue, newValue) {
  final normalized = normalizeCreatorDigits(newValue.text);
  final digits = normalized.replaceAll(RegExp(r'[^0-9]'), '');
  final cursor = newValue.selection.baseOffset.clamp(0, normalized.length);
  final digitsBeforeCursor =
      normalized.substring(0, cursor).replaceAll(RegExp(r'[^0-9]'), '').length;
  return TextEditingValue(
    text: digits,
    selection: TextSelection.collapsed(offset: digitsBeforeCursor),
  );
});

/// The صح/خطأ slot an option text names, or null when it names
/// neither. A generated true/false can arrive keyed on `True`/`False`
/// (or on خطأ sitting in the first slot); the card and the server
/// carry صح first, خطأ second, so the key follows its own text.
@visibleForTesting
int? creatorTfKeyForOption(String text) {
  final trimmed = text.trim();
  final lower = trimmed.toLowerCase();
  if (trimmed == 'صح' || lower == 'true') return 0;
  if (trimmed == 'خطأ' || lower == 'false') return 1;
  return null;
}

/// What the review step says the category is. A cleared category
/// publishes as the default عام, so the review must not claim the
/// quiz goes out with no category at all.
@visibleForTesting
String creatorReviewCategoryLabel(String category) =>
    category.trim().isEmpty ? 'عام (الافتراضي)' : category.trim();

/// Whose local draft the dispose flush writes. The form's work
/// belongs to the member who was editing it; if the account switched
/// while the screen stood open, flushing under the new account would
/// hand them the previous member's draft.
@visibleForTesting
String creatorDraftFlushOwner({
  required String ownerId,
  required String currentId,
}) =>
    ownerId.isNotEmpty ? ownerId : currentId;

/// The time limit as typed, in minutes: an empty field is an open
/// quiz (0), exactly as the autosave already read it — clearing the
/// field used to strand the maker on «راجع الحد الزمني» until they
/// typed the 0 back. Null when what stands there is not a limit the
/// server carries (0–1440).
@visibleForTesting
int? creatorParseTimeLimit(String text) {
  final trimmed = normalizeCreatorDigits(text).trim();
  if (trimmed.isEmpty) return 0;
  final value = int.tryParse(trimmed);
  if (value == null || value < 0 || value > 1440) return null;
  return value;
}

/// An image link the card and the students' screens can actually
/// open, or '' when it is not one. A landed/restored figure or cover
/// can carry a relative path, a `data:` blob or another scheme
/// entirely; publishing it stored a broken picture (or refused the
/// whole quiz), and the review still called the cover «جاهز».
@visibleForTesting
String creatorSafeImageUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return '';
  }
  return trimmed;
}

/// Why the quiz's own fields cannot publish yet, in words, or null.
/// The fields cap typing (title 160, description 4000, category 80),
/// but a landed AI title, a restored draft or an edited quiz can
/// stand past those caps without a keystroke — the review used to
/// call that ready and let the save refuse it (or store it) cold.
@visibleForTesting
String? creatorPublishFieldError({
  required String title,
  required String description,
  required String category,
  required int questionCount,
}) {
  if (title.trim().length > 160) {
    return 'اسم الاختبار أطول من 160 حرف. قصّره من خطوة الأساسيات واحفظ تاني.';
  }
  if (description.trim().length > 4000) {
    return 'وصف الاختبار أطول من 4000 حرف. قصّره من خطوة الأساسيات واحفظ تاني.';
  }
  if (category.trim().length > 80) {
    return 'التصنيف أطول من 80 حرف. قصّره من خطوة الإعدادات واحفظ تاني.';
  }
  if (questionCount > 200) {
    return 'الاختبار فيه $questionCount سؤال، والحد الأقصى 200. احذف الزيادة قبل الحفظ.';
  }
  return null;
}

/// One question being edited in the creator. The type is the web's
/// (`mcq` | `tf` | `essay`); an essay carries a model answer instead of
/// options, and publishes in the web shape so the private-key trigger
/// stores that answer exactly as a web-created essay's.
class QuizQuestionDraft {
  QuizQuestionDraft({int optionCount = 4, this.type = 'mcq'})
      : question = TextEditingController(),
        modelAnswer = TextEditingController(),
        explanation = TextEditingController(),
        options = List.generate(optionCount, (_) => TextEditingController());

  final TextEditingController question;
  final TextEditingController modelAnswer;
  final TextEditingController explanation;
  final List<TextEditingController> options;
  int correctIndex = 0;
  String type;

  /// The figure printed inside this question in the source file, when the
  /// extractor attached one. A picture question without its picture cannot
  /// be answered, so the draft carries it through editing and publishing.
  String imageUrl = '';

  /// The figure that arrived with this question carried a link no
  /// screen can open, so it was not kept. Said on the card instead
  /// of publishing a broken picture in silence.
  bool imageUrlDropped = false;

  bool get isEssay => type == 'essay';

  /// Filled options the source carried beyond what this form can show
  /// (more than eight, or a true/false with more than صح/خطأ). Counted
  /// so the landing can disclose the cut instead of truncating silently.
  int droppedOptionCount = 0;

  /// The marked answer could not be carried faithfully (it sat on a
  /// blank option, past the shown options, or a type switch could not
  /// remap it). The question stays incomplete until the maker marks
  /// the correct option again — never silently re-keyed to option one.
  bool keyNeedsReview = false;

  /// The MCQ options set aside while this question is صح/خطأ, so
  /// switching back restores them and their key exactly.
  List<String>? _stashedOptions;
  int? _stashedCorrectIndex;

  /// Whether the stashed MCQ key itself still needed review when it
  /// was set aside. Restoring the options must restore that too: a
  /// round trip through صح/خطأ used to clear an untrusted landed key
  /// and make it publishable without the maker ever marking it.
  bool _stashedKeyNeedsReview = false;

  /// Options the card shows: a true/false question shows exactly two,
  /// however many controllers a previous MCQ left behind.
  int get visibleOptionCount =>
      type == 'tf' ? (options.length < 2 ? options.length : 2) : options.length;

  /// Anything worth autosaving, including what the draft store's own
  /// hasContent cannot see: filled options, a model answer, a figure,
  /// a non-default type or key.
  bool get hasContent =>
      question.text.trim().isNotEmpty ||
      modelAnswer.text.trim().isNotEmpty ||
      explanation.text.trim().isNotEmpty ||
      imageUrl.trim().isNotEmpty ||
      type != 'mcq' ||
      correctIndex != 0 ||
      keyNeedsReview ||
      droppedOptionCount > 0 ||
      options.any((option) => option.text.trim().isNotEmpty);

  /// Switches the question type, remapping the answer key instead of
  /// leaving it pointing at whatever now sits in its old slot.
  void setType(String value) {
    if (value == type) return;
    if (value == 'tf' && type == 'essay' && _stashedOptions != null) {
      // Back to صح/خطأ through an essay detour: the options still hold
      // the صح/خطأ pair and the stash still holds the MCQ they replaced.
      // Re-stashing here would overwrite the maker's MCQ options with
      // صح/خطأ and lose them for good.
      while (options.length < 2) {
        options.add(TextEditingController());
      }
      options[0].text = 'صح';
      options[1].text = 'خطأ';
      if (correctIndex < 0 || correctIndex > 1) {
        correctIndex = 0;
        keyNeedsReview = true;
      }
    } else if (value == 'tf') {
      _stashedOptions = options.map((option) => option.text).toList();
      _stashedCorrectIndex = correctIndex;
      _stashedKeyNeedsReview = keyNeedsReview;
      final marked = correctIndex >= 0 && correctIndex < options.length
          ? options[correctIndex].text.trim()
          : '';
      while (options.length < 2) {
        options.add(TextEditingController());
      }
      options[0].text = 'صح';
      options[1].text = 'خطأ';
      final mapped = creatorTfKeyForOption(marked);
      if (mapped != null) {
        correctIndex = mapped;
        // The text carried over, but a key that was already
        // untrusted stays untrusted in its new type.
        keyNeedsReview = _stashedKeyNeedsReview;
      } else {
        // The old key named an MCQ option صح/خطأ cannot carry — or
        // a blank slot, which names nothing at all. Default to صح
        // but stay incomplete until the maker marks it; a blank
        // mark used to clear the review flag and publish صح as a
        // key nobody chose.
        correctIndex = 0;
        keyNeedsReview = true;
      }
    } else if (value == 'mcq' &&
        (type == 'tf' || (type == 'essay' && _stashedOptions != null))) {
      // From صح/خطأ directly, or through an essay detour that kept the
      // stash: either way the MCQ options come back exactly as left.
      final stashed = _stashedOptions;
      if (stashed != null) {
        while (options.length < stashed.length) {
          options.add(TextEditingController());
        }
        for (var index = 0; index < options.length; index++) {
          options[index].text = index < stashed.length ? stashed[index] : '';
        }
        correctIndex = _stashedCorrectIndex ?? 0;
        keyNeedsReview = _stashedKeyNeedsReview;
        _stashedOptions = null;
        _stashedCorrectIndex = null;
        _stashedKeyNeedsReview = false;
      } else {
        while (options.length < 4) {
          options.add(TextEditingController());
        }
        if (correctIndex > 1) correctIndex = 0;
      }
    }
    type = value;
  }

  /// Adds one more MCQ option slot, up to the server's eight. The
  /// card used to offer exactly the slots the question landed with:
  /// a two-option question could never grow, and a manual one was
  /// stuck at four. True/false keeps its pair; an essay has none.
  bool addOption() {
    if (type != 'mcq' || options.length >= 8) return false;
    options.add(TextEditingController());
    return true;
  }

  /// Removes one MCQ option slot, down to the server's two. The key
  /// follows its own option when an earlier slot goes; removing the
  /// marked option itself flags the key for review instead of
  /// silently re-keying the question onto its neighbour.
  bool removeOptionAt(int index) {
    if (type != 'mcq' || options.length <= 2) return false;
    if (index < 0 || index >= options.length) return false;
    options.removeAt(index).dispose();
    if (index < correctIndex) {
      correctIndex--;
    } else if (index == correctIndex) {
      correctIndex = index.clamp(0, options.length - 1);
      keyNeedsReview = true;
    }
    return true;
  }

  /// A copy of this question for «نسخ السؤال»: same texts, options,
  /// key and review state, but never the stored row's id — two
  /// questions publishing under one id would fight over one row.
  QuizQuestionDraft duplicate() {
    final copy = QuizQuestionDraft(optionCount: options.length, type: type);
    copy.question.text = question.text;
    copy.modelAnswer.text = modelAnswer.text;
    copy.explanation.text = explanation.text;
    for (var index = 0; index < options.length; index++) {
      copy.options[index].text = options[index].text;
    }
    copy.correctIndex = correctIndex;
    copy.keyNeedsReview = keyNeedsReview;
    copy.droppedOptionCount = droppedOptionCount;
    copy.imageUrl = imageUrl;
    copy.imageUrlDropped = imageUrlDropped;
    copy._stashedOptions = _stashedOptions == null
        ? null
        : List<String>.of(_stashedOptions!);
    copy._stashedCorrectIndex = _stashedCorrectIndex;
    copy._stashedKeyNeedsReview = _stashedKeyNeedsReview;
    return copy;
  }

  /// The question's own id when this draft came from a quiz already stored, so
  /// an edit keeps the row the answer key is attached to.
  String? questionId;

  /// How many options the question actually carries: trailing blanks are
  /// unused slots, but a blank between filled options is a hole.
  int get keptOptionCount {
    // A true/false question carries exactly two options; extra filled
    // slots left over from switching an MCQ to صح/خطأ are not sent (the
    // server refuses a TF with more, in words that named no cause).
    if (type == 'tf') return options.length < 2 ? options.length : 2;
    var kept = options.length;
    while (kept > 2 && options[kept - 1].text.trim().isEmpty) {
      kept--;
    }
    return kept;
  }

  /// Complete enough to publish: an essay needs its text (the model answer
  /// is optional, manual grading works without one); the rest need every
  /// carried option filled — a blank option between filled ones used to
  /// publish as an empty choice, and a blank marked correct published an
  /// empty answer key nobody could ever match.
  bool get isComplete {
    if (question.text.trim().isEmpty) return false;
    if (isEssay) return true;
    if (keyNeedsReview) return false;
    final kept = keptOptionCount;
    // The server carries 2–8 options; a one-option question is not a
    // choice at all, however filled that option is.
    if (kept < 2) return false;
    if (correctIndex < 0 || correctIndex >= kept) return false;
    final texts = options
        .take(kept)
        .map((item) => item.text.trim())
        .toList(growable: false);
    if (texts.any((text) => text.isEmpty)) return false;
    // A true/false question is صح then خطأ and nothing else — the
    // pair every landing normalizes to. Edited option text («نعم /
    // لا», or the pair swapped under a key that did not follow)
    // must not publish as a TF the solving screen reads backwards.
    if (type == 'tf' && (texts[0] != 'صح' || texts[1] != 'خطأ')) {
      return false;
    }
    // Two identical options cannot both be graded fairly: the stored key
    // resolves to the first copy, so picking the second identical choice
    // would be marked wrong.
    return texts.toSet().length == texts.length;
  }

  /// The publish shape, plus — for the local autosave only — the
  /// editing state the publish shape cannot carry: the MCQ options
  /// set aside while the question is صح/خطأ or مقالي, and an essay's
  /// own options/key. Without them, closing the app mid-detour
  /// restored the essay/TF and silently threw the maker's MCQ
  /// options away. The draft-only keys never publish.
  Map<String, dynamic> toMap({bool forDraft = false}) {
    final map = _publishMap();
    if (!forDraft) return map;
    return {
      ...map,
      if (isEssay) ...{
        'draftOptions': options.map((option) => option.text).toList(),
        'draftCorrectIndex': correctIndex,
        'draftKeyNeedsReview': keyNeedsReview,
      },
      if (_stashedOptions != null) ...{
        'draftStashedOptions': _stashedOptions,
        'draftStashedCorrectIndex': _stashedCorrectIndex,
        'draftStashedKeyNeedsReview': _stashedKeyNeedsReview,
      },
      if (droppedOptionCount > 0)
        'draftDroppedOptionCount': droppedOptionCount,
    };
  }

  Map<String, dynamic> _publishMap() {
    if (isEssay) {
      return {
        if (questionId != null && questionId!.isNotEmpty) 'id': questionId!,
        'type': 'essay',
        'text': question.text.trim(),
        'question': question.text.trim(),
        'options': const <String>[],
        'correctIndex': 0,
        'correctAnswer': modelAnswer.text.trim(),
        if (explanation.text.trim().isNotEmpty)
          'explanation': explanation.text.trim(),
        if (creatorSafeImageUrl(imageUrl).isNotEmpty)
          'imageUrl': creatorSafeImageUrl(imageUrl),
      };
    }
    // Trailing blank options are not part of the question: a two-option quiz
    // stays a two-option quiz when its maker opens it and saves. A blank
    // between filled options is compacted out here too (publishing refuses
    // it in isComplete; the autosave must not resurrect it either), and
    // the answer key follows its own option to its new position.
    final kept = keptOptionCount;
    final markedBlank = correctIndex < 0 ||
        correctIndex >= kept ||
        options[correctIndex].text.trim().isEmpty;
    if (markedBlank) {
      // Compacting here would move the key onto the first filled option
      // and silently re-key the question on restore. Keep the slots —
      // blank included — exactly as marked; isComplete refuses to
      // publish it, and the autosave round-trips the maker's own mark.
      final texts = options
          .take(kept)
          .map((option) => option.text.trim())
          .toList();
      // A draft with no option controllers at all still has to
      // autosave without throwing on an empty clamp range.
      if (texts.isEmpty) texts.add('');
      final key = correctIndex.clamp(0, texts.length - 1);
      return {
        if (questionId != null && questionId!.isNotEmpty) 'id': questionId!,
        'type': type,
        'text': question.text.trim(),
        'question': question.text.trim(),
        'options': texts,
        'correctIndex': key,
        'correctAnswer': texts[key],
        'keyNeedsReview': true,
        if (explanation.text.trim().isNotEmpty)
          'explanation': explanation.text.trim(),
        if (creatorSafeImageUrl(imageUrl).isNotEmpty)
          'imageUrl': creatorSafeImageUrl(imageUrl),
      };
    }
    final texts = <String>[];
    var key = 0;
    for (var index = 0; index < kept; index++) {
      final text = options[index].text.trim();
      if (text.isEmpty) continue;
      if (index == correctIndex) key = texts.length;
      texts.add(text);
    }
    if (texts.isEmpty) texts.add('');
    return {
      if (questionId != null && questionId!.isNotEmpty) 'id': questionId!,
      'type': type,
      'text': question.text.trim(),
      'question': question.text.trim(),
      'options': texts,
      'correctIndex': key,
      'correctAnswer': texts[key],
      if (keyNeedsReview) 'keyNeedsReview': true,
      if (explanation.text.trim().isNotEmpty)
        'explanation': explanation.text.trim(),
      if (creatorSafeImageUrl(imageUrl).isNotEmpty)
        'imageUrl': creatorSafeImageUrl(imageUrl),
    };
  }

  /// A stored answer position, or null when it carries no usable
  /// number. A NaN/Infinity double (a hand-built or AI-supplied map
  /// can carry one even though JSON cannot) used to throw on round()
  /// and take the whole landing down with it.
  static int? _parseStoredIndex(Object? raw) {
    if (raw is num) return raw.isFinite ? raw.round() : null;
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  /// A stored text field as text. Null is empty — never the literal
  /// string "null" standing as a filled option — and a nested map
  /// contributes its own text/label instead of its Dart spelling.
  static String _storedText(Object? raw) {
    if (raw == null) return '';
    if (raw is Map) {
      return _storedText(raw['text'] ?? raw['label'] ?? raw['value']);
    }
    if (raw is List) return '';
    return raw.toString().trim();
  }

  /// A draft from a stored/wire question map (edit draft, extraction, AI,
  /// local autosave), whatever key spelling it arrived with.
  factory QuizQuestionDraft.fromMap(Map<String, dynamic> map) {
    final rawType = (map['type'] ?? 'mcq').toString().toLowerCase();
    final type = rawType == 'essay' || rawType == 'tf' ? rawType : 'mcq';
    final rawOptions = map['options'];
    // Blank options are compacted out, but where each surviving option
    // sat in the original list is remembered: a stored correctIndex
    // counts original positions, and reading it against the compacted
    // list would mark the wrong option correct whenever a blank sat
    // before the answer.
    final options = <String>[];
    final originalPositions = <int>[];
    final rawTexts = <String>[];
    if (rawOptions is List) {
      for (var index = 0; index < rawOptions.length; index++) {
        final text = _storedText(rawOptions[index]);
        rawTexts.add(text);
        if (text.isEmpty) continue;
        options.add(text);
        originalPositions.add(index);
      }
    }
    final rawIndexEarly = map['correctIndex'] ?? map['correct_index'];
    final parsedEarly = _parseStoredIndex(rawIndexEarly);
    final answerEarly =
        _storedText(map['correctAnswer'] ?? map['correct_answer']);
    // A key marked on a blank slot is the maker's own mark: compacting
    // the blank out would move the key to a filled option they never
    // chose. Keep the slots, blank included, and flag it for review.
    final keyOnBlank = type != 'essay' &&
        parsedEarly != null &&
        parsedEarly >= 0 &&
        parsedEarly < rawTexts.length &&
        rawTexts[parsedEarly].isEmpty &&
        answerEarly.isEmpty;
    final draft = QuizQuestionDraft(
      optionCount: keyOnBlank
          ? rawTexts.length.clamp(2, 8)
          : type == 'tf'
              ? 2
              : options.length.clamp(2, 8),
      type: type,
    );
    draft.keyNeedsReview = map['keyNeedsReview'] == true;
    // Filled options past what the card can show are counted, not
    // silently cut: the landing discloses them.
    final visibleCap = type == 'tf' ? 2 : 8;
    if (keyOnBlank) {
      // Slots past what the card shows are cut here too; count them
      // so the landing discloses the cut like any other.
      if (rawTexts.length > visibleCap) {
        draft.droppedOptionCount = rawTexts.length - visibleCap;
      }
    } else if (options.length > visibleCap) {
      draft.droppedOptionCount = options.length - visibleCap;
    }
    final id = _storedText(map['id']);
    draft.questionId = id.isEmpty ? null : id;
    draft.question.text = _storedText(map['text'] ?? map['question']);
    draft.explanation.text = _storedText(map['explanation']);
    final storedImageUrl = _storedText(map['imageUrl'] ?? map['image_url']);
    draft.imageUrl = creatorSafeImageUrl(storedImageUrl);
    draft.imageUrlDropped =
        storedImageUrl.isNotEmpty && draft.imageUrl.isEmpty;
    // The local autosave's editing state (see toMap): the set-aside
    // MCQ options and, for an essay, its own options/key come back
    // with the draft, so a type detour survives closing the app.
    void restoreDraftState() {
      final stashed = map['draftStashedOptions'];
      if (stashed is List) {
        draft._stashedOptions =
            stashed.take(8).map(_storedText).toList(growable: false);
        draft._stashedCorrectIndex =
            _parseStoredIndex(map['draftStashedCorrectIndex']);
        draft._stashedKeyNeedsReview =
            map['draftStashedKeyNeedsReview'] == true;
      }
      final dropped = _parseStoredIndex(map['draftDroppedOptionCount']);
      if (dropped != null && dropped > draft.droppedOptionCount) {
        draft.droppedOptionCount = dropped;
      }
      if (type != 'essay') return;
      final own = map['draftOptions'];
      if (own is List) {
        final texts = own.take(8).map(_storedText).toList(growable: false);
        while (draft.options.length < texts.length) {
          draft.options.add(TextEditingController());
        }
        for (var index = 0; index < texts.length; index++) {
          draft.options[index].text = texts[index];
        }
        final key = _parseStoredIndex(map['draftCorrectIndex']);
        if (key != null && draft.options.isNotEmpty) {
          draft.correctIndex = key.clamp(0, draft.options.length - 1);
        }
        if (map['draftKeyNeedsReview'] is bool) {
          draft.keyNeedsReview = map['draftKeyNeedsReview'] as bool;
        }
      }
    }

    if (type == 'essay') {
      draft.modelAnswer.text =
          _storedText(map['correctAnswer'] ?? map['correct_answer']);
      restoreDraftState();
      return draft;
    }
    if (keyOnBlank) {
      for (var index = 0; index < draft.options.length; index++) {
        draft.options[index].text =
            index < rawTexts.length ? rawTexts[index] : '';
      }
      draft.correctIndex = parsedEarly.clamp(0, draft.options.length - 1);
      draft.keyNeedsReview = true;
      restoreDraftState();
      return draft;
    }
    for (var index = 0; index < draft.options.length; index++) {
      draft.options[index].text = index < options.length ? options[index] : '';
    }
    if (type == 'tf' && options.isEmpty) {
      draft.options[0].text = 'صح';
      draft.options[1].text = 'خطأ';
    }
    final rawIndex = map['correctIndex'] ?? map['correct_index'];
    final parsedIndex = _parseStoredIndex(rawIndex);
    final answer =
        _storedText(map['correctAnswer'] ?? map['correct_answer']);
    if (type == 'tf') {
      // A true/false question is صح/خطأ and nothing else: extra options
      // are counted above, and a key naming one of them — or any text
      // that is neither صح nor خطأ — is flagged, never folded onto صح.
      final shown = draft.options.map((option) => option.text).toList();
      final isPair = shown.contains('صح') && shown.contains('خطأ');
      if (!isPair && options.isNotEmpty) {
        draft.options[0].text = 'صح';
        draft.options[1].text = 'خطأ';
      }
      final lower = answer.toLowerCase();
      final markedText = parsedIndex != null &&
              parsedIndex >= 0 &&
              parsedIndex < rawTexts.length
          ? rawTexts[parsedIndex]
          : '';
      final named = answer.isNotEmpty ? answer : markedText;
      final namedLower = named.toLowerCase();
      if (named == 'صح' || namedLower == 'true') {
        draft.correctIndex = draft.options[0].text == 'صح' ? 0 : 1;
      } else if (named == 'خطأ' || namedLower == 'false') {
        draft.correctIndex = draft.options[0].text == 'خطأ' ? 0 : 1;
      } else {
        draft.correctIndex = 0;
        // No key at all, a key naming neither صح nor خطأ, or a stored
        // position past the options: none of these may publish as a
        // silent صح the maker never marked.
        if (named.isNotEmpty ||
            lower.isNotEmpty ||
            parsedIndex == null ||
            parsedIndex < 0 ||
            parsedIndex >= rawTexts.length) {
          draft.keyNeedsReview = true;
        }
      }
      restoreDraftState();
      return draft;
    }
    // The stored position wins when it still names the stored answer —
    // with duplicate option texts, searching by text alone would move
    // the key to the first copy. Position is translated through the
    // blank-compaction above; the answer text is the fallback when the
    // position is missing or no longer agrees.
    final byPosition = parsedIndex == null
        ? -1
        : originalPositions.indexOf(parsedIndex);
    final byAnswer = answer.isEmpty ? -1 : options.indexOf(answer);
    draft.correctIndex = byPosition >= 0 &&
            (answer.isEmpty || options[byPosition] == answer)
        ? byPosition
        : byAnswer >= 0
            ? byAnswer
            : byPosition >= 0
                ? byPosition
                : 0;
    if (draft.correctIndex >= draft.options.length) {
      // The key sat on an option past the eight the card shows. It
      // cannot stay pointing off the end of the list.
      draft.correctIndex = 0;
      draft.keyNeedsReview = true;
    }
    if (byPosition < 0 && byAnswer < 0) {
      // No stored key, an unusable one (NaN, text, past the options),
      // or an answer naming no option here: option one is only a
      // placeholder until the maker marks the key — never a silent
      // publishable answer nobody chose.
      draft.keyNeedsReview = true;
    } else if (answer.isNotEmpty && byAnswer < 0) {
      // The stored answer names no option the card shows, so the
      // position it disagrees with cannot be trusted on its own.
      draft.keyNeedsReview = true;
    }
    restoreDraftState();
    return draft;
  }

  void dispose() {
    question.dispose();
    modelAnswer.dispose();
    explanation.dispose();
    for (final controller in options) {
      controller.dispose();
    }
  }
}

/// Where an async operation started: which draft (epoch), which edit
/// of it (revision), and whose account. A landing that finds any of
/// these changed must not overwrite the draft now on screen.
typedef _DraftToken = ({int epoch, int revision, String memberId});

enum _Landing { applied, held, rejected }

/// Questions that arrived after the draft they were made for had moved
/// on. They wait here — paid work is never discarded — until the maker
/// explicitly puts them in the current draft or throws them away.
class _PendingLanding {
  const _PendingLanding({
    required this.label,
    required this.apply,
    this.discard,
  });

  final String label;
  final VoidCallback apply;
  final VoidCallback? discard;
}

/// The exact count/types a generation was asked for. A result that
/// came back short, long, or with a type nobody asked for lands for
/// review but cannot publish until it matches — or the maker
/// explicitly accepts the current shape.
class _ExpectedResult {
  const _ExpectedResult({
    required this.count,
    required this.types,
    required this.sourceLabel,
  });

  final int count;
  final Set<String> types;
  final String sourceLabel;
}

/// Wraps the AI generator handed to a source page so the creator —
/// not the page — owns the request: count/types are snapshotted when
/// generation starts (chips tapped mid-request change the next
/// request, never this one), and a result that arrives after the
/// maker backed out of the page is delivered here instead of being
/// dropped with the unmounted panel. Extends [MobileAiService] so
/// the voice page's cast still finds transcription.
class _CreatorAiGenerator extends MobileAiService {
  _CreatorAiGenerator({
    required this.inner,
    required this.onStart,
    required this.onResult,
    required this.onError,
    required this.onTranscribed,
  });

  final QuizAiGenerator inner;
  final void Function(int count, Set<String> types) onStart;
  final void Function(GeneratedQuizResult result) onResult;
  final void Function(Object error) onError;
  final void Function(String text) onTranscribed;

  Future<GeneratedQuizResult> _track(
    int count,
    Set<String> types,
    Future<GeneratedQuizResult> Function(Set<String> types) call,
  ) async {
    final snapshot = Set<String>.of(types);
    onStart(count, snapshot);
    try {
      final result = await call(Set<String>.of(snapshot));
      onResult(result);
      return result;
    } catch (error) {
      onError(error);
      rethrow;
    }
  }

  @override
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) =>
      _track(
        count,
        types,
        (snapshot) => inner.generateFromTopic(
          topic: topic,
          count: count,
          difficulty: difficulty,
          language: language,
          types: snapshot,
          onProgress: onProgress,
        ),
      );

  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) =>
      _track(
        count,
        types,
        (snapshot) => inner.generateFromPastedText(
          text: text,
          count: count,
          types: snapshot,
          onProgress: onProgress,
        ),
      );

  @override
  Future<GeneratedQuizResult> generateFromTranscription({
    required String transcription,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
  }) {
    final service = inner;
    if (service is! MobileAiService) {
      throw const MobileSessionException(
        'التوليد من الصوت مش متاح في النسخة دي. ارجع واختر طريقة تانية.',
      );
    }
    return _track(
      count,
      types,
      (snapshot) => service.generateFromTranscription(
        transcription: transcription,
        count: count,
        types: snapshot,
      ),
    );
  }

  @override
  Future<String> transcribeAudio({
    required List<int> bytes,
    required String fileName,
    required String mimeType,
  }) async {
    final service = inner;
    if (service is! MobileAiService) {
      throw const MobileSessionException(
        'التفريغ الصوتي مش متاح في النسخة دي. جرّب الإملاء بالمايك.',
      );
    }
    final text = await service.transcribeAudio(
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
    );
    onTranscribed(text);
    return text;
  }
}

/// «إنشاء اختبار» on the paper/ink/brass sheet. Entry is the method
/// chooser ([QuizCreationChooserScreen]) and every source has its own
/// screen — file extraction, file generation, topic, pasted text,
/// voice, manual (Youssef, 2026-12-28: «من ملف و من نص و من كذا كل واحد
/// ليه صفحه لواحدها»). Whichever screen made the questions, they land
/// in the same editable draft here for review and publish; backing out
/// of any source screen, or back to the chooser, preserves that draft.
/// Editing an existing quiz skips the chooser and opens the draft
/// directly, as does a quiz or document handed in already made.
class QuizCreatorScreen extends StatefulWidget {
  const QuizCreatorScreen({
    super.key,
    required this.repository,
    this.initialQuizId,
    this.initialDocument,
    this.initialGenerated,
    this.initialGeneratedLabel = 'Cosmo',
    this.aiGenerator,
    this.classroomId,
    this.classroomName,
    this.initialTitle,
    this.initialCategory,
    this.onQuizCreated,
    this.titleSuggester,
    this.classifier,
    this.draftStore = const CreatorDraftStore(),
    this.extractionService,
    this.jobStore = const ExtractionJobStore(),
  });

  final QuizSpaceRepository repository;

  /// The extraction door. Null in the app, where it is built from [repository];
  /// a test hands in one that answers without a network.
  final ExtractionService? extractionService;

  /// Where the job id lives between openings of this screen.
  final ExtractionJobStore jobStore;

  /// When set, the screen opens as an edit of this quiz: the form arrives filled
  /// from the server's draft and saving patches that quiz instead of creating a
  /// new one. The server decides whether this account may, and answers no to
  /// anyone but the quiz's own maker.
  final String? initialQuizId;

  /// A document the screen opens with and extracts at once. The system picker
  /// cannot be driven from a test, so the device run hands the file in here and
  /// then watches the real extraction, the real worker and the real form. Null
  /// in the app, where the player picks the file.
  final ({String name, Uint8List bytes})? initialDocument;

  /// A quiz already generated elsewhere (Cosmo's quiz studio) that lands in
  /// the editable list on open, exactly like the AI panel's own result.
  /// Nothing is saved until the maker publishes.
  final GeneratedQuizResult? initialGenerated;
  final String initialGeneratedLabel;

  /// Who generates from a topic or pasted text. Null in the app, where the
  /// real worker service answers; a test hands in its own.
  final QuizAiGenerator? aiGenerator;

  /// Create-for-class destination (the classroom quizzes tab's door,
  /// the web creator's destination picker). When set, saving routes
  /// the new quiz to that classroom instead of the public catalog;
  /// the server checks the classroom is the maker's own.
  final String? classroomId;
  final String? classroomName;

  /// «مذاكرتي» context: a quiz created for one محاضرة/سكشن opens with
  /// the material's title and the subject as its category, and when it
  /// publishes [onQuizCreated] hands it back so the caller can link it
  /// to that material, then this screen pops instead of resetting.
  /// While set, the create draft is neither offered nor autosaved, so
  /// the member's own half-written quiz is never displaced.
  final String? initialTitle;
  final String? initialCategory;
  final ValueChanged<({String id, String title})>? onQuizCreated;

  /// Who suggests a title / classifies after publish. Null in the app,
  /// where the worker service answers; a test hands in its own.
  final Future<String> Function({
    required String title,
    required List<String> summaries,
  })? titleSuggester;
  final Future<void> Function(String quizId)? classifier;

  /// The local autosave. Injectable so a test never touches real prefs.
  final CreatorDraftStore draftStore;

  @override
  State<QuizCreatorScreen> createState() => _QuizCreatorScreenState();
}

class _QuizCreatorScreenState extends State<QuizCreatorScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _categoryController = TextEditingController(text: 'عام');
  final _timeLimitController = TextEditingController(text: '0');
  final List<QuizQuestionDraft> _questions = [QuizQuestionDraft()];
  String _essayGradingMode = 'manual';
  String _coverUrl = '';
  bool _coverBusy = false;

  /// True from the tap that opens the cover picker until the crop
  /// sheet closes: _coverBusy only starts at upload, and a second tap
  /// in between used to open the picker twice.
  bool _coverPicking = false;
  int _coverRevision = 0;
  String? _coverNote;
  bool _titleBusy = false;

  /// A local autosave waiting for the maker's decision, and the debounce
  /// that writes the next one. Editing an existing quiz never autosaves
  /// over the create draft.
  CreatorDraft? _restorableDraft;

  /// The draft state the restore card was offered against. Any edit
  /// after the offer makes the card stale: restoring or discarding it
  /// then would destroy the newer autosaved work.
  _DraftToken? _restorableToken;
  Timer? _autosaveTimer;

  /// The member whose work the form currently holds, for the local
  /// autosave. Tracked separately from the signed-in account so a
  /// switch while this screen stands open cannot flush (or restore
  /// over) one member's draft under another member's id.
  String _draftOwnerId = '';
  bool _saving = false;
  int _formEpoch = 0;

  /// Bumped whenever the draft on screen becomes a different draft
  /// (publish reset, restore, edit load) and on every edit, so an
  /// async landing can tell whether the draft it was made for is
  /// still the one here.
  int _draftEpoch = 0;
  int _contentRevision = 0;

  /// True while the screen itself is writing controllers (landing,
  /// restore, reset): those writes are not maker edits and must not
  /// invalidate the restore card or count as typing over a job.
  bool _applyingProgrammatic = false;

  /// Serializes draft-store writes so an older autosave can never
  /// land after a newer one — or after the publish clear.
  Future<void> _draftStoreChain = Future<void>.value();

  /// The epoch/revision that just published, so dispose does not
  /// flush the published quiz back as a restorable draft.
  int _publishedEpoch = -1;
  int _publishedRevision = -1;

  /// Landings held because the draft moved on, and the exact
  /// count/types the last generation still owes.
  final List<_PendingLanding> _pendingLandings = <_PendingLanding>[];
  _ExpectedResult? _expectedResult;
  String? _lastMismatch;

  /// An AI generation in flight (its page may already be closed), and
  /// whether that page is still open to receive its own result.
  bool _aiGenerating = false;
  bool _aiPageOpen = false;
  int _aiPageGeneration = 0;
  ({int count, Set<String> types, _DraftToken token})? _aiRequest;

  /// Stored-job resume / file-run coordination: one watcher per job,
  /// and a generation counter so a stale resume cannot land over a
  /// newer job the maker started meanwhile.
  bool _resumeInFlight = false;
  bool _fileRunInFlight = false;
  int _jobGeneration = 0;

  /// The last file attempt, so a watch failure retries the same job
  /// instead of uploading and paying for a second one.
  ({
    Uint8List bytes,
    String mode,
    int count,
    String fileName,
    String jobId,
    String memberId,
    bool terminal,
  })? _lastFileRun;

  /// A job that completed on the file page but has not landed in the
  /// draft yet. «اعمل ملف تاني» on the done screen must not discard
  /// it: it is held as a pending landing when the page returns
  /// without it.
  ({
    ExtractionJob job,
    String fileName,
    String mode,
    int count,
    _DraftToken token,
  })? _completedUnapplied;

  /// False while the maker stands on the method chooser; true once a
  /// method's questions have landed, the manual screen was chosen, a
  /// draft was restored, or this screen is an edit / was handed a made
  /// quiz or document. Going back to the chooser flips it again without
  /// touching anything typed.
  bool _enteredDraft = false;

  /// What was typed on the AI source screens, kept here so leaving one
  /// and returning finds it exactly as it was left.
  final CreatorAiDraft _aiDraft = CreatorAiDraft();
  String? _error;
  bool _extracting = false;

  /// The file door the maker chose: `literal` extracts the questions already
  /// in the file (answers from the file only), `generate` writes new
  /// questions from its explanation. Separate doors, no fallback either way.
  String _fileMode = 'literal';
  int _fileQuestionCount = 10;

  /// The picked file's name, shown first at the top of the basics step from
  /// the moment it is chosen, not only in the note after it lands.
  String _sourceFileName = '';

  /// «ولّد الاسم بالذكاء الاصطناعي» pressed: the name field is locked and
  /// the AI names the quiz once extraction/generation lands its questions.
  bool _aiTitleLocked = false;

  /// What the last AI generation landed in the form, said over the question
  /// list where the maker reviews it.
  String? _aiNote;

  /// Bumped when a file job's questions land, so the wizard walks the maker
  /// to the questions step to review them (the file page itself is gone by
  /// then, and basics is not where the result is reviewed).
  int _landedSignal = 0;

  /// The maker backed out of the file page while its job was still running:
  /// the job's completion is then applied here instead of on that page.
  bool _filePageAbandoned = false;

  /// Jobs already landed in the draft. A job watched both by the page's
  /// runner and by the resume path must land once, never twice over edits
  /// the maker made after the first landing.
  final Set<String> _appliedFileJobIds = <String>{};
  double _uploadProgress = 0;
  String? _extractionNote;

  /// Set while this screen is an edit: the quiz being changed, and why it could
  /// not be opened if it could not.
  String? _editingQuizId;
  String? _draftError;
  bool _loadingDraft = false;

  bool get _isEditing => _editingQuizId != null;

  String get _memberId {
    try {
      return _extraction.memberId;
    } catch (_) {
      return '';
    }
  }

  _DraftToken _token() => (
        epoch: _draftEpoch,
        revision: _contentRevision,
        memberId: _memberId,
      );

  bool _memberChanged(String captured) =>
      captured.isNotEmpty && _memberId != captured;

  /// True when the draft an operation started on is no longer the
  /// draft on screen (or no longer this account's).
  bool _isStale(_DraftToken token, {bool checkRevision = true}) =>
      token.epoch != _draftEpoch ||
      (checkRevision && token.revision != _contentRevision) ||
      _memberChanged(token.memberId);

  /// Anything in the form worth keeping, including options/metadata
  /// the draft store's own hasContent cannot see.
  bool get _formHasContent =>
      _titleController.text.trim().isNotEmpty ||
      _descriptionController.text.trim().isNotEmpty ||
      _categoryController.text.trim() != 'عام' ||
      (int.tryParse(_timeLimitController.text.trim()) ?? 0) != 0 ||
      _essayGradingMode != 'manual' ||
      _coverUrl.trim().isNotEmpty ||
      _aiTitleLocked ||
      _questions.length > 1 ||
      _questions.any((question) => question.hasContent);

  /// Why publishing must wait, or null. Publishing (or walking back
  /// and starting over) while extraction/generation/cover/title/save
  /// is in flight is how a landing used to overwrite the next draft.
  String? get _publishBlocker {
    if (_saving || _loadingDraft) return 'استنى الحفظ يخلص الأول.';
    if (_extracting || _resumeInFlight || _fileRunInFlight) {
      return 'لسه فيه ملف بيشتغل. استنى أسئلته توصل أو تتحفظ على جنب قبل النشر، عشان ما تنزلش فوق اختبار تاني.';
    }
    if (_aiGenerating) {
      return 'لسه التوليد شغال. استنى أسئلته توصل قبل النشر.';
    }
    if (_coverPicking || _coverBusy) return 'استنى الغلاف يخلص رفع الأول.';
    if (_titleBusy) return 'استنى اسم الاختبار يتولّد الأول.';
    return null;
  }

  bool get _navigationBusy =>
      _saving ||
      _loadingDraft ||
      _aiGenerating ||
      _coverPicking ||
      _coverBusy ||
      _titleBusy;

  /// The exact-count/types debt, said in words, or null when the
  /// draft matches what was asked for.
  String? get _expectationMismatch {
    final expected = _expectedResult;
    if (expected == null) return null;
    final wrongTypes = expected.types.isEmpty
        ? 0
        : _questions.where((q) => !expected.types.contains(q.type)).length;
    final countOff = expected.count > 0 && _questions.length != expected.count;
    if (!countOff && wrongTypes == 0) return null;
    final parts = <String>[
      if (countOff)
        'طلبت ${expected.count} سؤال من ${expected.sourceLabel} واللي في المسودة دلوقتي ${_questions.length}',
      if (wrongTypes > 0)
        'وفيه $wrongTypes سؤال من نوع ما طلبتوش',
    ];
    return '${parts.join('، ')}. عدّل العدد والأنواع لحد ما يطابقوا طلبك، أو اعتمد الشكل الحالي من الشريط اللي فوق.';
  }

  void _holdPending(_PendingLanding landing) {
    if (!mounted) {
      _pendingLandings.add(landing);
      return;
    }
    setState(() {
      _pendingLandings.add(landing);
      _extracting = false;
      _uploadProgress = 0;
    });
  }

  /// A maker edit (typing, marking, adding): the draft moved on, a
  /// restore card offered before it is stale, and the autosave owes
  /// the new state.
  void _onFormChanged() {
    if (_applyingProgrammatic) return;
    _contentRevision++;
    final restorable = _restorableDraft;
    if (restorable != null &&
        (_restorableToken == null || _isStale(_restorableToken!))) {
      // Typing over a still-standing restore card: the card now
      // describes older work than the autosave this edit is about to
      // write. Hide it so restore/discard cannot destroy the new work.
      if (mounted) {
        setState(() {
          _restorableDraft = null;
          _restorableToken = null;
        });
      } else {
        _restorableDraft = null;
        _restorableToken = null;
      }
    } else if (_expectedResult != null && mounted) {
      // The expectation banner reads the live count/types; rebuild
      // only when what it says actually changes.
      final mismatch = _expectationMismatch;
      if (mismatch != _lastMismatch) {
        _lastMismatch = mismatch;
        setState(() {});
      }
    }
    _scheduleAutosave();
  }

  /// A structural edit from a question card (type, key, figure) or
  /// the add/remove buttons: same bookkeeping, plus a rebuild so the
  /// form's listeners follow any controllers the edit created.
  void _onStructuralChanged() {
    _onFormChanged();
    if (mounted) setState(() {});
  }

  void _clearAiDraft() {
    _aiDraft.topic.clear();
    _aiDraft.pastedText.clear();
    _aiDraft.transcript.clear();
    _aiDraft.count = 10;
    _aiDraft.difficulty = 'متوازن';
    _aiDraft.language = 'تلقائي';
    _aiDraft.types
      ..clear()
      ..addAll(const {'mcq', 'tf', 'essay'});
  }

  @override
  void initState() {
    super.initState();
    final initialTitle = widget.initialTitle?.trim() ?? '';
    if (initialTitle.isNotEmpty) _titleController.text = initialTitle;
    final initialCategory = widget.initialCategory?.trim() ?? '';
    if (initialCategory.isNotEmpty) {
      _categoryController.text = initialCategory;
    }
    // An edit, a handed-in document and a handed-in generated quiz have
    // already chosen their source; only a fresh create starts at the
    // chooser.
    _enteredDraft = (widget.initialQuizId?.isNotEmpty ?? false) ||
        widget.initialDocument != null ||
        widget.initialGenerated != null;
    final document = widget.initialDocument;
    if (document != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _extractBytes(document.name, document.bytes);
      });
    }
    final generated = widget.initialGenerated;
    if (generated != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _onAiGenerated(generated, widget.initialGeneratedLabel);
        }
      });
    }
    final quizId = widget.initialQuizId;
    if (quizId != null && quizId.isNotEmpty) {
      _editingQuizId = quizId;
      _loadDraft(quizId);
    } else if (generated == null) {
      _offerDraftRestore();
      // A file the member started reading before the app was closed keeps
      // reading on the worker; this is where its questions come back.
      if (document == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _resumeStoredJob();
        });
      }
    }
  }

  Future<void> _offerDraftRestore() async {
    // A «مذاكرتي» material quiz keeps its own context; the member's
    // saved create draft waits for the plain create door.
    if (widget.onQuizCreated != null) return;
    final token = _token();
    final draft = await widget.draftStore.load(memberId: token.memberId);
    if (!mounted || draft == null) return;
    // Only offer over a still-blank form, and only if nothing moved
    // while the store was reading: typed work — options and metadata
    // included — is never displaced by a stale offer.
    if (_isStale(token) || _formHasContent) return;
    setState(() {
      _restorableDraft = draft;
      _restorableToken = _token();
    });
  }

  void _restoreDraft() {
    final draft = _restorableDraft;
    if (draft == null) return;
    final token = _restorableToken;
    if (token == null || _isStale(token) || _formHasContent) {
      // The card is stale: the form (and its autosave) holds newer
      // work. Restoring now would destroy it.
      setState(() {
        _restorableDraft = null;
        _restorableToken = null;
        _error =
            'المسودة اللي على الشاشة أحدث من المحفوظة، فما استعدناش القديمة فوقها.';
      });
      return;
    }
    _draftEpoch++;
    if (token.memberId.isNotEmpty) _draftOwnerId = token.memberId;
    _clearAiDraft();
    _expectedResult = null;
    _lastMismatch = null;
    for (final item in _questions) {
      item.dispose();
    }
    final restored = draft.questions.isEmpty
        ? [QuizQuestionDraft()]
        : draft.questions.map(QuizQuestionDraft.fromMap).toList();
    final droppedOptions =
        restored.fold<int>(0, (sum, q) => sum + q.droppedOptionCount);
    _applyingProgrammatic = true;
    try {
      setState(() {
        _titleController.text = draft.title;
        _descriptionController.text =
            draft.description == _draftContentMarker ? '' : draft.description;
        _categoryController.text =
            draft.category.isEmpty ? 'عام' : draft.category;
        _timeLimitController.text = '${draft.timeLimit}';
        _essayGradingMode = draft.essayGradingMode;
        _coverUrl = creatorSafeImageUrl(draft.coverUrl);
        _coverRevision++;
        _questions
          ..clear()
          ..addAll(restored);
        _restorableDraft = null;
        _restorableToken = null;
        _aiTitleLocked = false;
        _error = null;
        _enteredDraft = true;
        final notices = <String>[
          if (draft.truncationNotice != null) draft.truncationNotice!,
          if (droppedOptions > 0)
            'فيه $droppedOptions اختيار زيادة عن اللي الشاشة بتعرضه ما اترجعش مع المسودة.',
        ];
        _extractionNote = notices.isEmpty ? null : notices.join(' ');
      });
    } finally {
      _applyingProgrammatic = false;
    }
    _scheduleAutosave();
  }

  Future<void> _discardDraft() async {
    final token = _restorableToken;
    final stale = token == null || _isStale(token);
    setState(() {
      _restorableDraft = null;
      _restorableToken = null;
    });
    // A stale card's discard must not clear the newer autosave the
    // maker has written since the offer.
    if (stale) return;
    await _enqueueDraftClear(token.memberId);
  }

  /// Marks a draft whose only content is options/metadata the store's
  /// hasContent cannot see, so its save is not read as "empty" and
  /// deleted. Stripped again on restore; never shown or published.
  static const String _draftContentMarker = '\u2063';

  CreatorDraft? _draftSnapshot() {
    if (!_formHasContent) return null;
    final title = _titleController.text;
    final description = _descriptionController.text;
    final questions =
        _questions.map((item) => item.toMap(forDraft: true)).toList();
    final storeSeesContent = title.trim().isNotEmpty ||
        description.trim().isNotEmpty ||
        questions.any((question) =>
            (question['text'] ?? '').toString().trim().isNotEmpty);
    return CreatorDraft(
      title: title,
      description: storeSeesContent ? description : _draftContentMarker,
      category: _categoryController.text,
      timeLimit: int.tryParse(_timeLimitController.text.trim()) ?? 0,
      essayGradingMode: _essayGradingMode,
      coverUrl: _coverUrl,
      questions: questions,
      savedAt: DateTime.now(),
    );
  }

  Future<void> _enqueueDraftSave(CreatorDraft draft, String memberId) {
    _draftStoreChain = _draftStoreChain.then((_) async {
      try {
        await widget.draftStore.save(draft, memberId: memberId);
      } catch (_) {
        // Autosave is best-effort; the form itself is untouched.
      }
    });
    return _draftStoreChain;
  }

  Future<void> _enqueueDraftClear(String memberId) {
    _draftStoreChain = _draftStoreChain.then((_) async {
      await widget.draftStore.clear(memberId: memberId);
    });
    return _draftStoreChain;
  }

  /// Debounced local autosave of the create form. The draft is the form
  /// exactly as typed, essays and model answers included. An emptied
  /// form writes nothing: it must not delete the stored draft (the
  /// restore card's discard is the way to throw a draft away).
  void _scheduleAutosave() {
    if (_isEditing || widget.onQuizCreated != null) return;
    final epoch = _draftEpoch;
    final memberId = _memberId;
    if (memberId.isNotEmpty) _draftOwnerId = memberId;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 800), () {
      if (!mounted || epoch != _draftEpoch) return;
      // The account changed inside the debounce window: the snapshot
      // now on screen is not the captured account's to store, and
      // writing it under their id would hand them this draft.
      if (_memberChanged(memberId)) return;
      final snapshot = _draftSnapshot();
      if (snapshot == null || memberId.isEmpty) return;
      unawaited(_enqueueDraftSave(snapshot, memberId));
    });
  }

  /// Opens the quiz already filled: its questions, its options and the option
  /// the maker marked. The answer key comes from the server for this account
  /// alone, so a draft never arrives for someone else's quiz.
  Future<void> _loadDraft(String quizId) async {
    final token = _token();
    setState(() {
      _loadingDraft = true;
      _extractionNote = 'بنفتح الاختبار...';
    });
    try {
      final draft = await widget.repository.loadQuizEditDraft(quizId);
      if (!mounted) return;
      if (_memberChanged(token.memberId)) {
        // Another account stands here now: their draft must not land,
        // but the loading lock must not strand this screen either.
        setState(() => _loadingDraft = false);
        return;
      }
      final drafts = <QuizQuestionDraft>[];
      var missingKeys = 0;
      for (final question in draft.questions) {
        final item = QuizQuestionDraft.fromMap({
          'id': question.id,
          'type': question.type,
          'text': question.text,
          'options': question.options,
          'correctIndex': question.correctIndex,
          'correctAnswer': question.correctAnswer,
          'explanation': question.explanation,
          // The figure inside the question travels through the edit;
          // dropping it here deleted it on the next save.
          'imageUrl': question.imageUrl,
        });
        if (!item.isEssay &&
            (question.correctIndex == null ||
                question.correctIndex! < 0 ||
                question.correctIndex! >= item.options.length)) {
          missingKeys++;
        }
        drafts.add(item);
      }
      if (drafts.isEmpty) {
        setState(() {
          _loadingDraft = false;
          _draftError = 'الاختبار ده مش فيه أسئلة تتعدل.';
        });
        return;
      }
      _draftEpoch++;
      final droppedOptions =
          drafts.fold<int>(0, (sum, q) => sum + q.droppedOptionCount);
      for (final item in _questions) {
        item.dispose();
      }
      _applyingProgrammatic = true;
      try {
        setState(() {
        _titleController.text = draft.title;
        _descriptionController.text = draft.description;
        _categoryController.text =
            draft.category.isEmpty ? 'عام' : draft.category;
        _timeLimitController.text = '${draft.timeLimit}';
        _essayGradingMode = draft.essayGradingMode;
        _coverUrl = creatorSafeImageUrl(draft.coverUrl);
        _questions
          ..clear()
          ..addAll(drafts);
        _loadingDraft = false;
        _draftError = null;
        final notices = <String>[
          if (drafts.length > 200)
            'الاختبار ده فيه ${drafts.length} سؤال، والحد الأقصى 200. احذف الزيادة عشان تقدر تحفظ.',
          if (missingKeys > 0)
            'فيه $missingKeys سؤال من غير إجابة صح محفوظة. اختار الإجابة الصح قبل الحفظ.',
          if (droppedOptions > 0)
            'فيه $droppedOptions اختيار زيادة عن اللي الشاشة بتعرضه؛ لو حفظت دلوقتي هيتشالوا من الاختبار.',
        ];
        _extractionNote = notices.isEmpty ? null : notices.join(' ');
        });
      } finally {
        _applyingProgrammatic = false;
      }
    } catch (error) {
      if (!mounted) return;
      if (_memberChanged(token.memberId)) {
        setState(() => _loadingDraft = false);
        return;
      }
      final message = error is MobileSessionException
          ? error.message
          : 'تعذر فتح الاختبار للتعديل. حاول مرة أخرى.';
      setState(() {
        _loadingDraft = false;
        _draftError = message;
        _error = message;
      });
    }
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    // Flush the autosave the debounce was still holding: leaving the
    // screen inside 800ms of the last keystroke used to lose it. The
    // snapshot is taken now, before the controllers die, and rides
    // the same serialized chain as every other draft write — so a
    // publish clear already queued still wins over it. A form that
    // just published unchanged is not flushed back as a draft.
    if (!_isEditing && widget.onQuizCreated == null) {
      final justPublished = _draftEpoch == _publishedEpoch &&
          _contentRevision == _publishedRevision;
      final snapshot = justPublished ? null : _draftSnapshot();
      final memberId = creatorDraftFlushOwner(
        ownerId: _draftOwnerId,
        currentId: _memberId,
      );
      if (snapshot != null && memberId.isNotEmpty) {
        unawaited(_enqueueDraftSave(snapshot, memberId));
      }
    }
    _titleController.dispose();
    _descriptionController.dispose();
    _categoryController.dispose();
    _timeLimitController.dispose();
    for (final question in _questions) {
      question.dispose();
    }
    _aiDraft.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // A second tap before the button rebuilds disabled must not publish
    // the same quiz twice.
    if (_saving) return;
    FocusManager.instance.primaryFocus?.unfocus();
    // Publishing while a file/AI/cover/title operation is still in
    // flight is how its landing used to overwrite the next draft.
    final blocker = _publishBlocker;
    if (blocker != null) {
      setState(() => _error = blocker);
      return;
    }
    // An edit that could not be opened must not be saved as an empty quiz.
    if (_draftError != null) {
      setState(() => _error = _draftError);
      return;
    }
    // The exact count/types asked for are a promise: a result that
    // came back different does not silently publish as asked.
    final mismatch = _expectationMismatch;
    if (mismatch != null) {
      setState(() => _error = mismatch);
      return;
    }
    if (_titleController.text.trim().length < 2) {
      setState(
        () => _error = _aiTitleLocked
            ? 'الاسم لسه هيتولّد بالذكاء الاصطناعي بعد ما الأسئلة توصل. استخرج أو ولّد الأسئلة الأول، أو افتح حقل الاسم واكتبه بنفسك.'
            : 'اكتب اسمًا واضحًا للاختبار.',
      );
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) return;
    for (final question in _questions) {
      if (!question.isComplete) {
        setState(
          () => _error =
              'اكتب نص كل سؤال، واملأ كل اختياراته من غير اختيار فاضي في النص أو اختيار مكرر، واتأكد إن الإجابة الصح متعلمة على اختيار مليان. السؤال المقالي محتاج نصه بس.',
        );
        return;
      }
    }
    final parsedTimeLimit = creatorParseTimeLimit(_timeLimitController.text);
    if (parsedTimeLimit == null) {
      setState(
        () => _error =
            'الحد الزمني بالدقائق من 0 (مفتوح) لحد 1440. راجعه واحفظ تاني.',
      );
      return;
    }
    // Snapshot everything the save publishes, with the draft/account/
    // destination it belongs to. Edits or an account switch during
    // the await cannot change what publishes or what resets after.
    final token = _token();
    final editingId = _editingQuizId;
    final classroomId = widget.classroomId;
    // Question texts publish trimmed (toMap); the quiz's own fields
    // publish the same way instead of carrying the maker's stray
    // spaces onto the card, and a cleared category falls back to
    // the default the restore path already assumes.
    final title = _titleController.text.trim();
    final description = _descriptionController.text.trim();
    final trimmedCategory = _categoryController.text.trim();
    final category = trimmedCategory.isEmpty ? 'عام' : trimmedCategory;
    final fieldError = creatorPublishFieldError(
      title: title,
      description: description,
      category: category,
      questionCount: _questions.length,
    );
    if (fieldError != null) {
      setState(() => _error = fieldError);
      return;
    }
    final timeLimit = parsedTimeLimit;
    final essayGradingMode = _essayGradingMode;
    final coverUrl = creatorSafeImageUrl(_coverUrl);
    final questions = _questions.map((item) => item.toMap()).toList();
    setState(() {
      _saving = true;
      _error = null;
    });
    final QuizDetailModel quiz;
    try {
      quiz = editingId != null
          ? await widget.repository.updateOwnQuiz(
              quizId: editingId,
              title: title,
              description: description,
              category: category,
              questions: questions,
              timeLimit: timeLimit,
              essayGradingMode: essayGradingMode,
              coverUrl: coverUrl,
            )
          : await widget.repository.createQuiz(
              title: title,
              description: description,
              category: category,
              questions: questions,
              timeLimit: timeLimit,
              essayGradingMode: essayGradingMode,
              coverUrl: coverUrl,
              classroomId: classroomId,
            );
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is MobileSessionException
              ? error.message
              : 'تعذر حفظ الاختبار. حاول مرة أخرى.',
        );
      }
      if (mounted) setState(() => _saving = false);
      return;
    }
    // The quiz is published from here on. Cleanup failures below are
    // never reported as a save failure — that reading invites a retry
    // that publishes the same quiz twice.
    _publishedEpoch = token.epoch;
    _publishedRevision = token.revision;
    if (editingId == null) {
      _autosaveTimer?.cancel();
      if (widget.onQuizCreated == null && token.memberId.isNotEmpty) {
        try {
          await _enqueueDraftClear(token.memberId);
        } catch (_) {
          // The autosave may resurface once; the quiz is published.
        }
      }
      try {
        final classify =
            widget.classifier ?? MobileAiService().requestQuizClassification;
        unawaited(
          Future<void>.sync(() => classify(quiz.id))
              .catchError((Object _) {}),
        );
      } catch (_) {
        // Classification's sweep is the guarantee, not this call.
      }
    }
    if (!mounted) return;
    try {
      await QsDialog.show<void>(
        context,
        builder: (dialogContext) {
          final t = dialogContext.qs;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: QsStamp(
                  text: editingId != null ? 'اتحفظ التعديل' : 'اتنشر الاختبار',
                  brass: true,
                ),
              ),
              const SizedBox(height: QsSpace.lg),
              Text(
                editingId != null
                    ? 'بقى «${quiz.title}» بالتعديل الجديد. هتلاقيه في استكشاف زي ما سيبته.'
                    : 'تم نشر «${quiz.title}» في حسابك. تقدر تراجعه من تبويب اختباراتي.',
                textAlign: TextAlign.center,
                style: QsType.small(t).copyWith(color: t.ink, height: 1.6),
              ),
              const SizedBox(height: QsSpace.lg),
              QsPrimaryButton(
                label: 'تمام',
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
            ],
          );
        },
      );
    } catch (_) {
      // The dialog is only the announcement; the save already landed.
    }
    if (!mounted) return;
    if (mounted) setState(() => _saving = false);
    // A newer draft (or a different account) now stands here: the
    // published quiz must not reset or pop over it.
    if (_isStale(token, checkRevision: false)) return;
    if (editingId != null) {
      Navigator.of(context).pop();
      return;
    }
    final onQuizCreated = widget.onQuizCreated;
    if (onQuizCreated != null) {
      // Back to the material that asked for this quiz, which links
      // it; resetting here would strand the member in the creator.
      try {
        onQuizCreated((id: quiz.id, title: quiz.title));
      } catch (_) {
        if (mounted) {
          setState(
            () => _error =
                'الاختبار اتنشر، بس ربطه بالمادة ما كملش. هتلاقيه في اختباراتي.',
          );
        }
        return;
      }
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (token.revision != _contentRevision) {
      // Edits landed after the snapshot: keep them as the next draft
      // instead of resetting them away with the published quiz.
      setState(
        () => _error =
            'الاختبار اتنشر. تعديلاتك اللي بعد الحفظ لسه في المسودة دي.',
      );
      _scheduleAutosave();
      return;
    }
    _resetForm();
  }

  void _resetForm() {
    _draftEpoch++;
    _draftOwnerId = _memberId;
    _clearAiDraft();
    _expectedResult = null;
    _lastMismatch = null;
    _completedUnapplied = null;
    _applyingProgrammatic = true;
    try {
      _titleController.clear();
      _descriptionController.clear();
      _categoryController.text = 'عام';
      _timeLimitController.text = '0';
      _essayGradingMode = 'manual';
      _coverUrl = '';
      _coverRevision++;
      _coverNote = null;
      for (final question in _questions) {
        question.dispose();
      }
      setState(() {
        _questions
          ..clear()
          ..add(QuizQuestionDraft());
        _error = null;
        _aiNote = null;
        _extractionNote = null;
        _restorableDraft = null;
        _restorableToken = null;
        _aiTitleLocked = false;
        _sourceFileName = '';
        _fileQuestionCount = 10;
        // Published: the next quiz starts at the chooser again.
        _enteredDraft = false;
        _formEpoch++;
      });
    } finally {
      _applyingProgrammatic = false;
    }
  }

  /// Picks one document for the file page. Null is the maker backing out
  /// of the picker; unreadable bytes are said out loud on that page.
  Future<({String name, Uint8List bytes})?> _pickFileBytes() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await FilePicker.pickFiles(
      withData: true,
      type: FileType.custom,
      allowedExtensions: ExtractionService.allowedExtensions,
    );
    if (picked == null || picked.files.isEmpty) return null;
    final file = picked.files.first;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      throw const MobileSessionException(
        'تعذر قراءة الملف من الجهاز. جرّب ملفًا آخر.',
      );
    }
    return (name: file.name, bytes: bytes);
  }

  /// Opens the tapped file method's own screen — extraction and
  /// generation are different screens, not one page with a switch
  /// (Youssef, 2026-12-28). The screen returns its result here and only
  /// here does the draft change, so backing out of it preserves the
  /// draft exactly as it was and lands back on the chooser.
  Future<void> _openFilePage(String mode) async {
    if (_isEditing || _extracting || _fileRunInFlight) return;
    if (_navigationBusy) {
      setState(() => _error = _publishBlocker ?? 'استنى العملية اللي شغالة تخلص الأول.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _fileMode = mode;
      _filePageAbandoned = false;
    });
    Future<ExtractionJob> runJob({
      required String fileName,
      required Uint8List bytes,
      required String mode,
      required int questionCount,
      required void Function(double fraction) onUploadProgress,
      required void Function(ExtractionJob job) onJob,
    }) =>
        _runFileJob(
          fileName: fileName,
          bytes: bytes,
          mode: mode,
          questionCount: questionCount,
          onUploadProgress: onUploadProgress,
          onJob: onJob,
        );
    final result = await Navigator.of(context).push<QuizFileProcessResult>(
      QsRoute(
        builder: (_) => mode == 'generate'
            ? QuizFileGenerationScreen(
                initialFileName: _sourceFileName,
                initialQuestionCount: _fileQuestionCount,
                aiTitleLocked: _aiTitleLocked,
                onToggleAiTitle: _toggleAiTitle,
                readAiTitleLocked: () => _aiTitleLocked,
                pickFile: _pickFileBytes,
                runJob: runJob,
              )
            : QuizFileExtractionScreen(
                initialFileName: _sourceFileName,
                aiTitleLocked: _aiTitleLocked,
                onToggleAiTitle: _toggleAiTitle,
                readAiTitleLocked: () => _aiTitleLocked,
                pickFile: _pickFileBytes,
                runJob: runJob,
              ),
      ),
    );
    if (!mounted) return;
    if (result == null) {
      _holdCompletedUnapplied();
      return;
    }
    setState(() {
      _fileMode = result.mode;
      _fileQuestionCount = result.questionCount;
      if (result.fileName.trim().isNotEmpty) {
        _sourceFileName = result.fileName;
      }
    });
    final job = result.job;
    if (job != null) {
      _filePageAbandoned = false;
      final completed = _completedUnapplied;
      final token =
          completed != null && completed.job.id == job.id ? completed.token : _token();
      if (completed != null && completed.job.id == job.id) {
        _completedUnapplied = null;
      } else {
        // An earlier completed job the page set aside for this one is
        // still paid work: hold it, never discard it.
        _holdCompletedUnapplied();
      }
      final landing = _applyJob(
        job,
        result.fileName,
        mode: result.mode,
        expectedCount: result.mode == 'generate' ? result.questionCount : 0,
        token: token,
      );
      if (landing != _Landing.held) {
        unawaited(_clearStoredJob(jobId: job.id, memberId: token.memberId));
      }
      return;
    }
    // Backing out of the done screen — or «اعمل ملف تاني» then back —
    // returns no job. A completed job waiting here is held for the
    // maker instead of being discarded with the page.
    _holdCompletedUnapplied();
    if (result.background) {
      // The job is still on the worker. Keep it on show and keep watching
      // it from here, so its questions land in this draft when they come.
      _filePageAbandoned = true;
      setState(() {
        _extracting = true;
        _error = null;
        _extractionNote = extractionKeepsRunningMessage;
      });
      unawaited(_resumeStoredJob());
      return;
    }
    if (result.failed && (_lastFileRun?.terminal ?? false)) {
      // A finished failure must not resurface as a resumed job next
      // opening. A watch failure whose job may still finish keeps
      // its stored id for the retry/resume instead.
      unawaited(_clearStoredJob(jobId: _lastFileRun?.jobId));
    }
  }

  Future<void> _clearStoredJob({String? jobId, String? memberId}) async {
    try {
      final member = (memberId == null || memberId.isEmpty) ? _memberId : memberId;
      if (member.isNotEmpty) {
        await widget.jobStore.clear(member, jobId: jobId);
      }
    } catch (_) {
      // No session or no storage: there is nothing stored to clear.
    }
  }

  /// Moves a completed-but-unlanded job into the pending queue.
  void _holdCompletedUnapplied() {
    final completed = _completedUnapplied;
    if (completed == null) return;
    _completedUnapplied = null;
    if (_appliedFileJobIds.contains(completed.job.id)) return;
    _holdPending(
      _PendingLanding(
        label:
            'أسئلة «${completed.fileName}» خلصت ومستنية. تحطها في المسودة الحالية مكان أسئلتها؟',
        apply: () {
          final landing = _applyJob(
            completed.job,
            completed.fileName,
            mode: completed.mode,
            expectedCount: completed.mode == 'generate' ? completed.count : 0,
            token: completed.token,
            force: true,
          );
          if (landing != _Landing.held) {
            unawaited(_clearStoredJob(
              jobId: completed.job.id,
              memberId: completed.token.memberId,
            ));
          }
        },
        discard: () => unawaited(_clearStoredJob(
          jobId: completed.job.id,
          memberId: completed.token.memberId,
        )),
      ),
    );
  }

  /// Runs one file job for the file page. The service stores the job
  /// id (and its idempotency key) the moment the job exists; this
  /// screen tracks the attempt so a watch failure retries the same
  /// job, and lands the result itself only when the maker already
  /// backed out of the page.
  Future<ExtractionJob> _runFileJob({
    required String fileName,
    required Uint8List bytes,
    required String mode,
    required int questionCount,
    required void Function(double fraction) onUploadProgress,
    required void Function(ExtractionJob job) onJob,
  }) async {
    final extraction = _extraction;
    final token = _token();
    final memberId = token.memberId;
    final generation = ++_jobGeneration;
    // Starting another file while a completed job waits unlanded
    // holds that job instead of discarding it.
    _holdCompletedUnapplied();
    _fileRunInFlight = true;
    try {
      final job = await _runOrReuseFileJob(
        extraction: extraction,
        fileName: fileName,
        bytes: bytes,
        mode: mode,
        questionCount: questionCount,
        memberId: memberId,
        onUploadProgress: onUploadProgress,
        onJob: onJob,
      );
      _completedUnapplied = (
        job: job,
        fileName: fileName,
        mode: mode,
        count: questionCount,
        token: token,
      );
      if (_filePageAbandoned && mounted) {
        _completedUnapplied = null;
        final landing = _applyJob(
          job,
          fileName,
          mode: mode,
          expectedCount: mode == 'generate' ? questionCount : 0,
          token: token,
        );
        if (landing != _Landing.held) {
          unawaited(_clearStoredJob(jobId: job.id, memberId: memberId));
        }
      }
      return job;
    } on ExtractionStillRunning {
      if (_filePageAbandoned && mounted) {
        setState(() {
          _extracting = true;
          _error = null;
          _extractionNote = extractionKeepsRunningMessage;
        });
      }
      rethrow;
    } catch (error) {
      // A watch failure is not proof the job failed. Ask the worker:
      // complete lands, failed is terminal (the retry may start
      // fresh), anything else keeps the same job for the retry.
      final last = _lastFileRun;
      if (last != null && last.jobId.isNotEmpty && !last.terminal) {
        try {
          final fetched = await extraction.fetchJob(last.jobId);
          if (fetched.isComplete && fetched.questions.isNotEmpty) {
            _completedUnapplied = (
              job: fetched,
              fileName: fileName,
              mode: mode,
              count: questionCount,
              token: token,
            );
            if (_filePageAbandoned && mounted) {
              _completedUnapplied = null;
              final landing = _applyJob(
                fetched,
                fileName,
                mode: mode,
                expectedCount: mode == 'generate' ? questionCount : 0,
                token: token,
              );
              if (landing != _Landing.held) {
                unawaited(
                    _clearStoredJob(jobId: fetched.id, memberId: memberId));
              }
            }
            return fetched;
          }
          if (fetched.isFailed) {
            _lastFileRun = (
              bytes: last.bytes,
              mode: last.mode,
              count: last.count,
              fileName: last.fileName,
              jobId: last.jobId,
              memberId: last.memberId,
              terminal: true,
            );
            unawaited(_clearStoredJob(jobId: last.jobId, memberId: memberId));
          }
        } catch (_) {
          // Offline: the job's fate is unknown, so its id stays.
        }
      }
      if (_filePageAbandoned && mounted) {
        setState(() {
          _extracting = false;
          _uploadProgress = 0;
          _extractionNote = null;
          _error = fileJobFailureMessage(
            mode: mode,
            raw: error is MobileSessionException
                ? error.message
                : mode == 'generate'
                    ? 'تعذر توليد أسئلة جديدة من شرح الملف. حاول مرة أخرى.'
                    : 'تعذر استخراج الأسئلة من الملف. حاول مرة أخرى.',
          );
        });
      }
      rethrow;
    } finally {
      if (generation == _jobGeneration) _fileRunInFlight = false;
    }
  }

  Future<ExtractionJob> _runOrReuseFileJob({
    required ExtractionService extraction,
    required String fileName,
    required Uint8List bytes,
    required String mode,
    required int questionCount,
    required String memberId,
    required void Function(double fraction) onUploadProgress,
    required void Function(ExtractionJob job) onJob,
  }) async {
    final last = _lastFileRun;
    if (last != null &&
        identical(last.bytes, bytes) &&
        last.mode == mode &&
        last.count == questionCount &&
        last.memberId == memberId &&
        last.jobId.isNotEmpty &&
        !last.terminal) {
      // Retry of the same attempt: fetch/watch the job that already
      // exists — same id, same idempotency — instead of uploading
      // and paying again. A fetch failure rethrows rather than
      // starting a duplicate behind a dropped connection.
      final fetched = await extraction.fetchJob(last.jobId);
      onJob(fetched);
      if (fetched.isComplete) return fetched;
      if (!fetched.isFailed) {
        return extraction.watch(job: fetched, onJob: onJob);
      }
      _lastFileRun = (
        bytes: last.bytes,
        mode: last.mode,
        count: last.count,
        fileName: last.fileName,
        jobId: last.jobId,
        memberId: last.memberId,
        terminal: true,
      );
      await _clearStoredJob(jobId: last.jobId, memberId: memberId);
    }
    return extraction.run(
      fileName: fileName,
      bytes: bytes,
      extractionMode: mode,
      requestedQuestionCount: questionCount,
      onUploadProgress: onUploadProgress,
      onJob: onJob,
      onCreated: (created) {
        _lastFileRun = (
          bytes: bytes,
          mode: mode,
          count: questionCount,
          fileName: fileName,
          jobId: created.id,
          memberId: memberId,
          terminal: false,
        );
      },
    );
  }

  /// The extraction door: the injected one in a test, the real one in the app.
  ExtractionService get _extraction =>
      widget.extractionService ??
      ExtractionService(repository: widget.repository, jobStore: widget.jobStore);

  /// Puts a finished job's questions into the form. Shared by a fresh
  /// extraction and by one that finished while the app was closed, so
  /// both land the same way. A draft that moved on since the job
  /// started is never overwritten: the questions are held for the
  /// maker's explicit say-so instead.
  _Landing _applyJob(
    ExtractionJob job,
    String fileName, {
    String mode = 'literal',
    int expectedCount = 0,
    _DraftToken? token,
    bool force = false,
  }) {
    if (job.id.isNotEmpty && _appliedFileJobIds.contains(job.id)) {
      return _Landing.applied;
    }
    if (token != null && _memberChanged(token.memberId)) {
      // Another account's questions never land here; the stored job
      // stays for its owner.
      if (mounted) {
        setState(() {
          _extracting = false;
          _uploadProgress = 0;
          _extractionNote =
              'فيه أسئلة ملف خلصت لحساب تاني، فما نزلتش في المسودة دي.';
        });
      }
      return _Landing.held;
    }
    if (!force && token != null && _isStale(token)) {
      _holdPending(
        _PendingLanding(
          label:
              'أسئلة «$fileName» وصلت بعد ما عدّلت المسودة. تحطها مكان الأسئلة الحالية؟',
          apply: () {
            final landing = _applyJob(
              job,
              fileName,
              mode: mode,
              expectedCount: expectedCount,
              token: token,
              force: true,
            );
            if (landing != _Landing.held) {
              unawaited(
                  _clearStoredJob(jobId: job.id, memberId: token.memberId));
            }
          },
          discard: () => unawaited(
              _clearStoredJob(jobId: job.id, memberId: token.memberId)),
        ),
      );
      return _Landing.held;
    }
    final drafts = <QuizQuestionDraft>[];
    var essays = 0;
    var needsReview = 0;
    var unusable = 0;
    var droppedOptions = 0;
    final droppedQuestions =
        job.questions.length > 200 ? job.questions.length - 200 : 0;
    for (final raw in job.questions.take(200)) {
      final text = (raw['text'] ?? raw['question'] ?? '').toString().trim();
      final rawOptions = raw['options'];
      final rawTexts = rawOptions is List
          ? rawOptions.map(QuizQuestionDraft._storedText).toList()
          : const <String>[];
      final options =
          rawTexts.where((item) => item.isNotEmpty).toList(growable: false);
      if (text.isEmpty) {
        unusable++;
        continue;
      }
      // An essay has no options by definition. It lands as an editable
      // essay draft with its model answer, not dropped and not frozen.
      final type = (raw['type'] ?? '').toString().toLowerCase();
      if (type == 'essay') {
        drafts.add(QuizQuestionDraft.fromMap(Map<String, dynamic>.from(raw)));
        essays++;
        continue;
      }
      if (options.length < 2) {
        unusable++;
        continue;
      }
      final draft = QuizQuestionDraft.fromMap(Map<String, dynamic>.from(raw));
      droppedOptions += draft.droppedOptionCount;
      final rawKey = raw['correctIndex'] ?? raw['correct_index'];
      final key = QuizQuestionDraft._parseStoredIndex(rawKey) ?? -1;
      // The key counts raw positions, blanks included: a key on a
      // blank slot, or past the options the card shows, is not
      // resolved just because its number fits the compacted list.
      final answerText =
          (raw['correctAnswer'] ?? raw['correct_answer'] ?? '')
              .toString()
              .trim();
      final keyNamesShownOption = key >= 0 &&
          key < rawTexts.length &&
          rawTexts[key].isNotEmpty &&
          (answerText.isEmpty || rawTexts[key] == answerText) &&
          !draft.keyNeedsReview;
      final answerNamesShownOption = answerText.isNotEmpty &&
          draft.options.any((option) => option.text == answerText) &&
          !draft.keyNeedsReview;
      final resolved = keyNamesShownOption || answerNamesShownOption;
      // Never invent a key: an unresolved one is flagged and counted,
      // so the creator sees what to check before publishing.
      if (!resolved) {
        draft.keyNeedsReview = true;
        needsReview++;
      }
      drafts.add(draft);
    }
    if (drafts.isEmpty) {
      if (mounted) {
        setState(() {
          _extracting = false;
          _uploadProgress = 0;
          _extractionNote = null;
          _error = fileJobFailureMessage(
            mode: mode,
            raw: mode == 'generate'
                ? 'مفيش أسئلة جديدة اتولّدت من شرح الملف ده. جرّب ملفًا أوضح.'
                : 'مفيش أسئلة صالحة اتقرأت من الملف ده. جرّب ملفًا أوضح.',
          );
        });
      }
      return _Landing.rejected;
    }
    if (job.id.isNotEmpty) _appliedFileJobIds.add(job.id);
    _contentRevision++;
    for (final item in _questions) {
      item.dispose();
    }
    final countMismatch =
        mode == 'generate' && expectedCount > 0 && drafts.length != expectedCount;
    _applyingProgrammatic = true;
    try {
      setState(() {
        if (!_aiTitleLocked && _titleController.text.trim().isEmpty) {
          _titleController.text = (job.title ?? '').trim();
        }
        _sourceFileName = fileName;
        _questions
          ..clear()
          ..addAll(drafts);
        _extracting = false;
        _uploadProgress = 0;
        _expectedResult = countMismatch
            ? _ExpectedResult(
                count: expectedCount,
                types: const {},
                sourceLabel: 'الملف',
              )
            : null;
        _lastMismatch = _expectationMismatch;
        final head = mode == 'generate'
            ? 'اتولّد ${drafts.length} سؤال جديد من شرح «$fileName» — أسئلة جديدة مكتوبة من المحتوى، مش منقولة من الملف'
            : 'اتستخرج ${drafts.length} سؤال موجود في «$fileName» — الأسئلة والإجابات من الملف نفسه، من غير توليد';
        _extractionNote = '$head'
            '${countMismatch ? '، وطلبت $expectedCount سؤال فالعدد مش مطابق لطلبك ومش هيتنشر غير لما يطابق أو تعتمد العدد الحالي' : ''}'
            '${droppedQuestions > 0 ? '، والملف فيه ${job.questions.length} سؤال فاتحط أول 200 بس (الحد الأقصى) و$droppedQuestions ما اتحطش' : ''}'
            '${droppedOptions > 0 ? '، وفيه $droppedOptions اختيار زيادة عن اللي الشاشة بتعرضه ما اتحطش' : ''}'
            '${needsReview > 0 ? '، و$needsReview سؤال محتاج مراجعة الإجابة الصح' : ''}'
            '${essays > 0 ? '، منهم $essays سؤال مقالي تقدر تعدّل إجابته النموذجية' : ''}'
            '${unusable > 0 ? '، و$unusable سؤال اتقرأ من غير اختيارات فمش هينفع يتحفظ' : ''}. راجعهم قبل النشر.'
            '${job.warnings.isEmpty ? '' : ' ${job.warnings.join(' ')}'}';
        _error = null;
        _landedSignal++;
        _enteredDraft = true;
      });
    } finally {
      _applyingProgrammatic = false;
    }
    if (_aiTitleLocked) {
      unawaited(_nameWithAi(fallbackTitle: (job.title ?? '').trim()));
    }
    _scheduleAutosave();
    return _Landing.applied;
  }

  /// Picks up a job this account started and never finished, including one that
  /// completed while the app was closed.
  ///
  /// The read is what revives an expired job server-side, so resuming costs one
  /// GET rather than another upload and another read of the same file.
  Future<void> _resumeStoredJob() async {
    if (!mounted || _resumeInFlight) return;
    // A file run already watching its job lands/holds it itself; a
    // second watcher for the same job only races it.
    if (_fileRunInFlight) return;
    _resumeInFlight = true;
    final token = _token();
    final generation = _jobGeneration;
    try {
      final extraction = _extraction;
      final String memberId;
      final StoredExtractionJob? stored;
      try {
        memberId = extraction.memberId;
        if (memberId.isEmpty) return;
        stored = await widget.jobStore.read(memberId);
      } catch (_) {
        // No session, or no storage on this device: there is nothing
        // to resume, and a screen that opened normally must not fail
        // over it.
        return;
      }
      if (stored == null || !stored.isUsable || !mounted) return;
      if (_memberChanged(memberId)) return;
      final remembered = stored;
      // The file's name stands at the top again, and its door is the
      // one it was started through — unless a newer job/draft has
      // already taken the screen over.
      if (generation == _jobGeneration && !_isStale(token)) {
        setState(() {
          _sourceFileName = remembered.fileName;
          _fileMode = remembered.extractionMode;
        });
      }
      final label = remembered.fileName.trim().isEmpty
          ? 'الملف'
          : '«${remembered.fileName.trim()}»';
      bool superseded() =>
          generation != _jobGeneration || _memberChanged(memberId);
      try {
        final job = await extraction.fetchJob(remembered.id);
        if (!mounted) return;
        final name =
            job.fileName.trim().isEmpty ? remembered.fileName : job.fileName;
        final created = job.createdAt;
        final pastRetention = created != null &&
            DateTime.now().difference(created.toLocal()) >
                ExtractionService.retention;
        if (job.isComplete && job.questions.isNotEmpty) {
          // Completed work lands however old it is: the questions are
          // in the job itself, and the file's 3-hour retention no
          // longer matters. (The job store still expires its slot
          // after 4 hours, so this covers the window it lets through.)
          final landing = _applyJob(
            job,
            name,
            mode: remembered.extractionMode,
            token: token,
          );
          if (landing != _Landing.held) {
            await _clearStoredJob(jobId: remembered.id, memberId: memberId);
          }
          return;
        }
        if (pastRetention && !job.isFailed) {
          // An unfinished job past retention can never finish: its
          // source file is gone.
          await _clearStoredJob(jobId: remembered.id, memberId: memberId);
          if (!mounted || superseded()) return;
          setState(() {
            _extracting = false;
            _uploadProgress = 0;
            _extractionNote = null;
            _error = extractionJobExpiredMessage;
          });
          return;
        }
        if (job.isFailed) {
          await _clearStoredJob(jobId: remembered.id, memberId: memberId);
          if (!mounted || superseded()) return;
          setState(() {
            _extracting = false;
            _extractionNote = null;
            _error = fileJobFailureMessage(
              mode: remembered.extractionMode,
              raw: job.error,
            );
          });
          return;
        }
        if (job.isComplete) {
          // Complete but carrying no questions: nothing to land.
          await _clearStoredJob(jobId: remembered.id, memberId: memberId);
          if (!mounted || superseded()) return;
          setState(() {
            _extracting = false;
            _uploadProgress = 0;
            _extractionNote = null;
            _error = fileJobFailureMessage(
              mode: remembered.extractionMode,
              raw: remembered.extractionMode == 'generate'
                  ? 'مفيش أسئلة جديدة اتولّدت من شرح الملف ده. جرّب ملفًا أوضح.'
                  : 'مفيش أسئلة صالحة اتقرأت من الملف ده. جرّب ملفًا أوضح.',
            );
          });
          return;
        }
        // Still running: only now does the screen show progress, so a
        // job that finished while the app was closed lands its
        // questions without a fake progress bar first.
        if (!superseded()) {
          setState(() {
            _extracting = true;
            _uploadProgress = 0;
            _error = null;
            _extractionNote = remembered.extractionMode == 'generate'
                ? 'بنكمّل توليد أسئلة جديدة من شرح $label اللي بدأته قبل كده...'
                : 'بنكمّل استخراج أسئلة $label اللي بدأته قبل كده...';
          });
        }
        final finished = await extraction.watch(
          job: job,
          onJob: (current) {
            if (!mounted || superseded()) return;
            setState(() {
              if (current.progress > 0 && current.progress <= 100) {
                _uploadProgress = current.progress / 100;
              }
              final message = (current.message ?? '').trim();
              if (message.isNotEmpty) _extractionNote = message;
            });
          },
        );
        if (!mounted) return;
        final landing = _applyJob(
          finished,
          finished.fileName.trim().isEmpty ? name : finished.fileName,
          mode: remembered.extractionMode,
          token: token,
        );
        if (landing != _Landing.held) {
          await _clearStoredJob(jobId: remembered.id, memberId: memberId);
        }
      } on ExtractionStillRunning {
        if (!mounted || superseded()) return;
        // The phone stopped watching; the worker did not stop
        // reading. The screen keeps the job on show and keeps its
        // id, so walking back in picks it up again.
        setState(() {
          _extracting = true;
          _error = null;
          _extractionNote = extractionKeepsRunningMessage;
        });
      } catch (error) {
        // Nothing here proves the job is gone — no connection, a
        // timeout and an ended session all read the same — so the id
        // stays and the next opening retries.
        if (!mounted || superseded()) return;
        setState(() {
          _extracting = false;
          _uploadProgress = 0;
          _extractionNote = error is MobileSessionException
              ? 'لسه فيه ملف بدأته قبل كده ومستني يكمّل: ${error.message} هنحاول تاني لما تفتح صفحة الإنشاء.'
              : 'لسه فيه ملف بدأته قبل كده ومستني يكمّل. هنحاول تاني لما تفتح صفحة الإنشاء.';
        });
      }
    } finally {
      _resumeInFlight = false;
    }
  }

  /// The extraction itself, from bytes the screen already has: the
  /// picker ends here, and so does the device run.
  Future<void> _extractBytes(String fileName, Uint8List bytes) async {
    if (bytes.isEmpty) {
      setState(() => _error = 'تعذر قراءة الملف من الجهاز. جرّب ملفًا آخر.');
      return;
    }
    if (_fileRunInFlight) return;
    final mode = _fileMode;
    final token = _token();
    final generation = ++_jobGeneration;
    _fileRunInFlight = true;
    setState(() {
      _sourceFileName = fileName;
      _extracting = true;
      _uploadProgress = 0;
      _extractionNote = 'بيتم رفع «$fileName»...';
      _error = null;
    });
    try {
      final extraction = _extraction;
      final job = await _runOrReuseFileJob(
        extraction: extraction,
        fileName: fileName,
        bytes: bytes,
        mode: mode,
        questionCount: _fileQuestionCount,
        memberId: token.memberId,
        onUploadProgress: (fraction) {
          if (!mounted || generation != _jobGeneration) return;
          setState(() {
            _uploadProgress = fraction;
            if (fraction >= 1) {
              _extractionNote = mode == 'generate'
                  ? 'اترفع الملف. بيتم توليد أسئلة جديدة من شرحه...'
                  : 'اترفع الملف. بيتم استخراج الأسئلة الموجودة فيه...';
            }
          });
        },
        onJob: (job) {
          if (!mounted || generation != _jobGeneration) return;
          setState(() {
            if (job.progress > 0 && job.progress <= 100) {
              _uploadProgress = job.progress / 100;
            }
            final message = (job.message ?? '').trim();
            if (message.isNotEmpty) _extractionNote = message;
          });
        },
      );
      if (!mounted) return;
      final landing = _applyJob(
        job,
        fileName,
        mode: mode,
        expectedCount: mode == 'generate' ? _fileQuestionCount : 0,
        token: token,
      );
      if (landing != _Landing.held) {
        await _clearStoredJob(jobId: job.id, memberId: token.memberId);
      }
    } on ExtractionStillRunning {
      // Not a failure: the worker is still reading and the id stays
      // stored, so the next opening picks the work back up instead
      // of paying for it twice.
      if (!mounted) return;
      setState(() {
        _extracting = true;
        _error = null;
        _extractionNote = extractionKeepsRunningMessage;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _extracting = false;
        _uploadProgress = 0;
        _extractionNote = null;
        _error = fileJobFailureMessage(
          mode: mode,
          raw: error is MobileSessionException
              ? error.message
              : mode == 'generate'
                  ? 'تعذر توليد أسئلة جديدة من شرح الملف. حاول مرة أخرى.'
                  : 'تعذر استخراج الأسئلة من الملف. حاول مرة أخرى.',
        );
      });
    } finally {
      if (generation == _jobGeneration) _fileRunInFlight = false;
    }
  }

  /// Lands a generated quiz in the editable list, the same way
  /// extraction lands. A draft that moved on since generation started
  /// is never overwritten, and a result whose count/types do not
  /// match the request lands for review but cannot publish as asked.
  _Landing _onAiGenerated(
    GeneratedQuizResult result,
    String sourceLabel, {
    _DraftToken? token,
    int expectedCount = 0,
    Set<String> expectedTypes = const {},
    bool force = false,
  }) {
    if (token != null && _memberChanged(token.memberId)) {
      if (mounted) {
        setState(
          () => _error =
              'فيه أسئلة اتولّدت لحساب تاني، فما نزلتش في المسودة دي.',
        );
      }
      return _Landing.held;
    }
    if (!force && token != null && _isStale(token)) {
      _holdPending(
        _PendingLanding(
          label:
              'أسئلة $sourceLabel وصلت بعد ما عدّلت المسودة. تحطها مكان الأسئلة الحالية؟',
          apply: () => _onAiGenerated(
            result,
            sourceLabel,
            token: token,
            expectedCount: expectedCount,
            expectedTypes: expectedTypes,
            force: true,
          ),
        ),
      );
      return _Landing.held;
    }
    final drafts = <QuizQuestionDraft>[];
    var essays = 0;
    var needsReview = 0;
    var droppedOptions = 0;
    final droppedQuestions =
        result.questions.length > 200 ? result.questions.length - 200 : 0;
    for (final question in result.questions.take(200)) {
      if (question.isEssay) {
        drafts.add(
          QuizQuestionDraft.fromMap({
            ...question.raw,
            'type': 'essay',
            'text': question.text,
            if (question.correctAnswer.isNotEmpty)
              'correctAnswer': question.correctAnswer,
            if (question.explanation.isNotEmpty)
              'explanation': question.explanation,
          }),
        );
        essays++;
        continue;
      }
      final isTf = question.type == 'tf';
      final optionCount = isTf ? 2 : question.options.length.clamp(2, 8);
      if (question.options.length > optionCount) {
        droppedOptions += question.options.length - optionCount;
      }
      final draft = QuizQuestionDraft(
        optionCount: optionCount,
        type: isTf ? 'tf' : 'mcq',
      );
      draft.question.text = question.text;
      draft.explanation.text = question.explanation;
      for (var index = 0; index < optionCount; index++) {
        draft.options[index].text =
            index < question.options.length ? question.options[index] : '';
      }
      // A key past the options the form can carry (more than eight,
      // or a TF key beyond صح/خطأ) is not a key the maker can see
      // selected: flag it for review instead of publishing option one.
      final keyUsable = question.hasKey &&
          question.correctIndex >= 0 &&
          question.correctIndex < optionCount;
      if (isTf) {
        // A generated صح/خطأ can arrive as True/False, or with خطأ in
        // the first slot. The card and the server carry صح then خطأ,
        // so normalize the pair and let the key follow its own text
        // instead of publishing whatever wording/order arrived.
        final marked = keyUsable &&
                question.correctIndex < question.options.length
            ? question.options[question.correctIndex]
            : '';
        final mapped = creatorTfKeyForOption(marked);
        draft.options[0].text = 'صح';
        draft.options[1].text = 'خطأ';
        draft.correctIndex = mapped ?? 0;
        if (mapped == null) {
          draft.keyNeedsReview = true;
          needsReview++;
        }
      } else {
        draft.correctIndex = keyUsable ? question.correctIndex : 0;
        if (!keyUsable) {
          draft.keyNeedsReview = true;
          needsReview++;
        }
      }
      drafts.add(draft);
    }
    if (drafts.isEmpty) {
      if (mounted) {
        setState(
          () => _error =
              'الذكاء الاصطناعي مرجّعش أسئلة صالحة. جرّب موضوعًا أوضح أو نصًا أطول.',
        );
      }
      return _Landing.rejected;
    }
    final wanted = expectedCount > 0 ? expectedCount : result.requestedCount;
    final wrongTypes = expectedTypes.isEmpty
        ? 0
        : drafts.where((q) => !expectedTypes.contains(q.type)).length;
    final mismatch = (wanted > 0 && drafts.length != wanted) || wrongTypes > 0;
    _contentRevision++;
    for (final item in _questions) {
      item.dispose();
    }
    _applyingProgrammatic = true;
    try {
      setState(() {
        if (!_aiTitleLocked &&
            _titleController.text.trim().isEmpty &&
            result.title.isNotEmpty) {
          _titleController.text = result.title;
        }
        if (_descriptionController.text.trim().isEmpty &&
            result.description.isNotEmpty) {
          _descriptionController.text = result.description;
        }
        _questions
          ..clear()
          ..addAll(drafts);
        _expectedResult = mismatch
            ? _ExpectedResult(
                count: wanted,
                types: expectedTypes,
                sourceLabel: sourceLabel,
              )
            : null;
        _lastMismatch = _expectationMismatch;
        _aiNote =
            'اتولّد ${drafts.length} سؤال جديد من $sourceLabel — أسئلة جديدة مولّدة، مش مستخرجة من ملف'
            '${wanted > 0 && drafts.length != wanted ? ' (طلبت $wanted سؤال، فالعدد مش مطابق لطلبك ومش هيتنشر غير لما يطابق أو تعتمد العدد الحالي)' : ''}'
            '${wrongTypes > 0 ? '، وفيه $wrongTypes سؤال من نوع ما طلبتوش' : ''}'
            '${droppedQuestions > 0 ? '، ورجع ${result.questions.length} سؤال فاتحط أول 200 بس (الحد الأقصى) و$droppedQuestions ما اتحطش' : ''}'
            '${droppedOptions > 0 ? '، وفيه $droppedOptions اختيار زيادة عن اللي الشاشة بتعرضه ما اتحطش' : ''}'
            '${needsReview > 0 ? '، و$needsReview سؤال محتاج مراجعة الإجابة الصح' : ''}'
            '${essays > 0 ? '، منهم $essays سؤال مقالي تقدر تعدّل إجابته النموذجية' : ''}. راجعهم قبل النشر.';
        _error = null;
        _enteredDraft = true;
      });
    } finally {
      _applyingProgrammatic = false;
    }
    if (_aiTitleLocked) {
      unawaited(_nameWithAi(fallbackTitle: result.title.trim()));
    }
    _scheduleAutosave();
    return _Landing.applied;
  }

  void _addQuestion() {
    if (_questions.length >= 200) {
      setState(
        () => _error = 'وصلت لحد 200 سؤال، وهو الحد الأقصى للاختبار الواحد.',
      );
      return;
    }
    setState(() => _questions.add(QuizQuestionDraft()));
    _onStructuralChanged();
  }

  void _addEssayQuestion() {
    if (_questions.length >= 200) {
      setState(
        () => _error = 'وصلت لحد 200 سؤال، وهو الحد الأقصى للاختبار الواحد.',
      );
      return;
    }
    setState(() => _questions.add(QuizQuestionDraft(type: 'essay')));
    _onStructuralChanged();
  }

  /// «نسخ السؤال»: the copy lands right after its original, without
  /// the original's stored id (see QuizQuestionDraft.duplicate).
  void _duplicateQuestion(int index) {
    if (index < 0 || index >= _questions.length) return;
    if (_questions.length >= 200) {
      setState(
        () => _error = 'وصلت لحد 200 سؤال، وهو الحد الأقصى للاختبار الواحد.',
      );
      return;
    }
    setState(() => _questions.insert(index + 1, _questions[index].duplicate()));
    _onStructuralChanged();
  }

  /// Moves a question one place up or down. The draft object itself
  /// travels — id, key and figure with it — so an edit reorders rows
  /// instead of rewriting them.
  void _moveQuestion(int index, int delta) {
    final target = index + delta;
    if (index < 0 ||
        index >= _questions.length ||
        target < 0 ||
        target >= _questions.length) {
      return;
    }
    setState(() {
      final item = _questions.removeAt(index);
      _questions.insert(target, item);
    });
    _onStructuralChanged();
  }

  bool _removingQuestion = false;

  Future<void> _removeQuestion(int index) async {
    // A stale index (a second tap queued before the rebuild) must
    // not throw past the end of the shortened list.
    if (_removingQuestion ||
        _questions.length == 1 ||
        index < 0 ||
        index >= _questions.length) {
      return;
    }
    final item = _questions[index];
    if (item.hasContent) {
      // Deleting a filled question is one stray tap beside the
      // completeness pill, and the autosave that follows overwrites
      // the draft without it — there is no undo. Ask first; a blank
      // card still goes in one tap.
      _removingQuestion = true;
      final confirmed = await QsDialog.show<bool>(
        context,
        builder: (dialogContext) {
          final t = dialogContext.qs;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'تحذف السؤال ${index + 1}؟',
                style: QsType.cardTitle(t),
              ),
              const SizedBox(height: QsSpace.sm),
              Text(
                'السؤال مكتوب فيه، وحذفه مش هيترجع.',
                style: QsType.small(t).copyWith(height: 1.6),
              ),
              const SizedBox(height: QsSpace.lg),
              QsPrimaryButton(
                label: 'احذف السؤال',
                onPressed: () => Navigator.of(dialogContext).pop(true),
              ),
              const SizedBox(height: QsSpace.sm),
              QsGhostButton(
                label: 'لا، سيبه',
                onPressed: () => Navigator.of(dialogContext).pop(false),
              ),
            ],
          );
        },
      );
      _removingQuestion = false;
      if (!mounted || confirmed != true) return;
      // A landing may have replaced the list while the dialog stood:
      // only the exact card the maker confirmed may go.
      if (index >= _questions.length || !identical(_questions[index], item)) {
        return;
      }
      if (_questions.length == 1) return;
    }
    _questions.removeAt(index);
    item.dispose();
    setState(() {});
    _onStructuralChanged();
  }

  /// Picks, crops and uploads the quiz cover through the signed slot.
  /// Fail-soft: any refusal leaves the quiz publishable without a cover
  /// and says so, instead of blocking the save on a picture.
  Future<void> _pickCover() async {
    // Guarded from the first tap: _coverBusy only starts at upload,
    // and a second tap while the picker/crop sheet is open used to
    // open the picker twice.
    if (_coverBusy || _coverPicking || _saving) return;
    final token = _token();
    final coverRevision = _coverRevision;
    bool stale() =>
        token.epoch != _draftEpoch ||
        coverRevision != _coverRevision ||
        _memberChanged(token.memberId);
    _coverPicking = true;
    if (mounted) setState(() {});
    try {
      final FilePickerResult? picked;
      try {
        picked = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ProfileImageRules.allowedExtensions,
          allowMultiple: false,
          withData: true,
        );
      } on PlatformException {
        if (mounted && !stale()) {
          setState(
            () => _coverNote =
                'تعذر فتح اختيار الصور. الاختبار يقدر يتنشر من غير غلاف.',
          );
        }
        return;
      }
      if (picked == null || picked.files.isEmpty || !mounted || stale()) {
        return;
      }
      final file = picked.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        setState(
          () => _coverNote =
              'تعذر قراءة الصورة من الجهاز. جرّب صورة تانية، أو انشر من غير غلاف.',
        );
        return;
      }
      final refusal = ProfileImageRules.validateSource(
        fileName: file.name,
        byteSize: bytes.length,
      );
      if (refusal != null) {
        setState(() => _coverNote = refusal);
        return;
      }
      final cropped = await QsSheet.show<ProfileCropResult>(
        context,
        builder: (_) =>
            ProfileCropSheet(bytes: bytes, kind: ProfileImageKind.cover),
      );
      if (cropped == null || !mounted || stale()) return;
      setState(() {
        _coverBusy = true;
        _coverNote = null;
      });
      try {
        final prepared = await shrinkProfileImagePng(
          cropped.bytes,
          ProfileImageRules.coverMaxUploadBytes,
        );
        if (prepared.length > ProfileImageRules.coverMaxUploadBytes) {
          throw const MobileSessionException(
            'الصورة كبيرة زيادة حتى بعد تصغيرها. اختر صورة أصغر، أو انشر من غير غلاف.',
          );
        }
        final upload = await widget.repository.requestQuizCoverUpload(
          mimeType: 'image/png',
          byteSize: prepared.length,
        );
        await widget.repository.uploadProfileImageBytes(
          upload: upload,
          bytes: prepared,
          mimeType: 'image/png',
        );
        // The draft this cover was picked for may be gone (published,
        // restored over, cover removed, account switched): its cover
        // must not land on the draft now on screen.
        if (!mounted || stale()) return;
        setState(() {
          _coverUrl = upload.publicUrl;
          _coverNote = 'اترفع غلاف الاختبار. هيظهر على بطاقته بعد النشر.';
        });
        _scheduleAutosave();
      } catch (error) {
        if (mounted && !stale()) {
          setState(
            () => _coverNote = error is MobileSessionException
                ? error.message
                : 'تعذر رفع الغلاف. الاختبار يقدر يتنشر من غيره، جرّب تاني بعدين.',
          );
        }
      } finally {
        _coverBusy = false;
        if (mounted) setState(() {});
      }
    } finally {
      _coverPicking = false;
      if (mounted) setState(() {});
    }
  }

  /// «ولّد الاسم بالذكاء الاصطناعي»: locks the name field and hands the
  /// naming to the AI, which names the quiz once extraction/generation
  /// lands its questions (or right away, when questions are already here).
  /// Pressing it again unlocks the field — even while a suggestion is
  /// in flight, whose landing then discards itself.
  void _toggleAiTitle() {
    if (_aiTitleLocked) {
      setState(() => _aiTitleLocked = false);
      return;
    }
    if (_titleBusy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _aiTitleLocked = true;
      _error = null;
    });
    final hasQuestions = _questions.any(
      (question) => question.question.text.trim().isNotEmpty,
    );
    if (hasQuestions) unawaited(_nameWithAi());
  }

  /// Names the locked quiz from its landed questions. The suggestion
  /// is applied only to the draft it was asked for: same epoch, same
  /// account, still locked, and the questions it read still the
  /// questions on screen — otherwise it re-asks once for the current
  /// questions instead of naming a draft it never saw.
  Future<void> _nameWithAi({String fallbackTitle = '', int attempt = 0}) async {
    if (_titleBusy) return;
    final token = _token();
    final summaries = _questions
        .map((question) => question.question.text.trim())
        .where((text) => text.isNotEmpty)
        .toList(growable: false);
    if (summaries.isEmpty) return;
    final fingerprint = summaries.join('\u0000');
    setState(() => _titleBusy = true);
    var named = '';
    try {
      final suggest =
          widget.titleSuggester ?? MobileAiService().suggestQuizTitle;
      named = (await suggest(
        title: _titleController.text,
        summaries: summaries,
      ))
          .trim();
    } catch (_) {
      // The fallback below is the naming; a failed suggestion must not
      // strand a locked, unnamed quiz.
      named = '';
    }
    if (!mounted) return;
    _titleBusy = false;
    // Unlocked by hand, a different draft, or a different account:
    // nothing is written over any of them.
    if (!_aiTitleLocked ||
        token.epoch != _draftEpoch ||
        _memberChanged(token.memberId)) {
      setState(() {});
      return;
    }
    final currentFingerprint = _questions
        .map((question) => question.question.text.trim())
        .where((text) => text.isNotEmpty)
        .join('\u0000');
    if (currentFingerprint != fingerprint) {
      if (attempt < 1) {
        unawaited(_nameWithAi(fallbackTitle: fallbackTitle, attempt: 1));
      } else {
        setState(
          () => _error =
              'الأسئلة اتغيرت أثناء توليد الاسم. اضغط زر الاسم تاني عشان يتولّد من الأسئلة الحالية، أو افتح الحقل واكتبه بنفسك.',
        );
      }
      return;
    }
    final chosen = named.length >= 2
        ? named
        : (fallbackTitle.trim().length >= 2 ? fallbackTitle.trim() : '');
    _applyingProgrammatic = true;
    try {
      setState(() {
        if (chosen.isNotEmpty) {
          _titleController.text = chosen;
          _aiTitleLocked = false;
          _error = null;
        } else {
          _error =
              'الذكاء الاصطناعي ما عرفش يسمّي الاختبار دلوقتي. اضغط زر الاسم تاني عشان تفتح الحقل وتكتبه بنفسك.';
        }
      });
    } finally {
      _applyingProgrammatic = false;
    }
    if (chosen.isNotEmpty) _scheduleAutosave();
  }

  /// The draft behind the chooser already holds work worth offering
  /// back before a new method replaces its questions.
  bool get _hasDraft => _formHasContent;

  void _backToChooser() {
    // Backing out mid-save/cover/title/AI-generation and starting
    // over is how a landing overwrote the next draft. A file job is
    // the exception: it keeps running on the worker, the chooser
    // shows it, and its landing is held if the draft moves on.
    if (_saving || _loadingDraft || _coverPicking || _coverBusy || _titleBusy) {
      setState(
        () => _error =
            _publishBlocker ?? 'استنى العملية اللي شغالة تخلص قبل ما ترجع.',
      );
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _enteredDraft = false);
  }

  /// The chooser tapped a method: open that method's own screen, and
  /// only that screen. Manual is the draft screen itself; the others
  /// are pushed routes that return their questions here.
  void _selectMethod(QuizCreationMethod method) {
    if (method != QuizCreationMethod.manual &&
        (_extracting || _fileRunInFlight || _aiGenerating)) {
      setState(
        () => _error =
            'لسه فيه عملية شغالة. استنى أسئلتها توصل قبل ما تبدأ طريقة تانية.',
      );
      return;
    }
    if (_navigationBusy && method != QuizCreationMethod.manual) {
      setState(
        () => _error = _publishBlocker ?? 'استنى العملية اللي شغالة تخلص الأول.',
      );
      return;
    }
    switch (method) {
      case QuizCreationMethod.fileExtraction:
        _openFilePage('literal');
      case QuizCreationMethod.fileGeneration:
        _openFilePage('generate');
      case QuizCreationMethod.topic:
      case QuizCreationMethod.pastedText:
      case QuizCreationMethod.voice:
        _openAiPage(method);
      case QuizCreationMethod.manual:
        setState(() => _enteredDraft = true);
    }
  }

  /// Opens one AI source's own screen. Backing out preserves the
  /// draft and the typed input; backing out mid-generation keeps the
  /// request running under the creator, and its questions are held
  /// for the maker when they arrive instead of vanishing with the
  /// page or landing over newer work.
  Future<void> _openAiPage(QuizCreationMethod method) async {
    if (_isEditing || _extracting || _aiGenerating || _navigationBusy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final sourceLabel = switch (method) {
      QuizCreationMethod.pastedText => 'النص الملصق',
      QuizCreationMethod.voice => 'التسجيل الصوتي',
      _ => 'الموضوع',
    };
    _aiPageOpen = true;
    final pageGeneration = ++_aiPageGeneration;
    bool pageStillOpen() => _aiPageOpen && pageGeneration == _aiPageGeneration;
    final generator = _CreatorAiGenerator(
      inner: widget.aiGenerator ?? MobileAiService(),
      onStart: (count, types) {
        _aiRequest = (count: count, types: types, token: _token());
        if (mounted) setState(() => _aiGenerating = true);
      },
      onResult: (result) {
        final request = _aiRequest;
        if (mounted) setState(() => _aiGenerating = false);
        if (pageStillOpen()) return;
        // The maker backed out while this ran: land or hold it here.
        _onAiGenerated(
          result,
          sourceLabel,
          token: request?.token,
          expectedCount: request?.count ?? 0,
          expectedTypes: request?.types ?? const {},
        );
      },
      onError: (error) {
        if (mounted) setState(() => _aiGenerating = false);
        if (!pageStillOpen() && mounted) {
          setState(
            () => _error = error is MobileSessionException
                ? error.message
                : 'تعذر توليد الأسئلة الآن. حاول مرة أخرى بعد لحظات.',
          );
        }
      },
      onTranscribed: (text) {
        if (pageStillOpen()) return;
        // Transcription finished after backing out: keep the words
        // in the voice draft instead of dropping them.
        final current = _aiDraft.transcript.text.trim();
        _aiDraft.transcript.text = current.isEmpty ? text : '$current\n$text';
      },
    );
    final result = await Navigator.of(context).push<QuizAiGenerationResult>(
      QsRoute(
        builder: (_) => switch (method) {
          QuizCreationMethod.pastedText => QuizTextGenerationScreen(
              generator: generator,
              draft: _aiDraft,
              aiTitleLocked: _aiTitleLocked,
              onToggleAiTitle: _toggleAiTitle,
              readAiTitleLocked: () => _aiTitleLocked,
            ),
          QuizCreationMethod.voice => QuizVoiceGenerationScreen(
              generator: generator,
              draft: _aiDraft,
              aiTitleLocked: _aiTitleLocked,
              onToggleAiTitle: _toggleAiTitle,
              readAiTitleLocked: () => _aiTitleLocked,
            ),
          _ => QuizTopicGenerationScreen(
              generator: generator,
              draft: _aiDraft,
              aiTitleLocked: _aiTitleLocked,
              onToggleAiTitle: _toggleAiTitle,
              readAiTitleLocked: () => _aiTitleLocked,
            ),
        },
      ),
    );
    if (pageGeneration == _aiPageGeneration) _aiPageOpen = false;
    if (!mounted) return;
    if (result == null) {
      if (_aiGenerating) {
        setState(
          () => _error =
              'التوليد لسه شغال في الخلفية. أسئلته هتوصلك هنا لما تخلص، ومش هتنزل فوق مسودة عدّلتها.',
        );
      }
      return;
    }
    final request = _aiRequest;
    _onAiGenerated(
      result.result,
      result.sourceLabel,
      token: request?.token,
      expectedCount: request?.count ?? 0,
      expectedTypes: request?.types ?? const {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final classroomName = widget.classroomName;
    final entered = _enteredDraft || _isEditing;
    final form = QuizCreatorForm(
      editing: _isEditing,
      onBack: _isEditing
          ? (Navigator.of(context).canPop()
              ? () => Navigator.of(context).pop()
              : null)
          : _backToChooser,
      formKey: _formKey,
      titleController: _titleController,
      descriptionController: _descriptionController,
      categoryController: _categoryController,
      timeLimitController: _timeLimitController,
      essayGradingMode: _essayGradingMode,
      onEssayGradingModeChanged: (mode) {
        setState(() => _essayGradingMode = mode);
        _onFormChanged();
      },
      coverUrl: _coverUrl,
      coverBusy: _coverBusy || _coverPicking,
      coverNote: _coverNote,
      onPickCover: _pickCover,
      onRemoveCover: () {
        // Bumping the revision strands any cover upload still in
        // flight: removing the cover is the maker's last word.
        _coverRevision++;
        setState(() {
          _coverUrl = '';
          _coverNote = null;
        });
        _onFormChanged();
      },
      onToggleAiTitle: _isEditing ? null : _toggleAiTitle,
      aiTitleLocked: _aiTitleLocked,
      titleBusy: _titleBusy,
      sourceFileName: _sourceFileName,
      fileMode: _fileMode,
      restorableDraft: _restorableDraft,
      onRestoreDraft: _restoreDraft,
      onDiscardDraft: _discardDraft,
      onFormChanged: _onFormChanged,
      onStructuralChanged: _onStructuralChanged,
      questions: _questions,
      saving: _saving || _loadingDraft,
      error: _error,
      extracting: _extracting,
      uploadProgress: _uploadProgress,
      extractionNote: _extractionNote,
      aiNote: _aiNote,
      landedSignal: _landedSignal,
      // Asks the worker again about the job the screen is holding,
      // without another upload.
      onResumeJob: _extracting && !_resumeInFlight ? _resumeStoredJob : null,
      onAddQuestion: _addQuestion,
      onAddEssayQuestion: _addEssayQuestion,
      onRemoveQuestion: _removeQuestion,
      onDuplicateQuestion: _duplicateQuestion,
      onMoveQuestion: _moveQuestion,
      onSave: _save,
      resetSignal: _formEpoch,
    );
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (entered &&
              !_isEditing &&
              classroomName != null &&
              classroomName.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: QsSpace.page,
                vertical: QsSpace.sm,
              ),
              decoration: BoxDecoration(
                color: t.paperRaised,
                border: Border(bottom: BorderSide(color: t.line)),
              ),
              child: Row(
                children: [
                  Icon(Icons.school_rounded, size: 18, color: t.accent),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Text(
                      'الاختبار ده هيتنشر لفصل «$classroomName» بس، مش في الكتالوج العام.',
                      style: QsType.small(t).copyWith(height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          if (_pendingLandings.isNotEmpty)
            _PendingLandingBanner(
              landing: _pendingLandings.first,
              moreCount: _pendingLandings.length - 1,
              onApply: () {
                final landing = _pendingLandings.first;
                setState(() => _pendingLandings.removeAt(0));
                landing.apply();
              },
              onDiscard: () {
                final landing = _pendingLandings.first;
                setState(() => _pendingLandings.removeAt(0));
                landing.discard?.call();
              },
            ),
          if (_expectationMismatch != null)
            _ExpectationBanner(
              message: _expectationMismatch!,
              onAccept: () => setState(() {
                _expectedResult = null;
                _lastMismatch = null;
                _error = null;
              }),
            ),
          Expanded(
            child: AnimatedSwitcher(
              duration: qsReduceMotion(context)
                  ? QsMotion.reducedFade
                  : QsMotion.tabSwitch,
              switchInCurve: QsMotion.easeEnter,
              switchOutCurve: QsMotion.easeExit,
              transitionBuilder: (child, animation) {
                final isRtl = Directionality.of(context) == TextDirection.rtl;
                final travel = qsReduceMotion(context) ? 0.0 : 0.04;
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset(isRtl ? -travel : travel, 0),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                );
              },
              child: entered
                  ? KeyedSubtree(
                      key: const ValueKey('creator-manual-screen'),
                      child: _isEditing
                          ? form
                          : QuizManualCreatorScreen(
                              onBackToChooser: _backToChooser,
                              child: form,
                            ),
                    )
                  : KeyedSubtree(
                      key: const ValueKey('creator-chooser-screen'),
                      child: QuizCreationChooserScreen(
                        onSelect: _selectMethod,
                        classroomName: classroomName,
                        sourceFileName: _sourceFileName,
                        extracting: _extracting,
                        uploadProgress: _uploadProgress,
                        extractionNote: _extractionNote,
                        error: _error,
                        onResumeJob:
                            _extracting && !_resumeInFlight
                                ? _resumeStoredJob
                                : null,
                        hasDraft: _hasDraft,
                        onContinueDraft: () =>
                            setState(() => _enteredDraft = true),
                        restorableDraftTitle: _restorableDraft?.title,
                        restorableDraftQuestions:
                            _restorableDraft?.questions.length ?? 0,
                        onRestoreDraft: _restoreDraft,
                        onDiscardDraft: _discardDraft,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Questions that arrived after the draft moved on, waiting for the
/// maker's explicit say-so. Nothing here lands on its own.
class _PendingLandingBanner extends StatelessWidget {
  const _PendingLandingBanner({
    required this.landing,
    required this.moreCount,
    required this.onApply,
    required this.onDiscard,
  });

  final _PendingLanding landing;
  final int moreCount;
  final VoidCallback onApply;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.sm,
        QsSpace.page,
        QsSpace.sm,
      ),
      decoration: BoxDecoration(
        color: t.accent.withValues(alpha: t.isDark ? .14 : .08),
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.fact_check_outlined, size: 18, color: t.accent),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text(
                  moreCount > 0
                      ? '${landing.label} وفيه $moreCount نتيجة تانية مستنية بعدها.'
                      : landing.label,
                  style: QsType.small(t).copyWith(height: 1.6),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: 'حطها في المسودة',
                  height: 44,
                  icon: Icons.check_rounded,
                  onPressed: onApply,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'تجاهلها',
                  height: 44,
                  icon: Icons.delete_outline_rounded,
                  onPressed: onDiscard,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The exact-count/types debt, with the maker's explicit override.
class _ExpectationBanner extends StatelessWidget {
  const _ExpectationBanner({required this.message, required this.onAccept});

  final String message;
  final VoidCallback onAccept;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.sm,
        QsSpace.page,
        QsSpace.sm,
      ),
      decoration: BoxDecoration(
        color: t.brick.withValues(alpha: t.isDark ? .16 : .08),
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline_rounded, size: 18, color: t.brick),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Text(message, style: QsType.small(t).copyWith(height: 1.6)),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'اعتمد العدد والأنواع الحالية',
            height: 44,
            icon: Icons.check_rounded,
            onPressed: onAccept,
          ),
        ],
      ),
    );
  }
}

/// Pure form so the layout can be captured without a repository.
///
/// The manual / review screen: a four-step wizard (الأساسيات، الأسئلة،
/// الإعدادات، المراجعة والنشر) over the draft the screen owns. It holds
/// no creation source of any other method — no file doors, no AI panel,
/// no tabs; those live on their own screens and land their questions
/// here. State lives in the controllers and question drafts, every step
/// stays mounted offstage so nothing typed is lost going back and
/// forth, and the progress segments read live from what is actually
/// typed. Step blockers only guard navigation; the screen still
/// re-validates everything before it writes.
class QuizCreatorForm extends StatefulWidget {
  const QuizCreatorForm({
    super.key,
    this.editing = false,
    this.onBack,
    required this.formKey,
    required this.titleController,
    required this.descriptionController,
    required this.categoryController,
    this.timeLimitController,
    this.essayGradingMode = 'manual',
    this.onEssayGradingModeChanged,
    this.coverUrl = '',
    this.coverBusy = false,
    this.coverNote,
    this.onPickCover,
    this.onRemoveCover,
    this.onToggleAiTitle,
    this.aiTitleLocked = false,
    this.titleBusy = false,
    this.sourceFileName = '',
    this.fileMode = 'literal',
    this.restorableDraft,
    this.onRestoreDraft,
    this.onDiscardDraft,
    this.onFormChanged,
    this.onStructuralChanged,
    required this.questions,
    required this.saving,
    required this.error,
    this.extracting = false,
    this.uploadProgress = 0,
    this.onResumeJob,
    this.extractionNote,
    this.aiNote,
    this.landedSignal = 0,
    required this.onAddQuestion,
    this.onAddEssayQuestion,
    required this.onRemoveQuestion,
    this.onDuplicateQuestion,
    this.onMoveQuestion,
    required this.onSave,
    this.resetSignal = 0,
  });

  final bool editing;
  final VoidCallback? onBack;
  final GlobalKey<FormState> formKey;
  final TextEditingController titleController;
  final TextEditingController descriptionController;
  final TextEditingController categoryController;

  /// Depth-2 creator fields. All optional so a capture of the plain form
  /// still renders; the screen passes every one.
  final TextEditingController? timeLimitController;
  final String essayGradingMode;
  final ValueChanged<String>? onEssayGradingModeChanged;
  final String coverUrl;
  final bool coverBusy;
  final String? coverNote;
  final Future<void> Function()? onPickCover;
  final VoidCallback? onRemoveCover;

  /// «ولّد الاسم بالذكاء الاصطناعي»: locks/unlocks the name field. Null
  /// hides the button (editing, or a capture that does not exercise it).
  final VoidCallback? onToggleAiTitle;
  final bool aiTitleLocked;
  final bool titleBusy;

  /// The file the questions came from, when they came from one: its name
  /// stands first at the top of the basics step, read-only, and
  /// [fileMode] says how it was read (`literal` extracted its own
  /// questions, `generate` wrote new ones from its explanation). The
  /// file itself is chosen and processed on that method's own screen,
  /// never here.
  final String sourceFileName;
  final String fileMode;
  final CreatorDraft? restorableDraft;
  final VoidCallback? onRestoreDraft;
  final Future<void> Function()? onDiscardDraft;
  final VoidCallback? onFormChanged;

  /// Structural edits (type/key/figure) the text controllers do not
  /// carry. Falls back to [onFormChanged] in a capture.
  final VoidCallback? onStructuralChanged;
  final List<QuizQuestionDraft> questions;
  final bool saving;
  final String? error;
  final bool extracting;

  /// Asks the worker for the running job's state again. Null when nothing is
  /// running, so the strip never offers a refresh that has nothing to ask.
  final VoidCallback? onResumeJob;
  final double uploadProgress;
  final String? extractionNote;

  /// What the last AI generation landed, shown over the question list.
  final String? aiNote;

  /// Bumped by the screen when a file job's questions land in the draft;
  /// the wizard walks to the questions step to review them.
  final int landedSignal;
  final VoidCallback onAddQuestion;
  final VoidCallback? onAddEssayQuestion;
  final ValueChanged<int> onRemoveQuestion;

  /// «نسخ السؤال» and move up/down on a card. Optional so a capture
  /// of the plain form still renders; the screen passes both.
  final ValueChanged<int>? onDuplicateQuestion;
  final void Function(int index, int delta)? onMoveQuestion;
  final Future<void> Function() onSave;

  /// Bumped by the screen after a publish resets the form, so the
  /// wizard returns to its first step with the blank form.
  final int resetSignal;

  @override
  State<QuizCreatorForm> createState() => _QuizCreatorFormState();
}

class _QuizCreatorFormState extends State<QuizCreatorForm>
    with SingleTickerProviderStateMixin {
  final Set<TextEditingController> _listened = <TextEditingController>{};

  /// The wizard: 0 الأساسيات, 1 الأسئلة, 2 الإعدادات, 3 المراجعة والنشر.
  /// Every step stays mounted (offstage when inactive) so text, scroll
  /// position and the AI panel's own state survive going back and forth;
  /// only the outgoing step paints during the slide, then it goes offstage.
  int _step = 0;
  int _furthestStep = 0;
  int? _previousStep;
  int _direction = 1;
  String? _stepError;
  late final AnimationController _transition;

  /// Bumped only when what the header shows actually changes (named,
  /// complete-question count, time limit), so typing rebuilds the small
  /// header at most — never the whole wizard with every question card.
  /// The steps themselves read the controllers when they are built, so
  /// completeness and the review are fresh again at every step change.
  final ValueNotifier<int> _headerRevision = ValueNotifier<int>(0);
  (bool, int, int, String)? _headerSignature;

  static const _stepLabels = ['الأساسيات', 'الأسئلة', 'الإعدادات', 'المراجعة'];
  static const _stepCount = 4;

  (bool, int, int, String) get _currentHeaderSignature => (
        _namedOrLocked,
        widget.questions.where(_questionComplete).length,
        widget.questions.length,
        widget.timeLimitController?.text.trim() ?? '',
      );

  void _onTextChanged() {
    if (!mounted) return;
    // Clearing a shown step error is the only whole-form rebuild a
    // keystroke still needs; everything else the text feeds is either
    // the header (notifier below) or re-read at the next step change.
    if (_stepError != null) {
      setState(() => _stepError = null);
    }
    final signature = _currentHeaderSignature;
    if (signature != _headerSignature) {
      _headerSignature = signature;
      _headerRevision.value++;
    }
    widget.onFormChanged?.call();
  }

  void _syncListeners() {
    final wanted = <TextEditingController>{
      widget.titleController,
      widget.descriptionController,
      widget.categoryController,
      if (widget.timeLimitController != null) widget.timeLimitController!,
      for (final question in widget.questions) ...[
        question.question,
        question.modelAnswer,
        question.explanation,
        ...question.options,
      ],
    };
    for (final controller in _listened.difference(wanted)) {
      controller.removeListener(_onTextChanged);
    }
    for (final controller in wanted.difference(_listened)) {
      controller.addListener(_onTextChanged);
    }
    _listened
      ..clear()
      ..addAll(wanted);
  }

  @override
  void initState() {
    super.initState();
    _syncListeners();
    _headerSignature = _currentHeaderSignature;
    // A document handed in at open extracts at once, and a source
    // screen's questions land here already made: start where the
    // progress and questions are reviewed instead of on the basics.
    if (!widget.editing &&
        (widget.extracting ||
            widget.aiNote != null ||
            widget.extractionNote != null)) {
      _step = 1;
      _furthestStep = 1;
    }
    _transition = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
      value: 1,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed &&
            mounted &&
            _previousStep != null) {
          setState(() => _previousStep = null);
        }
      });
  }

  @override
  void didUpdateWidget(covariant QuizCreatorForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncListeners();
    // This rebuild already repaints the header with the new values
    // (questions landed, AI title locked, cover picked), so the
    // signature just re-baselines for the next keystroke.
    _headerSignature = _currentHeaderSignature;
    if (widget.resetSignal != oldWidget.resetSignal) {
      // Published and reset by the screen: the wizard starts over too.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _step = 0;
          _furthestStep = 0;
          _previousStep = null;
          _stepError = null;
        });
        _transition.value = 1;
      });
      return;
    }
    // Extraction starting, or a generated quiz landing, while the maker is
    // still on the basics: take them to the questions those land in. Once
    // they have moved on themselves, never yank them back.
    final landed = (!oldWidget.extracting && widget.extracting) ||
        (oldWidget.aiNote == null && widget.aiNote != null) ||
        widget.landedSignal != oldWidget.landedSignal;
    if (landed && _step == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _step == 0) _goTo(1);
      });
    }
  }

  @override
  void dispose() {
    _transition.dispose();
    _headerRevision.dispose();
    for (final controller in _listened) {
      controller.removeListener(_onTextChanged);
    }
    super.dispose();
  }

  bool _questionComplete(QuizQuestionDraft question) => question.isComplete;

  bool get _named => widget.titleController.text.trim().length >= 2;

  /// A locked name is a name on its way: the AI names the quiz once the
  /// questions land, so the basics step may be left before it exists. The
  /// review step still refuses to publish an unnamed quiz.
  bool get _namedOrLocked => _named || widget.aiTitleLocked;

  bool get _anyComplete => widget.questions.any(_questionComplete);

  bool get _allComplete =>
      widget.questions.isNotEmpty && widget.questions.every(_questionComplete);

  bool get _timeValid {
    final controller = widget.timeLimitController;
    if (controller == null) return true;
    return creatorParseTimeLimit(controller.text) != null;
  }

  /// Honest per-step completion for the progress segments: filled only
  /// when the step truly holds what it asks for.
  List<bool> get _stepValid => [
        _namedOrLocked,
        _anyComplete,
        _timeValid,
        _named && _allComplete && _timeValid,
      ];

  /// Why this step cannot be left forwards yet, in words; null to proceed.
  /// Questions only ask for one complete question here — the rest may
  /// still be drafted, and the review step names what is missing before
  /// anything publishes.
  String? _stepBlocker(int step) {
    switch (step) {
      case 0:
        return _namedOrLocked
            ? null
            : 'اكتب اسمًا واضحًا للاختبار الأول، أو اضغط «ولّد الاسم بالذكاء الاصطناعي» وكمّل للأسئلة.';
      case 1:
        return _anyComplete
            ? null
            : 'اكتب سؤالًا مكتملًا واحدًا على الأقل قبل ما تكمّل — '
                'سؤال الاختيار محتاج نص وأول اختيارين، والمقالي محتاج نصه بس. '
                'أو ارجع لطرق الإنشاء واختر طريقة تانية تجيب الأسئلة.';
      case 2:
        return _timeValid
            ? null
            : 'الحد الزمني بالدقائق من 0 (مفتوح) لحد 1440. راجعه وكمّل.';
      default:
        return null;
    }
  }

  void _goTo(int step) {
    if (step == _step || step < 0 || step >= _stepCount) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final reduceMotion = qsReduceMotion(context);
    _transition.duration =
        reduceMotion ? QsMotion.reducedFade : const Duration(milliseconds: 250);
    setState(() {
      _direction = step > _step ? 1 : -1;
      _previousStep = _step;
      _step = step;
      if (step > _furthestStep) _furthestStep = step;
      _stepError = null;
    });
    _transition.forward(from: 0);
  }

  void _next() {
    final blocker = _stepBlocker(_step);
    if (blocker != null) {
      // One message, pinned above the nav — not the field's own copy too.
      setState(() => _stepError = blocker);
      return;
    }
    _goTo(_step + 1);
  }

  void _back() => _goTo(_step - 1);

  /// Publish from the review step: anything still missing sends the maker
  /// to the step that owns it, with the reason, instead of a dead save.
  /// The screen re-checks everything before it writes, as before.
  void _publish() {
    if (widget.saving) return;
    if (!_named) {
      _goTo(0);
      setState(
        () => _stepError = widget.aiTitleLocked
            ? 'الاسم لسه هيتولّد بالذكاء الاصطناعي بعد ما الأسئلة توصل. استخرج أو ولّد الأسئلة الأول، أو افتح حقل الاسم واكتبه بنفسك.'
            : _stepBlocker(0),
      );
      return;
    }
    if (!_allComplete) {
      _goTo(1);
      setState(
        () => _stepError =
            'لسه فيه أسئلة ناقصة. اكتب نص كل سؤال، واملأ كل اختياراته '
                'من غير اختيار فاضي في النص أو مكرر، وعلّم الإجابة الصح '
                'على اختيار مليان. السؤال المقالي محتاج نصه بس.',
      );
      return;
    }
    if (!_timeValid) {
      _goTo(2);
      setState(() => _stepError = _stepBlocker(2));
      return;
    }
    // Fields that arrived past their caps (AI title, restored draft,
    // an edited quiz over 200 questions) go back to the step that
    // owns them instead of publishing into a cold refusal.
    final fieldError = creatorPublishFieldError(
      title: widget.titleController.text,
      description: widget.descriptionController.text,
      category: widget.categoryController.text,
      questionCount: widget.questions.length,
    );
    if (fieldError != null) {
      _goTo(
        widget.questions.length > 200
            ? 1
            : widget.categoryController.text.trim().length > 80
                ? 2
                : 0,
      );
      setState(() => _stepError = fieldError);
      return;
    }
    setState(() => _stepError = null);
    widget.onSave();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final completeQuestions = widget.questions.where(_questionComplete).length;
    final steps = <Widget>[
      _BasicsStep(form: widget),
      _QuestionsStep(form: widget, completeQuestions: completeQuestions),
      _SettingsStep(form: widget),
      _ReviewStep(
        form: widget,
        completeQuestions: completeQuestions,
        onJumpToStep: _goTo,
      ),
    ];
    return QsPaper(
      child: Form(
        key: widget.formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Live from the controllers without a whole-form rebuild
            // per keystroke: _onTextChanged bumps the revision only
            // when a value shown here flips.
            ValueListenableBuilder<int>(
              valueListenable: _headerRevision,
              builder: (context, _, __) => _CreatorHeader(
                editing: widget.editing,
                onBack: widget.saving ? null : widget.onBack,
                labels: _stepLabels,
                step: _step,
                furthestStep: _furthestStep,
                valid: _stepValid,
                onTapStep: _goTo,
                named: _namedOrLocked,
                completeQuestions:
                    widget.questions.where(_questionComplete).length,
                totalQuestions: widget.questions.length,
                timeLimitController: widget.timeLimitController,
                hasCover: widget.coverUrl.isNotEmpty,
              ),
            ),
            // The running job, on whichever step the member walked back in
            // on: the reading is the server's, so it is still going whatever
            // the screen was showing when the app closed (Youssef,
            // 2026-12-26). «بيتقرأ» is the same word the file card uses.
            if (widget.extracting)
              _RunningJobStrip(
                progress: widget.uploadProgress,
                onRefresh: widget.onResumeJob,
              ),
            Expanded(
              child: IgnorePointer(
                // While the save is in flight the form is read-only:
                // edits made now would either publish half-typed or
                // be reset away with the published quiz.
                ignoring: widget.saving,
                child: Stack(
                fit: StackFit.expand,
                children: [
                  for (var i = 0; i < _stepCount; i++)
                    Offstage(
                      offstage: i != _step && i != _previousStep,
                      child: ExcludeSemantics(
                        excluding: i != _step,
                        child: IgnorePointer(
                          ignoring: i != _step,
                          child: AnimatedBuilder(
                            animation: _transition,
                            builder: (context, child) {
                              final curved = QsMotion.easeTravel.transform(
                                _transition.value,
                              );
                              final isRtl = Directionality.of(context) ==
                                  TextDirection.rtl;
                              // Forward in RTL travels leftwards, so the
                              // incoming step enters from the left; mirror
                              // for LTR, and reverse when going back.
                              final travel =
                                  qsReduceMotion(context) ? 0.0 : 0.07;
                              final enterFrom =
                                  (isRtl ? -travel : travel) * _direction;
                              final double dx;
                              final double opacity;
                              if (i == _step) {
                                dx = enterFrom * (1 - curved);
                                opacity = curved;
                              } else {
                                dx = -enterFrom * curved;
                                opacity = 1 - curved;
                              }
                              return Opacity(
                                opacity: opacity.clamp(0.0, 1.0),
                                child: FractionalTranslation(
                                  translation: Offset(dx, 0),
                                  child: child,
                                ),
                              );
                            },
                            child: steps[i],
                          ),
                        ),
                      ),
                    ),
                  // The last 14px of the step's viewport fade into the
                  // page instead of ending on a hard cut under the pinned
                  // strip (main, 2026-12-27: a cut of live text under a
                  // pinned button reads as a layout fault even when the
                  // scroll maths is right).
                  PositionedDirectional(
                    start: 0,
                    end: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(
                        height: 14,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [t.paper.withValues(alpha: 0), t.paper],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                ),
              ),
            ),
            if (_stepError != null || widget.error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  QsSpace.page,
                  QsSpace.sm,
                  QsSpace.page,
                  0,
                ),
                child: _CreatorErrorBox(
                  stepError: _stepError,
                  error: widget.error,
                ),
              ),
            _WizardNavBar(
              step: _step,
              lastStep: _stepCount - 1,
              editing: widget.editing,
              saving: widget.saving,
              onBack: _back,
              onNext: _next,
              onPublish: _publish,
            ),
          ],
        ),
      ),
    );
  }
}

/// The sticky head of the wizard: what this step is for, where the maker
/// stands in the four steps, and a one-line summary of the quiz so far.
/// It replaces the old stack of a progress card (four big tiles over a
/// second progress bar) plus a repeated hero and paragraph inside every
/// step, which buried the actual fields below two headers.
class _CreatorHeader extends StatelessWidget {
  const _CreatorHeader({
    required this.editing,
    required this.onBack,
    required this.labels,
    required this.step,
    required this.furthestStep,
    required this.valid,
    required this.onTapStep,
    required this.named,
    required this.completeQuestions,
    required this.totalQuestions,
    required this.timeLimitController,
    required this.hasCover,
  });

  final bool editing;
  final VoidCallback? onBack;
  final List<String> labels;
  final int step;
  final int furthestStep;
  final List<bool> valid;
  final ValueChanged<int> onTapStep;
  final bool named;
  final int completeQuestions;
  final int totalQuestions;
  final TextEditingController? timeLimitController;
  final bool hasCover;

  static const _titles = [
    'أساسيات الاختبار',
    'أسئلة الاختبار',
    'إعدادات الاختبار',
    'المراجعة والنشر',
  ];

  String get _purpose {
    switch (step) {
      case 0:
        return editing
            ? 'الأسئلة زي ما سبتها. عدّل اللي تحبه خطوة خطوة، والحفظ في الآخر.'
            : 'اسم واضح ووصف قصير وغلاف اختياري.';
      case 1:
        return 'راجع الأسئلة وعدّلها أو اكتبها بنفسك — كلها في قائمة واحدة.';
      case 2:
        return 'التصنيف والوقت وتصحيح المقالي.';
      default:
        return editing
            ? 'راجع التعديل كله، وبعدين اضغط «احفظ التعديل» تحت.'
            : 'راجع كل حاجة، وبعدين انشر من تحت.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    // Compact head (Youssef, 2026-12-27: everything here was too big and
    // fought the content): one row, the title at section size, one small
    // line of guidance, a small counter, then the ribbon and the state
    // chips at micro size.
    return Container(
      padding: const EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.sm,
        QsSpace.page,
        6,
      ),
      decoration: BoxDecoration(
        color: t.paperRaised,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (onBack != null) ...[
                QsPressable(
                  borderRadius: 999,
                  onTap: onBack!,
                  semanticLabel: 'رجوع',
                  child: Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: t.line),
                    ),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 17,
                      color: t.inkSoft,
                    ),
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      editing && step == 0 ? 'تعديل الاختبار' : _titles[step],
                      style: QsType.section(t).copyWith(fontSize: 17),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _purpose,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.micro(
                        t,
                      ).copyWith(fontSize: 11.5, height: 1.35),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Text(
                '${step + 1}/${labels.length}',
                style: QsType.micro(t).copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  color: t.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _WizardProgress(
            labels: labels,
            step: step,
            furthestStep: furthestStep,
            valid: valid,
            onTapStep: onTapStep,
          ),
          const SizedBox(height: 6),
          _SummaryChips(
            named: named,
            completeQuestions: completeQuestions,
            totalQuestions: totalQuestions,
            timeLimitController: timeLimitController,
            hasCover: hasCover,
          ),
        ],
      ),
    );
  }
}

/// One scrolling line of honest summary chips: what is ready and what is
/// still missing, readable from any step without opening the review.
class _SummaryChips extends StatelessWidget {
  const _SummaryChips({
    required this.named,
    required this.completeQuestions,
    required this.totalQuestions,
    required this.timeLimitController,
    required this.hasCover,
  });

  final bool named;
  final int completeQuestions;
  final int totalQuestions;
  final TextEditingController? timeLimitController;
  final bool hasCover;

  @override
  Widget build(BuildContext context) {
    final allComplete =
        totalQuestions > 0 && completeQuestions == totalQuestions;
    final chips = <Widget>[
      _SummaryChip(
        icon: Icons.title_rounded,
        label: named ? 'الاسم ✓' : 'الاسم ناقص',
        done: named,
      ),
      _SummaryChip(
        icon: Icons.fact_check_outlined,
        label: 'الأسئلة $completeQuestions/$totalQuestions',
        done: allComplete,
      ),
      if (timeLimitController != null) _timeChip(),
      _SummaryChip(
        icon: Icons.image_outlined,
        label: hasCover ? 'غلاف ✓' : 'غلاف',
        done: hasCover,
      ),
    ];
    // Wrapped, not scrolled: the strip used to run off the screen edge and
    // cut the last chip mid-word («الوقت مفتـ…»). Every state now reads whole.
    return Wrap(spacing: QsSpace.sm, runSpacing: QsSpace.sm, children: chips);
  }

  Widget _timeChip() {
    final value = creatorParseTimeLimit(timeLimitController!.text);
    final valid = value != null;
    return _SummaryChip(
      icon: Icons.timer_outlined,
      label: !valid
          ? 'الوقت خطأ'
          : value == 0
              ? 'مفتوح'
              : '$value دقيقة',
      done: valid,
      warn: !valid,
    );
  }
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({
    required this.icon,
    required this.label,
    required this.done,
    this.warn = false,
  });

  final IconData icon;
  final String label;
  final bool done;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fg = warn
        ? t.brick
        : done
            ? t.accent
            : t.inkSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: t.isDark ? .14 : .08),
        borderRadius: BorderRadius.circular(QsRadius.chip),
        border: Border.all(color: fg.withValues(alpha: t.isDark ? .4 : .3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            maxLines: 1,
            style: QsType.micro(
              t,
            ).copyWith(fontSize: 10.5, color: fg, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

/// A grouped section inside a step: one card, a clear heading and a short
/// line saying what belongs here, then the fields. Groups inside the card
/// are separated by hairlines, never by a card inside the card.
class _CreatorSection extends StatelessWidget {
  const _CreatorSection({
    required this.title,
    this.subtitle,
    required this.child,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: QsType.cardTitle(t).copyWith(fontSize: 15)),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: QsType.micro(t).copyWith(fontSize: 11.5, height: 1.4),
            ),
          ],
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

/// The wizard's progress, compact: four labelled segments, each a slim
/// bar over its name (a check once the step truly holds what it asks
/// for). No card around it and no second bar under it. Visited steps
/// are tappable to go back.
class _WizardProgress extends StatelessWidget {
  const _WizardProgress({
    required this.labels,
    required this.step,
    required this.furthestStep,
    required this.valid,
    required this.onTapStep,
  });

  final List<String> labels;
  final int step;
  final int furthestStep;
  final List<bool> valid;
  final ValueChanged<int> onTapStep;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Row(
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0) const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Semantics(
              button: i <= furthestStep && i != step,
              selected: i == step,
              label: 'الخطوة ${i + 1} من ${labels.length}: ${labels[i]}',
              child: QsPressable(
                borderRadius: QsRadius.tile,
                onTap:
                    i <= furthestStep && i != step ? () => onTapStep(i) : null,
                semanticLabel:
                    'الخطوة ${i + 1} من ${labels.length}: ${labels[i]}',
                child: Container(
                  constraints: const BoxConstraints(minHeight: 30),
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedContainer(
                        duration: QsMotion.press,
                        curve: QsMotion.easeEnter,
                        height: i == step ? 3 : 2,
                        decoration: BoxDecoration(
                          color: i == step
                              ? t.primaryFill
                              : valid[i]
                                  ? t.accent
                                  : t.lineStrong,
                          borderRadius: BorderRadius.circular(QsRadius.chip),
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (valid[i] && i != step) ...[
                              Icon(
                                Icons.check_rounded,
                                size: 13,
                                color: t.accent,
                              ),
                              const SizedBox(width: 3),
                            ],
                            Text(
                              labels[i],
                              maxLines: 1,
                              softWrap: false,
                              style: QsType.micro(t).copyWith(
                                color:
                                    i == step || valid[i] ? t.ink : t.inkSoft,
                                fontWeight: i == step
                                    ? FontWeight.w900
                                    : FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// السابق / التالي pinned under every step; on the review step التالي
/// becomes the publish action itself, in the same place the thumb expects.
class _WizardNavBar extends StatelessWidget {
  const _WizardNavBar({
    required this.step,
    required this.lastStep,
    required this.editing,
    required this.saving,
    required this.onBack,
    required this.onNext,
    required this.onPublish,
  });

  final int step;
  final int lastStep;
  final bool editing;
  final bool saving;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final VoidCallback onPublish;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final isLast = step == lastStep;
    // A raised strip with a hairline over it, so the sticky actions read
    // as chrome pinned under the step, not as one more block in the form.
    return Container(
      padding: const EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.sm,
        QsSpace.page,
        QsSpace.sm,
      ),
      decoration: BoxDecoration(
        color: t.paperRaised,
        border: Border(top: BorderSide(color: t.line)),
      ),
      child: Row(
        children: [
          if (step > 0) ...[
            Expanded(
              child: QsGhostButton(
                label: 'السابق',
                height: 46,
                icon: Icons.arrow_forward_rounded,
                onPressed: saving && isLast ? null : onBack,
              ),
            ),
            const SizedBox(width: QsSpace.sm),
          ],
          Expanded(
            flex: step > 0 ? 2 : 1,
            child: QsPrimaryButton(
              height: 46,
              label: isLast
                  ? (saving
                      ? 'بيتم الحفظ...'
                      : (editing ? 'احفظ التعديل' : 'حفظ ونشر الاختبار'))
                  : 'التالي',
              icon: isLast
                  ? (saving ? null : Icons.publish_rounded)
                  : Icons.arrow_back_rounded,
              busy: isLast && saving,
              onPressed: isLast ? (saving ? null : onPublish) : onNext,
            ),
          ),
        ],
      ),
    );
  }
}

/// Step 1 — الأساسيات: what the quiz is called, what it is about, its
/// cover, and the saved draft offered back before anything is typed over.
class _BasicsStep extends StatelessWidget {
  const _BasicsStep({required this.form});

  final QuizCreatorForm form;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ListView(
      key: const PageStorageKey('creator-step-basics'),
      padding: EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.md,
        QsSpace.page,
        QsSpace.bottomBarClearanceFor(context),
      ),
      children: [
        // The file comes first: when the questions came from a file,
        // its name stands at the very top, read-only, over the quiz's
        // own name. Choosing or processing a file happens on that
        // method's own screen, never here.
        if (!form.editing && form.sourceFileName.trim().isNotEmpty) ...[
          QsRise(child: _SourceFileBanner(form: form)),
          const SizedBox(height: QsSpace.lg),
        ],
        if (form.restorableDraft != null) ...[
          QsRise(
            index: 1,
            child: _DraftRestoreCard(
              draft: form.restorableDraft!,
              onRestore: form.onRestoreDraft,
              onDiscard: form.onDiscardDraft,
            ),
          ),
          const SizedBox(height: QsSpace.lg),
        ],
        QsRise(
          index: 2,
          child: _CreatorSection(
            title: 'بيانات الاختبار',
            subtitle: 'الاسم هو اللي بيظهر للطالب الأول، والوصف اختياري.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: form.titleController,
                  enabled: !form.aiTitleLocked,
                  textInputAction: TextInputAction.next,
                  maxLength: 160,
                  decoration: InputDecoration(
                    labelText: 'اسم الاختبار',
                    hintText: form.aiTitleLocked
                        ? 'هيتولّد بالذكاء الاصطناعي بعد الأسئلة'
                        : null,
                    prefixIcon: Icon(
                      form.aiTitleLocked
                          ? Icons.lock_rounded
                          : Icons.title_rounded,
                    ),
                  ),
                  validator: (value) =>
                      !form.aiTitleLocked && (value ?? '').trim().length < 2
                          ? 'اكتب اسمًا واضحًا للاختبار.'
                          : null,
                ),
                const SizedBox(height: 4),
                TextFormField(
                  controller: form.descriptionController,
                  maxLines: 2,
                  maxLength: 4000,
                  decoration: const InputDecoration(
                    labelText: 'الوصف (اختياري)',
                    prefixIcon: Icon(Icons.notes_rounded),
                  ),
                ),
                if (form.onToggleAiTitle != null) ...[
                  const SizedBox(height: QsSpace.md),
                  const Divider(height: 1),
                  const SizedBox(height: QsSpace.md),
                  QsGhostButton(
                    label: form.titleBusy
                        ? 'بيولّد الاسم...'
                        : form.aiTitleLocked
                            ? 'الاسم مقفول وهيتولّد بعد الأسئلة — اضغط للإلغاء'
                            : 'ولّد الاسم بالذكاء الاصطناعي',
                    icon: form.titleBusy
                        ? null
                        : form.aiTitleLocked
                            ? Icons.lock_rounded
                            : Icons.auto_awesome_rounded,
                    onPressed: form.titleBusy ? null : form.onToggleAiTitle,
                  ),
                  const SizedBox(height: QsSpace.xs),
                  Text(
                    form.aiTitleLocked
                        ? 'حقل الاسم مقفول دلوقتي. أول ما الاستخراج أو التوليد يخلص، الذكاء الاصطناعي هيسمّي الاختبار من أسئلته ويفتح الحقل عشان تعدّله لو حبيت.'
                        : 'اضغطه فيتقفل حقل الاسم، والذكاء الاصطناعي يسمّي الاختبار بعد ما الأسئلة توصل من الاستخراج أو التوليد.',
                    style: QsType.micro(t).copyWith(height: 1.5),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (form.onPickCover != null) ...[
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 3,
            child: _CreatorSection(
              title: 'صورة الغلاف',
              subtitle: 'اختيارية، وبتظهر على بطاقة الاختبار.',
              child: _CoverPickerRow(
                coverUrl: form.coverUrl,
                busy: form.coverBusy,
                note: form.coverNote,
                onPick: form.onPickCover,
                onRemove: form.onRemoveCover,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The source file, named first at the top of the basics step when the
/// questions came from one. Read-only: which file and how it was read,
/// with no door, button or switch — extraction and generation each
/// live on their own screen, reached from the method chooser.
class _SourceFileBanner extends StatelessWidget {
  const _SourceFileBanner({required this.form});

  final QuizCreatorForm form;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final generate = form.fileMode == 'generate';
    final fileName = form.sourceFileName.trim();
    return QsCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QsIconTile(
            icon: generate
                ? Icons.auto_awesome_rounded
                : Icons.fact_check_outlined,
            size: 38,
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fileName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.cardTitle(t),
                ),
                const SizedBox(height: 3),
                Text(
                  form.extracting
                      ? generate
                          ? 'بيتم توليد أسئلة جديدة من شرح الملف دلوقتي.'
                          : 'بيتم استخراج الأسئلة الموجودة في الملف دلوقتي.'
                      : generate
                          ? 'الأسئلة اتولّدت من شرح الملف ده. راجعها وعدّلها قبل النشر.'
                          : 'الأسئلة والإجابات اتستخرجت من الملف ده نفسه. راجعها وعدّلها قبل النشر.',
                  style: QsType.small(t).copyWith(height: 1.55),
                ),
              ],
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          QsPill(
            label: generate ? 'توليد من ملف' : 'استخراج من ملف',
            tone: QsPillTone.brass,
          ),
        ],
      ),
    );
  }
}

/// «بيتقرأ» — the job is on the worker right now.
///
/// It stands under the wizard's head on every step, so a member who walks back
/// into the screen after closing the app sees the reading still going instead
/// of a blank start screen. [onRefresh] asks the worker again about the same
/// job; it never re-uploads the file.
class _RunningJobStrip extends StatelessWidget {
  const _RunningJobStrip({required this.progress, this.onRefresh});

  final double progress;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final percent = (progress.clamp(0.0, 1.0) * 100).round();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.sm,
        QsSpace.page,
        0,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          QsSpace.sm,
          QsSpace.sm,
          QsSpace.xs,
          QsSpace.sm,
        ),
        decoration: BoxDecoration(
          color: t.accent.withValues(alpha: t.isDark ? .14 : .07),
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(
            color: t.accent.withValues(alpha: t.isDark ? .4 : .28),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.hourglass_top_rounded, size: 18, color: t.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'بيتقرأ الملف دلوقتي',
                    style: QsType.small(
                      t,
                    ).copyWith(fontWeight: FontWeight.w900, height: 1.4),
                  ),
                  if (percent > 0)
                    Text(
                      'خلص $percent٪',
                      style: QsType.micro(t).copyWith(height: 1.4),
                    ),
                ],
              ),
            ),
            if (onRefresh != null)
              QsPressable(
                borderRadius: QsRadius.tile,
                onTap: onRefresh,
                semanticLabel: 'حدّث حالة القراءة',
                minHitSize: 40,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(
                    'حدّث',
                    style: QsType.micro(
                      t,
                    ).copyWith(color: t.accent, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Step 2 — الأسئلة: the editable question list, and only that. Every
/// method that fills it (file extraction, file generation, topic,
/// pasted text, voice) has its own screen and lands its questions
/// here; writing by hand happens in the cards below. No source form,
/// door or tab stands on this step.
class _QuestionsStep extends StatelessWidget {
  const _QuestionsStep({required this.form, required this.completeQuestions});

  final QuizCreatorForm form;
  final int completeQuestions;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ListView(
      key: const PageStorageKey('creator-step-questions'),
      padding: EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.md,
        QsSpace.page,
        QsSpace.bottomBarClearanceFor(context),
      ),
      children: [
        // The file's name first when the questions came from one, the
        // same read-only banner the basics step carries.
        if (!form.editing && form.sourceFileName.trim().isNotEmpty) ...[
          QsRise(child: _SourceFileBanner(form: form)),
          const SizedBox(height: QsSpace.lg),
        ],
        const QsRise(
          index: 1,
          child: QsSectionHeader(
            title: 'مراجعة الأسئلة وتعديلها',
            subtitle:
                'دي الأسئلة اللي هتتنشر. عدّل أي سؤال أو اكتب أسئلة جديدة بنفسك تحت، ولو عايز الأسئلة تيجي بطريقة تانية ارجع لطرق الإنشاء من السهم اللي فوق.',
          ),
        ),
        if (form.extracting) ...[
          const SizedBox(height: QsSpace.md),
          QsRise(
            index: 2,
            child: QsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  QsProgressBar(
                    value: (form.uploadProgress.clamp(0.0, 1.0) * 100).round(),
                    total: 100,
                    remainingLabel: form.uploadProgress >= 1
                        ? form.fileMode == 'generate'
                            ? 'بيتولّد من شرح الملف دلوقتي'
                            : 'بيتستخرج من الملف دلوقتي'
                        : 'بيترفع الملف',
                  ),
                  if (form.extractionNote != null) ...[
                    const SizedBox(height: QsSpace.sm),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        form.extractionNote!,
                        style: QsType.small(t).copyWith(height: 1.6),
                      ),
                    ),
                  ],
                  const SizedBox(height: QsSpace.md),
                  const _ExtractionSkeleton(),
                ],
              ),
            ),
          ),
        ],
        if (!form.extracting && form.extractionNote != null) ...[
          const SizedBox(height: QsSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                form.extracting
                    ? Icons.hourglass_top_rounded
                    : Icons.fact_check_outlined,
                size: 17,
                color: t.accent,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  form.extractionNote!,
                  style: QsType.small(t).copyWith(height: 1.6),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: QsSpace.xl),
        QsRise(
          index: 3,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('قائمة الأسئلة', style: QsType.section(t)),
                    const SizedBox(height: 3),
                    Text(
                      completeQuestions == form.questions.length
                          ? 'كل الأسئلة مكتملة وجاهزة للمراجعة.'
                          : 'اكتمل $completeQuestions من ${form.questions.length} سؤال — سؤال الاختيار محتاج نص وأول اختيارين، والمقالي محتاج نصه بس.',
                      style: QsType.small(t).copyWith(height: 1.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: QsPill(
                  label: qsIsolate('${form.questions.length}/200'),
                  tone: QsPillTone.neutral,
                ),
              ),
            ],
          ),
        ),
        if (form.aiNote != null) ...[
          const SizedBox(height: QsSpace.md),
          Container(
            padding: const EdgeInsets.all(QsSpace.sm),
            decoration: BoxDecoration(
              color: t.accent.withValues(alpha: t.isDark ? .14 : .08),
              borderRadius: BorderRadius.circular(QsRadius.tile),
              border: Border.all(
                color: t.accent.withValues(alpha: t.isDark ? .4 : .3),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.auto_awesome_rounded, size: 17, color: t.accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    form.aiNote!,
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: QsSpace.md),
        for (var index = 0; index < form.questions.length; index++)
          QsRise(
            index: 4 + index.clamp(0, 4),
            child: Padding(
              padding: const EdgeInsets.only(bottom: QsSpace.md),
              child: _QuestionCard(
                // The card's own state follows its question through a
                // reorder or a neighbour's deletion, not its slot.
                key: ObjectKey(form.questions[index]),
                index: index,
                state: form.questions[index],
                canRemove: form.questions.length > 1,
                onRemove: () => form.onRemoveQuestion(index),
                onDuplicate: form.onDuplicateQuestion == null
                    ? null
                    : () => form.onDuplicateQuestion!(index),
                onMove: form.onMoveQuestion == null
                    ? null
                    : (delta) => form.onMoveQuestion!(index, delta),
                isFirst: index == 0,
                isLast: index == form.questions.length - 1,
                onChanged: form.onStructuralChanged ?? form.onFormChanged,
              ),
            ),
          ),
        QsRise(
          index: 9,
          child: Row(
            children: [
              Expanded(
                child: QsGhostButton(
                  label: 'إضافة سؤال اختيار',
                  icon: Icons.add_rounded,
                  onPressed:
                      form.questions.length >= 200 ? null : form.onAddQuestion,
                ),
              ),
              if (form.onAddEssayQuestion != null) ...[
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsGhostButton(
                    label: 'إضافة سؤال مقالي',
                    icon: Icons.edit_note_rounded,
                    onPressed: form.questions.length >= 200
                        ? null
                        : form.onAddEssayQuestion,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (form.questions.length >= 200) ...[
          const SizedBox(height: QsSpace.sm),
          Text(
            'وصلت لحد 200 سؤال، وهو الحد الأقصى للاختبار الواحد. احذف سؤال عشان تضيف غيره.',
            style: QsType.micro(t).copyWith(height: 1.55),
          ),
        ],
      ],
    );
  }
}

/// Step 3 — الإعدادات: category, the time limit, and how essay answers
/// get graded. Defaults are already right for most quizzes.
class _SettingsStep extends StatelessWidget {
  const _SettingsStep({required this.form});

  final QuizCreatorForm form;

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const PageStorageKey('creator-step-settings'),
      padding: EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.md,
        QsSpace.page,
        QsSpace.bottomBarClearanceFor(context),
      ),
      children: [
        QsRise(
          child: _CreatorSection(
            title: 'التصنيف والوقت',
            subtitle: 'التصنيف بيظهر على بطاقة الاختبار، والوقت اختياري.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: form.categoryController,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'التصنيف',
                    prefixIcon: Icon(Icons.category_outlined),
                  ),
                ),
                if (form.timeLimitController != null) ...[
                  const SizedBox(height: 4),
                  TextFormField(
                    controller: form.timeLimitController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [creatorDigitsFormatter],
                    maxLength: 4,
                    decoration: const InputDecoration(
                      labelText: 'الحد الزمني بالدقائق (0 أو فاضي يعني مفتوح)',
                      counterText: '',
                      prefixIcon: Icon(Icons.timer_outlined),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (form.onEssayGradingModeChanged != null) ...[
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 1,
            child: _CreatorSection(
              title: 'تصحيح الأسئلة المقالية',
              subtitle: 'مين بيصحح إجابات المقالي لما الطالب يسلّم؟',
              child: Row(
                children: [
                  Expanded(
                    child: _ModeChip(
                      label: 'يدوي من المنشئ',
                      selected: form.essayGradingMode != 'ai',
                      onTap: () => form.onEssayGradingModeChanged!('manual'),
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: _ModeChip(
                      label: 'فوري بالذكاء الاصطناعي',
                      selected: form.essayGradingMode == 'ai',
                      onTap: () => form.onEssayGradingModeChanged!('ai'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Step 4 — المراجعة والنشر: the whole quiz on one sheet, a checklist
/// that jumps back to the step owning anything missing, then publish.
class _ReviewStep extends StatelessWidget {
  const _ReviewStep({
    required this.form,
    required this.completeQuestions,
    required this.onJumpToStep,
  });

  final QuizCreatorForm form;
  final int completeQuestions;
  final ValueChanged<int> onJumpToStep;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final title = form.titleController.text.trim();
    final description = form.descriptionController.text.trim();
    final category = form.categoryController.text.trim();
    final timeLimit = form.timeLimitController == null
        ? null
        : creatorParseTimeLimit(form.timeLimitController!.text);
    final timeLabel = form.timeLimitController == null
        ? null
        : timeLimit == null
            ? 'راجع الحد الزمني في الإعدادات'
            : timeLimit == 0
                ? 'مفتوح من غير حد زمني'
                : '$timeLimit دقيقة';
    final allComplete =
        form.questions.isNotEmpty && completeQuestions == form.questions.length;
    return ListView(
      key: const PageStorageKey('creator-step-review'),
      padding: EdgeInsets.fromLTRB(
        QsSpace.page,
        QsSpace.md,
        QsSpace.page,
        QsSpace.bottomBarClearanceFor(context),
      ),
      children: [
        QsRise(
          child: _CreatorSection(
            title: 'ملخص الاختبار',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (form.coverUrl.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(QsRadius.tile),
                    child: Image.network(
                      form.coverUrl,
                      height: 120,
                      cacheWidth: (MediaQuery.sizeOf(context).width *
                              MediaQuery.devicePixelRatioOf(context))
                          .ceil(),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        height: 120,
                        color: t.paperDeep,
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: t.inkSoft,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: QsSpace.md),
                ],
                Text(
                  title.isEmpty ? 'اختبار من غير اسم' : title,
                  style: QsType.section(t).copyWith(fontSize: 18),
                ),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                ],
                const SizedBox(height: QsSpace.md),
                const Divider(height: 1),
                _ReviewRow(
                  label: 'التصنيف',
                  value: creatorReviewCategoryLabel(category),
                ),
                const Divider(height: 1),
                _ReviewRow(
                  label: 'الأسئلة',
                  value:
                      '$completeQuestions مكتمل من ${form.questions.length} سؤال',
                ),
                if (timeLabel != null) ...[
                  const Divider(height: 1),
                  _ReviewRow(label: 'الحد الزمني', value: timeLabel),
                ],
                if (form.onEssayGradingModeChanged != null) ...[
                  const Divider(height: 1),
                  _ReviewRow(
                    label: 'تصحيح المقالي',
                    value: form.essayGradingMode == 'ai'
                        ? 'فوري بالذكاء الاصطناعي'
                        : 'يدوي من المنشئ',
                  ),
                ],
                const Divider(height: 1),
                _ReviewRow(
                  label: 'الغلاف',
                  value: form.coverUrl.isEmpty ? 'من غير غلاف' : 'جاهز',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: QsSpace.lg),
        QsRise(
          index: 1,
          child: _CreatorSection(
            title: 'قبل النشر',
            subtitle: 'اضغط أي سطر ناقص وهيوديك للخطوة بتاعته.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ChecklistRow(
                  done: title.length >= 2 && title.length <= 160,
                  label: title.length > 160
                      ? 'اسم الاختبار أطول من 160 حرف'
                      : title.length >= 2
                          ? 'اسم الاختبار جاهز'
                          : 'لسه محتاج اسم واضح للاختبار',
                  onTap: () => onJumpToStep(0),
                ),
                _ChecklistRow(
                  done: allComplete,
                  label: allComplete
                      ? 'كل الأسئلة مكتملة'
                      : 'لسه فيه ${form.questions.length - completeQuestions} سؤال ناقص',
                  onTap: () => onJumpToStep(1),
                ),
                _ChecklistRow(
                  done: timeLabel == null || !timeLabel.startsWith('راجع'),
                  label: timeLabel == null || !timeLabel.startsWith('راجع')
                      ? 'الإعدادات جاهزة'
                      : 'الحد الزمني محتاج مراجعة',
                  onTap: () => onJumpToStep(2),
                ),
              ],
            ),
          ),
        ),
        if (form.onToggleAiTitle != null) ...[
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'تحسين أخير',
                  style: QsType.small(
                    t,
                  ).copyWith(fontWeight: FontWeight.w800, color: t.ink),
                ),
                const SizedBox(height: QsSpace.sm),
                QsGhostButton(
                  label: form.titleBusy
                      ? 'بيولّد الاسم...'
                      : form.aiTitleLocked
                          ? 'الاسم مقفول وهيتولّد بعد الأسئلة — اضغط للإلغاء'
                          : 'ولّد الاسم بالذكاء الاصطناعي',
                  icon: form.titleBusy
                      ? null
                      : form.aiTitleLocked
                          ? Icons.lock_rounded
                          : Icons.auto_awesome_rounded,
                  onPressed: form.titleBusy ? null : form.onToggleAiTitle,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: QsType.small(t).copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: QsSpace.sm),
          Expanded(child: Text(value, style: QsType.small(t))),
        ],
      ),
    );
  }
}

class _ChecklistRow extends StatelessWidget {
  const _ChecklistRow({
    required this.done,
    required this.label,
    required this.onTap,
  });

  final bool done;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          children: [
            Icon(
              done ? Icons.check_circle_rounded : Icons.error_outline_rounded,
              size: 20,
              color: done ? t.accent : t.brick,
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(
                label,
                style: QsType.small(t).copyWith(
                  fontWeight: FontWeight.w800,
                  color: done ? t.ink : t.brick,
                ),
              ),
            ),
            Icon(Icons.chevron_left_rounded, size: 18, color: t.inkSoft),
          ],
        ),
      ),
    );
  }
}

/// A step blocker or a save/extraction refusal, pinned above the nav bar
/// so it is seen on whichever step the maker is standing on.
class _CreatorErrorBox extends StatelessWidget {
  const _CreatorErrorBox({required this.stepError, required this.error});

  final String? stepError;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.brick.withValues(alpha: t.isDark ? .16 : .10),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brick.withValues(alpha: .45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 19, color: t.brick),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (stepError != null)
                  Text(
                    stepError!,
                    style: QsType.small(t).copyWith(
                      color: t.brick,
                      fontWeight: FontWeight.w800,
                      height: 1.6,
                    ),
                  ),
                if (error != null) ...[
                  if (stepError != null) const SizedBox(height: 4),
                  Text(
                    error!,
                    style: QsType.small(t).copyWith(
                      color: t.brick,
                      fontWeight: FontWeight.w800,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'شغلك زي ما هو ما ضاعش. راجع اللي فوق وجرّب تاني، أو اكتب الأسئلة يدويًا في خطوة الأسئلة.',
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shape-matched skeleton while extraction runs: question-card silhouettes
/// on paper, swept by the shared shimmer (static under reduced motion).
class _ExtractionSkeleton extends StatelessWidget {
  const _ExtractionSkeleton();

  @override
  Widget build(BuildContext context) {
    return QsShimmer(
      delay: Duration.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < 2; i++) ...[
            if (i > 0) const SizedBox(height: QsSpace.sm),
            const QsSkeleton(height: 18, width: 180, radius: 8),
            const SizedBox(height: 8),
            const QsSkeleton(height: 44, radius: QsRadius.tile),
            const SizedBox(height: 8),
            const Row(
              children: [
                Expanded(child: QsSkeleton(height: 36, radius: QsRadius.tile)),
                SizedBox(width: QsSpace.sm),
                Expanded(child: QsSkeleton(height: 36, radius: QsRadius.tile)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _QuestionCard extends StatefulWidget {
  const _QuestionCard({
    super.key,
    required this.index,
    required this.state,
    required this.canRemove,
    required this.onRemove,
    this.onDuplicate,
    this.onMove,
    this.isFirst = false,
    this.isLast = false,
    this.onChanged,
  });

  final int index;
  final QuizQuestionDraft state;
  final bool canRemove;
  final VoidCallback onRemove;
  final VoidCallback? onDuplicate;
  final ValueChanged<int>? onMove;
  final bool isFirst;
  final bool isLast;

  /// Fired when something no text controller carries changes — the
  /// marked answer, the question type, the deleted figure — so the
  /// autosave keeps them instead of restoring the old key on reopen.
  final VoidCallback? onChanged;

  @override
  State<_QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<_QuestionCard> {
  static const _letters = ['أ', 'ب', 'ج', 'د', 'هـ', 'و', 'ز', 'ح'];

  bool _wasComplete = false;
  final Set<TextEditingController> _listened = <TextEditingController>{};

  List<TextEditingController> get _controllers => [
        widget.state.question,
        widget.state.modelAnswer,
        widget.state.explanation,
        ...widget.state.options,
      ];

  void _syncListeners() {
    final wanted = _controllers.toSet();
    for (final controller in _listened.difference(wanted)) {
      controller.removeListener(_onDraftChanged);
    }
    for (final controller in wanted.difference(_listened)) {
      controller.addListener(_onDraftChanged);
    }
    _listened
      ..clear()
      ..addAll(wanted);
  }

  void _onDraftChanged() {
    // Only the مكتمل/ناقص pill is live: rebuild this card alone when
    // completeness flips, never the whole wizard per keystroke.
    final complete = widget.state.isComplete;
    if (mounted && complete != _wasComplete) {
      _wasComplete = complete;
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _wasComplete = widget.state.isComplete;
    _syncListeners();
  }

  @override
  void didUpdateWidget(covariant _QuestionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      _wasComplete = widget.state.isComplete;
    }
    _syncListeners();
  }

  @override
  void dispose() {
    for (final c in _listened) {
      c.removeListener(_onDraftChanged);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final state = widget.state;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              QsPill(
                label: qsIsolate('${widget.index + 1}'),
                tone: QsPillTone.brass,
                filled: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'السؤال ${widget.index + 1}',
                  style: QsType.cardTitle(t).copyWith(fontSize: 15),
                ),
              ),
              QsPill(
                label: state.isComplete ? 'مكتمل' : 'ناقص',
                icon: state.isComplete
                    ? Icons.check_rounded
                    : Icons.edit_outlined,
                tone: state.isComplete ? QsPillTone.brass : QsPillTone.neutral,
              ),
              if (widget.canRemove) const SizedBox(width: QsSpace.sm),
              if (widget.canRemove)
                QsPressable(
                  borderRadius: QsRadius.tile,
                  onTap: widget.onRemove,
                  semanticLabel: 'حذف السؤال ${widget.index + 1}',
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: t.paperDeep,
                      borderRadius: BorderRadius.circular(QsRadius.tile),
                      border: Border.all(color: t.lineStrong),
                    ),
                    child: Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: t.brick,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          TextField(
            controller: state.question,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'نص السؤال',
              prefixIcon: Icon(Icons.help_outline_rounded),
            ),
          ),
          if (state.imageUrl.trim().isNotEmpty) ...[
            const SizedBox(height: QsSpace.md),
            ClipRRect(
              borderRadius: BorderRadius.circular(QsRadius.tile),
              child: Image.network(
                state.imageUrl.trim(),
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) =>
                    const SizedBox.shrink(),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                onPressed: () {
                  setState(() => state.imageUrl = '');
                  widget.onChanged?.call();
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: const Text('حذف صورة السؤال'),
              ),
            ),
          ],
          if (state.imageUrlDropped && state.imageUrl.trim().isEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              'السؤال ده جت معاه صورة رابطها مش صالح، فما اتحطتش. لو السؤال محتاج الصورة، راجع مصدره قبل النشر.',
              style: QsType.micro(t).copyWith(height: 1.55),
            ),
          ],
          const SizedBox(height: QsSpace.md),
          Text(
            'نوع السؤال',
            style: QsType.micro(
              t,
            ).copyWith(fontWeight: FontWeight.w800, color: t.inkSoft),
          ),
          const SizedBox(height: QsSpace.xs),
          Row(
            children: [
              for (final (value, label) in const [
                ('mcq', 'اختيار من متعدد'),
                ('tf', 'صح / خطأ'),
                ('essay', 'مقالي'),
              ]) ...[
                if (value != 'mcq') const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: _ModeChip(
                    label: label,
                    selected: state.type == value,
                    onTap: () => setState(() {
                      state.setType(value);
                      _syncListeners();
                      _wasComplete = state.isComplete;
                      widget.onChanged?.call();
                    }),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: QsSpace.md),
          if (state.isEssay) ...[
            TextField(
              controller: state.modelAnswer,
              maxLines: 4,
              maxLength: 4000,
              decoration: const InputDecoration(
                labelText: 'الإجابة النموذجية (اختيارية)',
                prefixIcon: Icon(Icons.fact_check_outlined),
              ),
            ),
            Text(
              'الطالب بيكتب إجابته، ودي المرجع اللي التصحيح بيقارن بيه. مش بتظهر للطالب قبل ما يسلّم.',
              style: QsType.micro(t),
            ),
          ] else ...[
            Row(
              children: [
                Text(
                  'الاختيارات',
                  style: QsType.micro(
                    t,
                  ).copyWith(fontWeight: FontWeight.w800, color: t.inkSoft),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: Text(
                    'اضغط حرف الإجابة الصحيحة',
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t),
                  ),
                ),
              ],
            ),
            const SizedBox(height: QsSpace.sm),
            for (var index = 0; index < state.visibleOptionCount; index++)
              Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.sm),
                child: Row(
                  children: [
                    QsPressable(
                      borderRadius: 999,
                      onTap: () {
                        setState(() {
                          state.correctIndex = index;
                          state.keyNeedsReview = false;
                          _wasComplete = state.isComplete;
                        });
                        widget.onChanged?.call();
                      },
                      semanticLabel: 'الاختيار ${index + 1} هو الإجابة الصحيحة',
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: AnimatedContainer(
                            duration: QsMotion.press,
                            curve: QsMotion.easeEnter,
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: state.correctIndex == index
                                  ? t.primaryFill
                                  : t.paperDeep,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: state.correctIndex == index
                                    ? t.brass
                                    : t.lineStrong,
                                width: state.correctIndex == index ? 1.6 : 1,
                              ),
                              boxShadow: state.correctIndex == index
                                  ? t.hardShadow(dx: 2, dy: 2)
                                  : null,
                            ),
                            child: Text(
                              index < _letters.length
                                  ? _letters[index]
                                  : '${index + 1}',
                              style: QsType.micro(t).copyWith(
                                color: state.correctIndex == index
                                    ? t.onPrimary
                                    : t.inkSoft,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: TextField(
                        controller: state.options[index],
                        // صح/خطأ are the question's pair, not free
                        // text: editing them broke the pair every
                        // other screen reads. The letter still marks
                        // which one is correct.
                        readOnly: state.type == 'tf',
                        decoration: InputDecoration(
                          labelText: 'الاختيار ${index + 1}',
                        ),
                      ),
                    ),
                    if (state.type == 'mcq' && state.options.length > 2)
                      QsPressable(
                        borderRadius: QsRadius.tile,
                        onTap: () {
                          setState(() {
                            state.removeOptionAt(index);
                            _syncListeners();
                            _wasComplete = state.isComplete;
                          });
                          widget.onChanged?.call();
                        },
                        semanticLabel: 'حذف الاختيار ${index + 1}',
                        child: SizedBox(
                          width: 40,
                          height: 44,
                          child: Icon(
                            Icons.remove_circle_outline_rounded,
                            size: 18,
                            color: t.brick,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (state.type == 'mcq' && state.options.length < 8) ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() {
                      state.addOption();
                      _syncListeners();
                      _wasComplete = state.isComplete;
                    });
                    widget.onChanged?.call();
                  },
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('إضافة اختيار'),
                ),
              ),
            ],
            if (state.keyNeedsReview) ...[
              const SizedBox(height: QsSpace.xs),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 16,
                    color: t.brick,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'الإجابة الصح للسؤال ده محتاجة مراجعة: اضغط حرف الاختيار الصحيح.',
                      style: QsType.micro(t).copyWith(height: 1.55),
                    ),
                  ),
                ],
              ),
            ],
            if (state.droppedOptionCount > 0) ...[
              const SizedBox(height: QsSpace.xs),
              Text(
                'السؤال ده كان فيه ${state.droppedOptionCount} اختيار زيادة عن اللي الشاشة بتعرضه، وما اتحطش.',
                style: QsType.micro(t).copyWith(height: 1.55),
              ),
            ],
            if (state.type != 'tf' && state.options.length >= 8) ...[
              const SizedBox(height: QsSpace.xs),
              Text(
                'الحد الأقصى 8 اختيارات للسؤال الواحد.',
                style: QsType.micro(t).copyWith(height: 1.55),
              ),
            ],
          ],
          const SizedBox(height: QsSpace.md),
          // The explanation publishes with the question and shows to
          // the student after answering. It used to ride along
          // invisibly from extraction/generation — landed, stored,
          // and impossible to read, fix or remove here.
          TextField(
            controller: state.explanation,
            maxLines: 2,
            maxLength: 4000,
            decoration: const InputDecoration(
              labelText: 'شرح الإجابة (اختياري)',
              helperText: 'بيظهر للطالب بعد ما يجاوب.',
              prefixIcon: Icon(Icons.lightbulb_outline_rounded),
            ),
          ),
          if (widget.onDuplicate != null || widget.onMove != null) ...[
            const SizedBox(height: QsSpace.xs),
            Wrap(
              spacing: QsSpace.sm,
              children: [
                if (widget.onDuplicate != null)
                  TextButton.icon(
                    onPressed: widget.onDuplicate,
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('نسخ السؤال'),
                  ),
                if (widget.onMove != null && !widget.isFirst)
                  TextButton.icon(
                    onPressed: () => widget.onMove!(-1),
                    icon: const Icon(Icons.arrow_upward_rounded, size: 16),
                    label: const Text('نقل لفوق'),
                  ),
                if (widget.onMove != null && !widget.isLast)
                  TextButton.icon(
                    onPressed: () => widget.onMove!(1),
                    icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                    label: const Text('نقل لتحت'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A selectable mode chip on the paper sheet (essay grading, question type).
class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: QsMotion.press,
        curve: QsMotion.easeEnter,
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? t.primaryFill : t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: selected ? t.brass : t.lineStrong),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: QsType.micro(t).copyWith(
            color: selected ? t.onPrimary : t.inkSoft,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

/// The autosaved draft, offered back instead of silently restored.
class _DraftRestoreCard extends StatelessWidget {
  const _DraftRestoreCard({
    required this.draft,
    required this.onRestore,
    required this.onDiscard,
  });

  final CreatorDraft draft;
  final VoidCallback? onRestore;
  final Future<void> Function()? onDiscard;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final title =
        draft.title.trim().isEmpty ? 'مسودة من غير اسم' : draft.title.trim();
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const QsIconTile(icon: Icons.history_rounded, size: 38),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'فيه مسودة محفوظة على الجهاز',
                      style: QsType.cardTitle(t).copyWith(fontSize: 15),
                    ),
                    Text(
                      '«$title» — ${draft.questions.length} سؤال. تكمل من مكان ما وقفت؟',
                      style: QsType.small(t).copyWith(height: 1.6),
                    ),
                    if (draft.truncationNotice != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        draft.truncationNotice!,
                        style: QsType.micro(t).copyWith(height: 1.55),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.md),
          Row(
            children: [
              Expanded(
                child: QsPrimaryButton(
                  label: 'استعدها',
                  icon: Icons.restore_rounded,
                  onPressed: onRestore,
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'ابدأ من جديد',
                  icon: Icons.delete_outline_rounded,
                  onPressed: onDiscard == null ? null : () => onDiscard!(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The quiz cover row: preview, pick/change, remove, honest fail-soft note.
class _CoverPickerRow extends StatelessWidget {
  const _CoverPickerRow({
    required this.coverUrl,
    required this.busy,
    required this.note,
    required this.onPick,
    required this.onRemove,
  });

  final String coverUrl;
  final bool busy;
  final String? note;
  final Future<void> Function()? onPick;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(QsRadius.tile),
              child: Container(
                width: 72,
                height: 48,
                color: t.paperDeep,
                child: coverUrl.isEmpty
                    ? Icon(Icons.image_outlined, color: t.inkSoft)
                    : Image.network(
                        coverUrl,
                        // The thumb is 72dp wide; decode for that, not
                        // for the uploaded cover's full size.
                        cacheWidth:
                            (72 * MediaQuery.devicePixelRatioOf(context))
                                .ceil(),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            Icon(Icons.broken_image_outlined, color: t.inkSoft),
                      ),
              ),
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(
                coverUrl.isEmpty
                    ? 'لسه مفيش غلاف — البطاقة هتظهر من غير صورة.'
                    : 'الغلاف جاهز وهيظهر على البطاقة.',
                style: QsType.small(t).copyWith(height: 1.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        Row(
          children: [
            Expanded(
              child: QsGhostButton(
                label: busy
                    ? 'بيترفع الغلاف...'
                    : coverUrl.isEmpty
                        ? 'اختر صورة غلاف'
                        : 'غيّر الغلاف',
                icon: busy ? null : Icons.image_rounded,
                onPressed: busy || onPick == null ? null : () => onPick!(),
              ),
            ),
            if (coverUrl.isNotEmpty && onRemove != null) ...[
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: QsGhostButton(
                  label: 'شيل الغلاف',
                  icon: Icons.delete_outline_rounded,
                  onPressed: busy ? null : onRemove,
                ),
              ),
            ],
          ],
        ),
        if (note != null) ...[
          const SizedBox(height: QsSpace.sm),
          Text(note!, style: QsType.micro(t).copyWith(height: 1.6)),
        ],
      ],
    );
  }
}
