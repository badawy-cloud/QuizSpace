import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';
import 'admin_widgets.dart';

/// The longest quiz time the editor accepts, in minutes. The value is
/// minutes everywhere in the app (the solve screen multiplies by 60);
/// the old label said seconds, so typing 300 for «five minutes» saved a
/// five-hour quiz. Ten hours is generous for any quiz and catches the
/// seconds-typing mistake at the door.
const int _maxTimeMinutes = 600;

/// How many keyless questions one page of the problems list shows.
const int _problemsPageSize = 8;

/// One question while the admin edits it.
class _AdminQuestion {
  _AdminQuestion({
    required this.id,
    required this.type,
    required String text,
    required List<String> options,
    required this.correctIndex,
    required this.hasKey,
    this.preserved = const <String, dynamic>{},
  })  : textController = TextEditingController(text: text),
        optionControllers = options
            .map((option) => TextEditingController(text: option))
            .toList(growable: false);

  final String id;
  final String type;
  final TextEditingController textController;
  final List<TextEditingController> optionControllers;
  final bool hasKey;
  int correctIndex;

  /// Every other field the audit carried for this question (explanation,
  /// image, points, an essay's model answer, …). The server replaces the
  /// questions array wholesale on save, so anything not sent back is
  /// wiped; what arrived rides back untouched under the edited fields.
  final Map<String, dynamic> preserved;

  bool get isEssay => type == 'essay';
  bool get isTf => type == 'tf';

  /// A question with no usable key is the one case a human must settle.
  /// An out-of-range index is no key at all, however the server labelled
  /// it: it names no option, so it must not read as «المفتاح محفوظ».
  bool get needsFix =>
      !isEssay &&
      (correctIndex < 0 || correctIndex >= optionControllers.length);

  /// The question's editable state as one string, for the dirty check.
  String get fingerprint => [
        textController.text,
        for (final controller in optionControllers) controller.text,
        '$correctIndex',
      ].join('\u0001');

  Map<String, dynamic> toMap() {
    // An essay carries no options and sends none; its option
    // controllers are empty by construction.
    final options = optionControllers
        .map((controller) => controller.text.trim())
        .toList(growable: false);
    final text = textController.text.trim();
    return {
      ...preserved,
      'id': id,
      'type': type,
      'text': text,
      // Readers take text ?? question; both move together so a preserved
      // stale 'question' never shadows the edit.
      'question': text,
      'options': options,
      if (!isEssay && correctIndex >= 0 && correctIndex < options.length) ...{
        'correctIndex': correctIndex,
        'correctAnswer': options[correctIndex],
      },
    };
  }

  void dispose() {
    textController.dispose();
    for (final controller in optionControllers) {
      controller.dispose();
    }
  }
}

/// Super-admin quiz editor.
///
/// Editing goes through the server function, and the answer keys stay on the
/// server: this screen only learns whether a key resolved. A question the
/// resolver could not key is shown as a problem with a right-answer picker, so
/// the fix is a human decision rather than a guessed key. Delete goes
/// through the same audited admin path the website uses; the server
/// re-checks the admin flag either way.
class AdminQuizEditorScreen extends StatefulWidget {
  const AdminQuizEditorScreen(
      {super.key, required this.repository, this.initialQuizId});

  final QuizSpaceRepository repository;

  /// A quiz the caller already chose (for example a keyless question tapped on
  /// the admin overview), opened as soon as the screen mounts.
  final String? initialQuizId;

  @override
  State<AdminQuizEditorScreen> createState() => _AdminQuizEditorScreenState();
}

class _AdminQuizEditorScreenState extends State<AdminQuizEditorScreen> {
  final _searchController = TextEditingController();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _categoryController = TextEditingController();
  final _timeLimitController = TextEditingController(text: '0');
  final _deleteButtonKey = GlobalKey();

  List<Map<String, dynamic>> _problems = const [];
  List<QuizModel> _results = const [];
  List<_AdminQuestion> _questions = const [];
  String? _openQuizId;

  /// The editable state as last read from (or saved to) the server.
  /// Anything different on screen is unsaved work the guard protects.
  String _savedFingerprint = '';

  /// Questions the audit sent that could not be read into the editor
  /// (a non-map entry, or a questions payload that is not a list).
  /// Saving replaces questions wholesale, so saving past them would
  /// delete them silently; the save is blocked while this is set.
  int _unreadableQuestions = 0;

  /// Latest-wins counters for the three reads. Two opens (or searches,
  /// or problem reloads) racing used to apply in *arrival* order: a
  /// slow first answer overwrote the quiz the admin had just opened,
  /// and save/delete then acted on the stale one under its title.
  int _openGeneration = 0;
  int _searchGeneration = 0;
  int _problemsGeneration = 0;

  /// One confirm sheet at a time: a double tap on delete (or repeated
  /// back presses) stacked sheets, and confirming the second one
  /// re-ran the action after the first had already finished.
  bool _confirmingDelete = false;
  bool _confirmingDiscard = false;

  bool _loadingProblems = true;
  bool _searching = false;
  bool _searched = false;
  bool _opening = false;
  bool _saving = false;
  bool _deleting = false;
  bool _justSaved = false;
  int _visibleProblems = _problemsPageSize;
  String? _error;
  String? _notice;
  String? _timeError;

  bool get _dirty => _openQuizId != null && _fingerprint() != _savedFingerprint;

  String _fingerprint() => [
        _titleController.text,
        _descriptionController.text,
        _categoryController.text,
        _timeLimitController.text,
        for (final question in _questions) question.fingerprint,
      ].join('\u0002');

  @override
  void initState() {
    super.initState();
    for (final controller in [
      _titleController,
      _descriptionController,
      _categoryController,
      _timeLimitController,
    ]) {
      controller.addListener(_onEdited);
    }
    _loadProblems();
    final initialQuizId = widget.initialQuizId?.trim() ?? '';
    if (initialQuizId.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(initialQuizId);
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _titleController.dispose();
    _descriptionController.dispose();
    _categoryController.dispose();
    _timeLimitController.dispose();
    for (final question in _questions) {
      question.dispose();
    }
    super.dispose();
  }

  /// Any keystroke can make the form dirty (or clean again), so the
  /// guard and the save stamp follow the fingerprint, not a flag that
  /// only ever turns on.
  void _onEdited() {
    if (!mounted) return;
    setState(() {
      if (_dirty) _justSaved = false;
    });
  }

  Future<void> _loadProblems() async {
    final generation = ++_problemsGeneration;
    setState(() => _loadingProblems = true);
    try {
      final problems = await widget.repository.loadAdminQuizKeyProblems();
      if (mounted && generation == _problemsGeneration) {
        setState(() {
          _problems = problems;
          if (_visibleProblems > problems.length) {
            _visibleProblems = _problemsPageSize;
          }
        });
      }
    } catch (error) {
      if (mounted && generation == _problemsGeneration) {
        setState(() => _error = error is MobileSessionException
            ? error.message
            : 'تعذر تحميل الأسئلة الناقصة. اضغط تحديث للمحاولة تاني.');
      }
    } finally {
      if (mounted && generation == _problemsGeneration) {
        setState(() => _loadingProblems = false);
      }
    }
  }

  Future<void> _search() async {
    final generation = ++_searchGeneration;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final quizzes = await widget.repository
          .loadPublicQuizzes(search: _searchController.text.trim(), limit: 20);
      if (mounted && generation == _searchGeneration) {
        setState(() {
          _results = quizzes;
          _searched = true;
        });
      }
    } catch (error) {
      if (mounted && generation == _searchGeneration) {
        setState(() => _error = error is MobileSessionException
            ? error.message
            : 'تعذر البحث في الاختبارات. جرّب تاني.');
      }
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searching = false);
      }
    }
  }

  /// Opening another quiz throws the current edits away, so it goes
  /// through the same guard as leaving the screen.
  Future<void> _openGuarded(String quizId) async {
    // A problem row without a quiz id has nothing to open; asking the
    // server for quiz «» only produced a confusing read error.
    if (quizId.trim().isEmpty) return;
    if (quizId == _openQuizId) return;
    // A save or delete in flight owns the open quiz until it lands;
    // opening another one under it would let its re-read yank the screen
    // back (or delete the wrong quiz's edits).
    if (_saving || _deleting) return;
    if (_dirty && !await _confirmDiscard()) return;
    if (mounted && !_saving && !_deleting) await _open(quizId);
  }

  /// Reads a quiz into the editor. With [expectedFingerprint] (the save
  /// re-read), the server's copy is only applied if the screen still shows
  /// exactly what was sent: edits typed while the save was in flight are
  /// newer than the re-read and must not be overwritten by it. Returns
  /// whether the read was applied.
  Future<bool> _open(String quizId, {String? expectedFingerprint}) async {
    final generation = ++_openGeneration;
    // Declared outside the try so a parse failure halfway (a question
    // map with non-string keys, say) disposes the controllers already
    // built instead of leaking them.
    final next = <_AdminQuestion>[];
    var applied = false;
    setState(() {
      _opening = true;
      _error = null;
      _notice = null;
      _timeError = null;
      _justSaved = false;
    });
    try {
      final audit = await widget.repository.loadAdminQuizAudit(quizId);
      final rawQuestions = audit['questions'];
      // Entries that cannot be read are counted, not silently skipped:
      // a save replaces questions wholesale, so dropping one here and
      // saving would delete it from the server without a word.
      var unreadable = 0;
      if (rawQuestions is List) {
        for (final raw in rawQuestions) {
          if (raw is! Map) {
            unreadable += 1;
            continue;
          }
          final map = Map<String, dynamic>.from(raw);
          final type = _scalarText(map['type']).trim().toLowerCase();
          // Scalar options only: a null entry used to become the
          // literal option «null» and a nested map «{...}», ready to
          // be saved as if the admin had typed them. They read as
          // blank now, and validation blocks saving a blank.
          final storedOptions = map['options'] is List
              ? (map['options'] as List)
                  .map(_scalarText)
                  .toList(growable: false)
              : const <String>[];
          // No fabricated options, and the editor normalises by type:
          // an essay carries none (stored ones are corrupt data, not
          // choices to preserve), a true/false is exactly two — padded
          // when short, cut when a corrupt row stored more — and an
          // MCQ with none stored gets the minimum two blank fields to
          // fill (validation blocks saving them blank) instead of four
          // invented ones.
          final options = switch (type) {
            'essay' => const <String>[],
            'tf' => [
                storedOptions.isNotEmpty ? storedOptions[0] : 'صح',
                storedOptions.length > 1 ? storedOptions[1] : 'خطأ',
              ],
            _ => storedOptions.isEmpty ? const ['', ''] : storedOptions,
          };
          final rawIndex = _parseCorrectIndex(map['correct_index']);
          // An index naming no option is not a saved key, whatever
          // has_key claims; it opens as a problem for a human to settle.
          final correctIndex =
              rawIndex >= 0 && rawIndex < options.length ? rawIndex : -1;
          // Everything else the audit sent rides back on save (the server
          // replaces questions wholesale). The key spellings are dropped:
          // they are re-derived from the picker, and a stale correctAnswer
          // on an objective question could resurrect a wrong key. An
          // essay's correctAnswer is its model answer and is preserved.
          final preserved = Map<String, dynamic>.from(map)
            ..remove('question_id')
            ..remove('id')
            ..remove('type')
            ..remove('text')
            ..remove('question')
            ..remove('options')
            ..remove('correct_index')
            ..remove('correctIndex')
            ..remove('has_key')
            ..remove('position');
          if (type != 'essay') {
            preserved
              ..remove('correctAnswer')
              ..remove('correct_answer');
          } else if (map.containsKey('correct_index')) {
            // An essay has no picker to re-derive a key from; whatever
            // index it arrived with rides back instead of being wiped.
            preserved['correct_index'] = map['correct_index'];
          }
          next.add(_AdminQuestion(
            id: _scalarText(map['question_id'] ?? map['id']),
            type: type.isEmpty ? 'mcq' : type,
            text: _scalarText(map['text'] ?? map['question']),
            options: options,
            correctIndex: correctIndex,
            hasKey: map['has_key'] == true && correctIndex >= 0,
            preserved: preserved,
          ));
        }
      } else if (rawQuestions != null) {
        // A questions payload that is not a list at all: nothing was
        // read, and saving the empty editor must not empty the quiz.
        unreadable = 1;
      }
      if (!mounted || generation != _openGeneration) {
        // Gone, or a newer open owns the screen: this answer is stale
        // and its controllers must not leak or land.
        for (final question in next) {
          question.dispose();
        }
        return false;
      }
      if (expectedFingerprint != null &&
          (_openQuizId != quizId || _fingerprint() != expectedFingerprint)) {
        // Newer edits (or another quiz) own the screen now; the re-read
        // is older than they are and is dropped, controllers and all.
        for (final question in next) {
          question.dispose();
        }
        return false;
      }
      for (final question in _questions) {
        question.dispose();
      }
      for (final question in next) {
        question.textController.addListener(_onEdited);
        for (final controller in question.optionControllers) {
          controller.addListener(_onEdited);
        }
      }
      applied = true;
      setState(() {
        _openQuizId = quizId;
        _titleController.text = _scalarText(audit['title']);
        _descriptionController.text = _scalarText(audit['description']);
        _categoryController.text = _scalarText(audit['category']);
        _timeLimitController.text = (audit['time_limit'] is num &&
                    (audit['time_limit'] as num).isFinite
                ? (audit['time_limit'] as num).round()
                : 0)
            .toString();
        _questions = next;
        _unreadableQuestions = unreadable;
        if (unreadable > 0) {
          _error = 'في أسئلة ما اتقرتش من الخادم، والحفظ مقفول عشان ما '
              'تتمسحش. حدّث الصفحة أو افتح الاختبار تاني.';
        }
        _savedFingerprint = _fingerprint();
      });
      return true;
    } catch (error) {
      if (!applied) {
        for (final question in next) {
          question.dispose();
        }
      }
      if (mounted && generation == _openGeneration) {
        setState(() => _error = error is MobileSessionException
            ? error.message
            : 'تعذر قراءة أسئلة الاختبار. اضغط على الاختبار تاني.');
      }
      return false;
    } finally {
      if (mounted && generation == _openGeneration) {
        setState(() => _opening = false);
      }
    }
  }

  /// Minutes, whole, 0–[_maxTimeMinutes]. Returns the value or null and
  /// leaves the reason in [_timeError] for the field to show.
  int? _validatedMinutes() {
    final raw = _timeLimitController.text.trim();
    final minutes = int.tryParse(raw);
    if (minutes == null || minutes < 0 || minutes > _maxTimeMinutes) {
      setState(() => _timeError =
          'الوقت بالدقائق من 0 لحد $_maxTimeMinutes — 0 يعني بدون وقت.');
      return null;
    }
    setState(() => _timeError = null);
    return minutes;
  }

  /// What blocks a save, in Arabic, or null when the quiz may go.
  ///
  /// The server replaces questions wholesale, so a blank title, a blank
  /// question or a blank/duplicate option sent from here would be stored
  /// exactly as sent. A missing key does not block: keyless questions are
  /// the worklist this screen exists to settle one at a time, and fixing
  /// a title must not wait on every key.
  String? _validationError() {
    if (_unreadableQuestions > 0) {
      return 'في أسئلة ما اتقرتش من الخادم. الحفظ دلوقتي هيمسحها — '
          'حدّث الصفحة أو افتح الاختبار تاني الأول.';
    }
    if (_titleController.text.trim().isEmpty) {
      return 'اسم الاختبار فاضي. اكتب اسمًا قبل الحفظ.';
    }
    if (_questions.isEmpty) {
      return 'الاختبار من غير أسئلة. ما ينفعش يتحفظ فاضي.';
    }
    for (var index = 0; index < _questions.length; index++) {
      final question = _questions[index];
      final number = index + 1;
      if (question.textController.text.trim().isEmpty) {
        return 'السؤال $number نصه فاضي. اكتبه أو احذفه من الموقع قبل الحفظ.';
      }
      if (question.isEssay) continue;
      final options = question.optionControllers
          .map((controller) => controller.text.trim())
          .toList(growable: false);
      if (options.length < 2) {
        return 'السؤال $number محتاج اختيارين على الأقل.';
      }
      if (options.any((option) => option.isEmpty)) {
        return 'السؤال $number فيه اختيار فاضي. املأ كل الاختيارات قبل الحفظ.';
      }
      final seen = <String>{};
      for (final option in options) {
        final normalized =
            option.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
        if (!seen.add(normalized)) {
          return 'السؤال $number فيه اختيار مكرر «$option». '
              'الاختيارات لازم تكون مختلفة.';
        }
      }
    }
    return null;
  }

  Future<void> _save() async {
    final quizId = _openQuizId;
    // While another quiz is opening, the visible one is on its way
    // out; saving it now would race the open and its re-read could
    // supersede the quiz the admin just chose.
    if (quizId == null || _saving || _deleting || _opening) return;
    final minutes = _validatedMinutes();
    if (minutes == null) return;
    final validation = _validationError();
    if (validation != null) {
      setState(() {
        _error = validation;
        _notice = null;
        _justSaved = false;
      });
      return;
    }
    // The exact state being sent. Anything typed after this snapshot is
    // newer than the save and its re-read, and survives both.
    final sentFingerprint = _fingerprint();
    final payload = <String, dynamic>{
      'title': _titleController.text.trim(),
      'description': _descriptionController.text,
      'category': _categoryController.text.trim(),
      'time_limit': minutes,
      'questions': _questions
          .map((question) => question.toMap())
          .toList(growable: false),
    };
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
      _justSaved = false;
    });
    try {
      await widget.repository.adminUpdateQuiz(quizId, payload);
      if (!mounted || _openQuizId != quizId) return;
      if (_fingerprint() != sentFingerprint) {
        // Edited while saving: what was sent is saved, what is on screen
        // now is not. Keep the newer edits, mark only the sent state as
        // saved, and say so instead of re-reading over them.
        setState(() {
          _savedFingerprint = sentFingerprint;
          _notice = 'اتحفظ اللي كان مكتوب وقت الحفظ. '
              'في تعديلات أحدث لسه ما اتحفظتش — احفظ تاني عشان تثبت.';
          _justSaved = false;
        });
        await _loadProblems();
        return;
      }
      // Re-read: the screen shows the server's answer, not its own typing.
      // The fingerprint guard covers edits typed during the re-read too.
      final applied =
          await _open(quizId, expectedFingerprint: sentFingerprint);
      await _loadProblems();
      if (mounted && _openQuizId == quizId) {
        setState(() {
          if (applied) {
            _notice = 'اتحفظ التعديل. راجع تحذيرات المفاتيح تحت.';
            _justSaved = true;
          } else {
            _savedFingerprint = sentFingerprint;
            _notice = 'اتحفظ اللي كان مكتوب وقت الحفظ. '
                'في تعديلات أحدث لسه ما اتحفظتش — احفظ تاني عشان تثبت.';
            _justSaved = false;
          }
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error is MobileSessionException
            ? error.message
            : 'تعذر حفظ التعديل. تعديلاتك لسه هنا — جرّب الحفظ تاني.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Where a sheet grows from: the trigger's own place on screen.
  Alignment _originOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return Alignment.bottomCenter;
    final screen = MediaQuery.sizeOf(context);
    final center = box.localToGlobal(box.size.center(Offset.zero));
    return Alignment(
      (center.dx / screen.width) * 2 - 1,
      (center.dy / screen.height) * 2 - 1,
    );
  }

  Future<bool> _confirmDiscard() async {
    if (_confirmingDiscard) return false;
    _confirmingDiscard = true;
    try {
      return await _confirmDiscardSheet();
    } finally {
      _confirmingDiscard = false;
    }
  }

  Future<bool> _confirmDiscardSheet() async {
    final discard = await QsSheet.show<bool>(
      context,
      origin: Directionality.of(context) == TextDirection.rtl
          ? const Alignment(0.9, -0.9)
          : const Alignment(-0.9, -0.9),
      builder: (sheetContext) => _ConfirmSheet(
        icon: Icons.edit_off_outlined,
        title: 'في تعديلات لسه ما اتحفظتش',
        body: 'لو خرجت دلوقتي التعديلات دي هتضيع. احفظ الأول، أو ارمِها واخرج.',
        confirmLabel: 'ارمِ التعديلات',
        cancelLabel: 'كمّل تحرير',
      ),
    );
    return discard == true;
  }

  Future<void> _delete() async {
    final quizId = _openQuizId;
    if (quizId == null || _saving || _deleting || _opening) return;
    if (_confirmingDelete) return;
    _confirmingDelete = true;
    try {
      await _deleteConfirmed(quizId);
    } finally {
      _confirmingDelete = false;
    }
  }

  Future<void> _deleteConfirmed(String quizId) async {
    final title = _titleController.text.trim();
    final confirmed = await QsSheet.show<bool>(
      context,
      origin: _originOf(_deleteButtonKey),
      builder: (sheetContext) => _ConfirmSheet(
        icon: Icons.delete_outline_rounded,
        title: 'تحذف الاختبار نهائيًا؟',
        body:
            '«${title.isEmpty ? 'الاختبار ده' : title}» هيتشال من كل مكان، ومش هينفع نرجّعه. الحذف بيتم على الخادم وبيتسجل في سجل الإدارة.',
        confirmLabel: 'احذف نهائيًا',
        cancelLabel: 'إلغاء',
        destructive: true,
      ),
    );
    // Re-check after the sheet: while it was up the screen may have
    // moved on (another quiz opened, a save started, this quiz already
    // deleted through a stacked sheet). Deleting the captured id
    // anyway would delete a quiz the admin is no longer looking at.
    if (confirmed != true ||
        !mounted ||
        _openQuizId != quizId ||
        _saving ||
        _deleting ||
        _opening) {
      return;
    }
    setState(() {
      _deleting = true;
      _error = null;
      _notice = null;
      _justSaved = false;
    });
    try {
      final deleted = await widget.repository.adminDeleteQuiz(quizId);
      if (!mounted) return;
      if (deleted) {
        for (final question in _questions) {
          question.dispose();
        }
        setState(() {
          _openQuizId = null;
          _questions = const [];
          _results = [
            for (final quiz in _results)
              if (quiz.id != quizId) quiz,
          ];
          _savedFingerprint = '';
          _unreadableQuestions = 0;
          _notice = 'اتحذف الاختبار نهائيًا.';
        });
        await _loadProblems();
      } else {
        setState(() => _error =
            'الخادم ما حذفش الاختبار. يمكن الصلاحية اتغيرت — حدّث الصفحة وجرّب تاني.');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error is MobileSessionException
            ? error.message
            : 'تعذر حذف الاختبار. الاختبار لسه موجود — جرّب تاني.');
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Revocation closes the editor even mid-edit: unsaved admin edits
    // cannot be saved by a demoted account anyway, and the loaded
    // questions/keys must not stay on screen.
    return AdminAccessGuard(
        repository: widget.repository, child: _buildEditor(context));
  }

  Widget _buildEditor(BuildContext context) {
    final needsFix = _questions.where((question) => question.needsFix).length;
    final objective = _questions.where((question) => !question.isEssay).length;
    return PopScope(
      canPop: !_dirty && !_saving && !_deleting,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_saving || _deleting) return;
        final navigator = Navigator.of(context);
        if (_dirty && await _confirmDiscard()) {
          navigator.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('محرر الاختبارات والمفاتيح'),
          leading: IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            tooltip: 'رجوع',
            // Back points at the start side. The icon mirrors itself in
            // RTL, so arrow_back is the one that lands pointing right.
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          actions: [
            IconButton(
                onPressed: _loadProblems,
                tooltip: 'تحديث',
                icon: const Icon(Icons.refresh_rounded)),
          ],
        ),
        body: QsPaper(
          child: ListView(
            padding: const EdgeInsetsDirectional.fromSTEB(
                QsSpace.page, QsSpace.md, QsSpace.page, 32),
            children: [
              if (_error != null) ...[
                _Banner(text: _error!, tone: _BannerTone.error),
                const SizedBox(height: QsSpace.md),
              ],
              if (_notice != null) ...[
                _Banner(
                    text: _notice!,
                    tone: _BannerTone.ok,
                    stamp: _justSaved ? 'اتحفظ' : null),
                const SizedBox(height: QsSpace.md),
              ],
              QsRise(
                index: 0,
                child: _ProblemsCard(
                  problems: _problems,
                  loading: _loadingProblems,
                  visibleCount: _visibleProblems,
                  onShowMore: () =>
                      setState(() => _visibleProblems += _problemsPageSize),
                  onOpenQuiz: _openGuarded,
                ),
              ),
              const SizedBox(height: QsSpace.lg),
              QsRise(
                index: 1,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: QsSearchField(
                        hint: 'ابحث باسم الاختبار',
                        controller: _searchController,
                        onSubmitted: (_) => _search(),
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    _SearchButton(searching: _searching, onPressed: _search),
                  ],
                ),
              ),
              if (_searching)
                const Padding(
                    padding: EdgeInsets.only(top: QsSpace.md),
                    child: LinearProgressIndicator()),
              if (_results.isNotEmpty) ...[
                const SizedBox(height: QsSpace.md),
                _SearchResults(
                  results: _results,
                  openQuizId: _openQuizId,
                  onOpenQuiz: _openGuarded,
                ),
              ] else if (_searched && !_searching) ...[
                const SizedBox(height: QsSpace.md),
                const _NoResults(),
              ],
              if (_opening)
                const Padding(
                    padding: EdgeInsets.only(top: QsSpace.md),
                    child: LinearProgressIndicator()),
              if (_openQuizId != null) ...[
                const SizedBox(height: QsSpace.lg),
                _QuizFieldsCard(
                  titleController: _titleController,
                  descriptionController: _descriptionController,
                  categoryController: _categoryController,
                  timeLimitController: _timeLimitController,
                  timeError: _timeError,
                  onTimeChanged: (_) {
                    if (_timeError != null) {
                      setState(() => _timeError = null);
                    }
                  },
                ),
                if (objective > 0) ...[
                  const SizedBox(height: QsSpace.md),
                  _KeysProgress(
                      fixed: objective - needsFix,
                      total: objective,
                      needsFix: needsFix),
                ],
                const SizedBox(height: QsSpace.md),
                for (var index = 0; index < _questions.length; index++) ...[
                  _QuestionCard(
                    index: index,
                    question: _questions[index],
                    onPickKey: (value) => setState(() {
                      _questions[index].correctIndex = value;
                      if (_dirty) _justSaved = false;
                    }),
                  ),
                  const SizedBox(height: QsSpace.sm),
                ],
              ],
            ],
          ),
        ),
        bottomNavigationBar: _openQuizId == null
            ? null
            : _EditorActionBar(
                needsFix: needsFix,
                dirty: _dirty,
                saving: _saving,
                deleting: _deleting,
                deleteButtonKey: _deleteButtonKey,
                onSave: _save,
                onDelete: _delete,
              ),
      ),
    );
  }
}

/// The confirm sheet shared by delete and discard: one question, the
/// consequence in plain words, one way back.
class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({
    required this.icon,
    required this.title,
    required this.body,
    required this.confirmLabel,
    required this.cancelLabel,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String body;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
          QsSpace.xl, QsSpace.sm, QsSpace.xl, QsSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            QsIconTile(
                icon: icon, tone: destructive ? t.brick : null, size: 44),
            const SizedBox(width: QsSpace.md),
            Expanded(child: Text(title, style: QsType.cardTitle(t))),
          ]),
          const SizedBox(height: QsSpace.md),
          Text(body, style: QsType.small(t).copyWith(height: 1.55)),
          const SizedBox(height: QsSpace.lg),
          if (destructive)
            _DestructiveButton(
              label: confirmLabel,
              icon: Icons.delete_forever_rounded,
              onPressed: () => Navigator.of(context).pop(true),
            )
          else
            QsPrimaryButton(
              label: confirmLabel,
              onPressed: () => Navigator.of(context).pop(true),
            ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: cancelLabel,
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }
}

/// Brick-filled confirm for the one irreversible action on this screen.
class _DestructiveButton extends StatelessWidget {
  const _DestructiveButton(
      {required this.label, required this.icon, required this.onPressed});

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fg = t.isDark ? t.paper : t.paperRaised;
    return QsPressable(
      borderRadius: 16,
      onTap: onPressed,
      semanticLabel: label,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: t.brick,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: t.brick),
          boxShadow: t.hardShadow(),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 8),
              Text(label, maxLines: 1, style: QsType.button(t, color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchButton extends StatelessWidget {
  const _SearchButton({required this.searching, required this.onPressed});

  final bool searching;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.chip,
      onTap: searching ? null : onPressed,
      semanticLabel: 'ابحث',
      minHitSize: 44,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: t.primaryFill,
          shape: BoxShape.circle,
          border: Border.all(color: t.brass),
          boxShadow: t.hardShadow(dx: 2, dy: 2),
        ),
        child: searching
            ? Padding(
                padding: const EdgeInsets.all(15),
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: t.onPrimary),
              )
            : Icon(Icons.search_rounded, color: t.onPrimary, size: 22),
      ),
    );
  }
}

class _SearchResults extends StatelessWidget {
  const _SearchResults(
      {required this.results,
      required this.openQuizId,
      required this.onOpenQuiz});

  final List<QuizModel> results;
  final String? openQuizId;
  final ValueChanged<String> onOpenQuiz;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.page, vertical: QsSpace.xs),
      child: Column(
        children: [
          for (var i = 0; i < results.length; i++) ...[
            if (i > 0) const Divider(),
            QsPressable(
              borderRadius: QsRadius.tile,
              onTap: () => onOpenQuiz(results[i].id),
              semanticLabel: 'افتح ${results[i].title} في المحرر',
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(results[i].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: QsType.body(t)
                                  .copyWith(fontWeight: FontWeight.w800)),
                          Text('${results[i].questionsCount} سؤال',
                              style: QsType.micro(t)),
                        ],
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    if (results[i].id == openQuizId)
                      const QsPill(label: 'مفتوح دلوقتي')
                    else
                      Icon(Icons.edit_outlined, size: 18, color: t.accent),
                  ]),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NoResults extends StatelessWidget {
  const _NoResults();

  @override
  Widget build(BuildContext context) {
    return const QsEmptyState(
      icon: Icons.search_off_rounded,
      title: 'مفيش اختبار بالاسم ده',
      body: 'جرّب كلمة أقصر من اسم الاختبار، أو امسح البحث وابحث من جديد.',
    );
  }
}

/// One quiz's slice of the visible worklist page.
class _ProblemGroup {
  const _ProblemGroup(
      {required this.quizId, required this.title, required this.problems});

  final String quizId;
  final String title;
  final List<Map<String, dynamic>> problems;
}

/// Groups the visible page by quiz, first-seen order kept.
List<_ProblemGroup> _groupProblems(List<Map<String, dynamic>> visible) {
  final groups = <_ProblemGroup>[];
  final byKey = <String, _ProblemGroup>{};
  for (final problem in visible) {
    final quizId = _scalarText(problem['quiz_id']);
    final title = _scalarText(problem['quiz_title']);
    final key = quizId.isNotEmpty ? quizId : title;
    var group = byKey[key];
    if (group == null) {
      group = _ProblemGroup(quizId: quizId, title: title, problems: []);
      byKey[key] = group;
      groups.add(group);
    }
    group.problems.add(problem);
  }
  return groups;
}

/// The keyless worklist at the top of the editor, paged like the overview.
class _ProblemsCard extends StatelessWidget {
  const _ProblemsCard({
    required this.problems,
    required this.loading,
    required this.visibleCount,
    required this.onShowMore,
    required this.onOpenQuiz,
  });

  final List<Map<String, dynamic>> problems;
  final bool loading;
  final int visibleCount;
  final VoidCallback onShowMore;
  final ValueChanged<String> onOpenQuiz;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final hasProblems = problems.isNotEmpty;
    final visible = problems.take(visibleCount).toList(growable: false);
    final remaining = problems.length - visible.length;
    return QsCard(
      borderColor: hasProblems ? t.brick : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            QsIconTile(
              icon: hasProblems
                  ? Icons.report_gmailerrorred_rounded
                  : Icons.verified_rounded,
              tone: hasProblems ? t.brick : t.success,
              size: 40,
            ),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Text(
                hasProblems
                    ? '${problems.length} سؤال من غير مفتاح إجابة'
                    : 'كل الأسئلة الموضوعية لها مفتاح على السيرفر',
                style: QsType.cardTitle(t),
              ),
            ),
            if (loading)
              SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: t.accent)),
          ]),
          if (hasProblems) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              'دول أسئلة المفروض حد يحدد إجابتها الصح، ومش بيتخمنوا. اضغط على أي سؤال عشان تفتح اختباره هنا.',
              style: QsType.small(t).copyWith(height: 1.5),
            ),
            const SizedBox(height: QsSpace.xs),
            for (final group in _groupProblems(visible)) ...[
              const Divider(),
              Padding(
                padding: const EdgeInsets.only(top: QsSpace.sm, bottom: 2),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      group.title.isEmpty ? 'اختبار من غير اسم' : group.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: QsType.body(t)
                          .copyWith(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  QsPill(
                      label: '${group.problems.length} سؤال',
                      tone: QsPillTone.brick),
                ]),
              ),
              for (final problem in group.problems)
                QsPressable(
                  borderRadius: QsRadius.tile,
                  onTap: () => onOpenQuiz(group.quizId),
                  semanticLabel: 'افتح ${group.title} في المحرر',
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(children: [
                        Expanded(
                          child: Text(
                            _scalarText(problem['text']),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: QsType.small(t)
                                .copyWith(color: t.ink, height: 1.45),
                          ),
                        ),
                        const SizedBox(width: QsSpace.sm),
                        Icon(Icons.edit_rounded, size: 18, color: t.accent),
                      ]),
                    ),
                  ),
                )
            ],
            if (remaining > 0) ...[
              const SizedBox(height: QsSpace.md),
              QsGhostButton(
                label: 'عرض المزيد — باقي $remaining سؤال',
                icon: Icons.expand_more_rounded,
                onPressed: onShowMore,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

InputDecoration _fieldDecoration(
  QsTokens t, {
  required String label,
  String? helper,
  String? error,
}) {
  return InputDecoration(
    labelText: label,
    helperText: helper,
    errorText: error,
    labelStyle: QsType.small(t),
    helperStyle: QsType.micro(t),
    errorStyle: QsType.micro(t).copyWith(color: t.brick),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(QsRadius.field),
      borderSide: BorderSide(color: t.brick),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(QsRadius.field),
      borderSide: BorderSide(color: t.brick, width: 1.6),
    ),
  );
}

/// Title, description, category and the time — in minutes, said out loud.
class _QuizFieldsCard extends StatelessWidget {
  const _QuizFieldsCard({
    required this.titleController,
    required this.descriptionController,
    required this.categoryController,
    required this.timeLimitController,
    required this.timeError,
    required this.onTimeChanged,
  });

  final TextEditingController titleController;
  final TextEditingController descriptionController;
  final TextEditingController categoryController;
  final TextEditingController timeLimitController;
  final String? timeError;
  final ValueChanged<String> onTimeChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: titleController,
            style: QsType.body(t),
            decoration: _fieldDecoration(t, label: 'اسم الاختبار'),
          ),
          const SizedBox(height: QsSpace.sm),
          TextField(
            controller: descriptionController,
            maxLines: 2,
            style: QsType.body(t),
            decoration: _fieldDecoration(t, label: 'الوصف'),
          ),
          const SizedBox(height: QsSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: categoryController,
                  style: QsType.body(t),
                  decoration: _fieldDecoration(t, label: 'التصنيف'),
                ),
              ),
              const SizedBox(width: QsSpace.sm),
              SizedBox(
                width: 132,
                child: TextField(
                  controller: timeLimitController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: onTimeChanged,
                  style: QsType.body(t),
                  decoration: _fieldDecoration(
                    t,
                    label: 'الوقت (دقيقة)',
                    helper: '0 = بدون وقت',
                    error: timeError,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Goal-gradient over the keys: how many are settled, how many wait.
class _KeysProgress extends StatelessWidget {
  const _KeysProgress(
      {required this.fixed, required this.total, required this.needsFix});

  final int fixed;
  final int total;
  final int needsFix;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.page, vertical: QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Text(
                needsFix > 0
                    ? '$needsFix سؤال لسه محتاج إجابة صح'
                    : 'كل الأسئلة الموضوعية لها مفتاح',
                style: QsType.body(t).copyWith(
                  fontWeight: FontWeight.w800,
                  color: needsFix > 0 ? t.brick : t.success,
                ),
              ),
            ),
            QsPill(
              label: '$fixed من $total',
              tone: needsFix > 0 ? QsPillTone.brick : QsPillTone.brass,
            ),
          ]),
          const SizedBox(height: QsSpace.sm),
          QsProgressBar(
            value: fixed,
            total: total,
            remainingLabel: needsFix > 0
                ? 'باقي $needsFix محتاج مفتاح'
                : 'كل المفاتيح جاهزة',
          ),
        ],
      ),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard(
      {required this.index, required this.question, required this.onPickKey});

  final int index;
  final _AdminQuestion question;
  final ValueChanged<int> onPickKey;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      borderColor: question.needsFix ? t.brick : null,
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              QsPill(label: '${index + 1}', tone: QsPillTone.ink),
              const SizedBox(width: 8),
              QsBidiText(question.type, style: QsType.micro(t)),
              const Spacer(),
              Flexible(
                child: Text(
                  question.isEssay
                      ? 'سؤال مقالي — من غير مفتاح'
                      : question.needsFix
                          ? 'مفيش مفتاح — اختر الإجابة الصح'
                          : 'المفتاح محفوظ على السيرفر',
                  textAlign: TextAlign.end,
                  style: QsType.micro(t).copyWith(
                    fontWeight: FontWeight.w800,
                    color: question.isEssay
                        ? t.inkSoft
                        : question.needsFix
                            ? t.brick
                            : t.success,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          TextField(
            controller: question.textController,
            maxLines: 2,
            style: QsType.body(t),
            decoration: _fieldDecoration(t, label: 'نص السؤال'),
          ),
          if (!question.isEssay) ...[
            const SizedBox(height: QsSpace.xs),
            RadioGroup<int>(
              groupValue: question.correctIndex,
              onChanged: (value) {
                if (value != null) onPickKey(value);
              },
              child: Column(
                children: [
                  for (var optionIndex = 0;
                      optionIndex < question.optionControllers.length;
                      optionIndex++)
                    Padding(
                      padding: const EdgeInsets.only(top: QsSpace.xs),
                      child: Row(
                        children: [
                          Radio<int>(
                            value: optionIndex,
                            fillColor: WidgetStateProperty.resolveWith(
                              (states) => states.contains(WidgetState.selected)
                                  ? t.accent
                                  : t.inkFaint,
                            ),
                          ),
                          Expanded(
                            child: TextField(
                              controller:
                                  question.optionControllers[optionIndex],
                              style: QsType.body(t),
                              decoration: _fieldDecoration(t,
                                  label: 'اختيار ${optionIndex + 1}'),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Save and delete stay under the thumb however long the quiz is, with
/// the unsaved state said out loud next to them.
class _EditorActionBar extends StatelessWidget {
  const _EditorActionBar({
    required this.needsFix,
    required this.dirty,
    required this.saving,
    required this.deleting,
    required this.deleteButtonKey,
    required this.onSave,
    required this.onDelete,
  });

  final int needsFix;
  final bool dirty;
  final bool saving;
  final bool deleting;
  final GlobalKey deleteButtonKey;
  final VoidCallback onSave;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      decoration: BoxDecoration(
        color: t.paperRaised,
        border: Border(top: BorderSide(color: t.lineStrong)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
              QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Icon(
                  dirty
                      ? Icons.edit_rounded
                      : needsFix > 0
                          ? Icons.report_gmailerrorred_rounded
                          : Icons.check_circle_outline_rounded,
                  size: 16,
                  color: dirty
                      ? t.accent
                      : needsFix > 0
                          ? t.brick
                          : t.success,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    deleting
                        ? 'بنحذف الاختبار على الخادم…'
                        : saving
                            ? 'بنحفظ على الخادم…'
                            : dirty
                                ? 'في تعديلات لسه ما اتحفظتش'
                                : needsFix > 0
                                    ? '$needsFix سؤال لسه محتاج إجابة صح'
                                    : 'كل حاجة محفوظة والمفاتيح سليمة',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: QsType.micro(t).copyWith(
                        fontWeight: FontWeight.w800, color: t.inkSoft),
                  ),
                ),
              ]),
              const SizedBox(height: QsSpace.sm),
              Row(children: [
                Expanded(
                  flex: 3,
                  child: QsPrimaryButton(
                    label: 'حفظ',
                    icon: Icons.save_rounded,
                    busy: saving,
                    onPressed: saving || deleting ? null : onSave,
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  flex: 2,
                  child: KeyedSubtree(
                    key: deleteButtonKey,
                    child: _DeleteButton(
                      busy: deleting,
                      onPressed: saving || deleting ? null : onDelete,
                    ),
                  ),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// The delete door in the action bar: brick-outlined, never the hero,
/// and it says what it does before the confirm sheet asks again.
class _DeleteButton extends StatelessWidget {
  const _DeleteButton({required this.busy, required this.onPressed});

  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final enabled = onPressed != null;
    final color = enabled ? t.brick : t.inkFaint;
    return QsPressable(
      borderRadius: 16,
      onTap: onPressed,
      semanticLabel: 'حذف الاختبار',
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color),
          boxShadow: enabled ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                    width: 16,
                    height: 16,
                    child:
                        CircularProgressIndicator(strokeWidth: 2, color: color))
              else
                Icon(Icons.delete_outline_rounded, size: 18, color: color),
              const SizedBox(width: 8),
              Text('حذف الاختبار',
                  maxLines: 1, style: QsType.button(t, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

enum _BannerTone { ok, error }

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.tone, this.stamp});

  final String text;
  final _BannerTone tone;

  /// The save stamp («اتحفظ») that lands beside a success notice.
  final String? stamp;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final ok = tone == _BannerTone.ok;
    final color = ok ? t.success : t.brick;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: QsSpace.md, vertical: QsSpace.sm),
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: color),
        boxShadow: t.hardShadow(dx: 2, dy: 2),
      ),
      child: Row(children: [
        Icon(ok ? Icons.check_circle_rounded : Icons.error_rounded,
            size: 20, color: color),
        const SizedBox(width: QsSpace.sm),
        Expanded(
          child: Text(text,
              style: QsType.small(t)
                  .copyWith(fontWeight: FontWeight.w800, color: t.ink)),
        ),
        if (stamp != null) ...[
          const SizedBox(width: QsSpace.sm),
          QsStamp(text: stamp!, brass: true),
        ],
      ]),
    );
  }
}

/// A text field as the audit may have encoded it: a string as-is, a
/// finite number printed plainly, anything else (null, bool, map,
/// list) as absent — never the stringified «{...}» or «null» that
/// used to land in a title, question or option ready to be saved.
String _scalarText(dynamic value) {
  if (value is String) return value;
  if (value is num && value.isFinite) {
    return value == value.roundToDouble()
        ? value.round().toString()
        : value.toString();
  }
  return '';
}

/// The stored correct-answer index, or -1 when there is no usable
/// one. A stringified «1» is a real key and must read as one —
/// treating it as keyless let a save wipe it. A fractional 1.6 is
/// not a key at all: rounding it would silently re-key the question
/// to a different option.
int _parseCorrectIndex(dynamic value) {
  final parsed = value is num
      ? value.toDouble()
      : value is String
          ? double.tryParse(value.trim())
          : null;
  if (parsed == null || !parsed.isFinite) return -1;
  if (parsed != parsed.roundToDouble()) return -1;
  return parsed.round();
}
