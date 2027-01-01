import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/profile_models.dart';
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

  bool get isEssay => type == 'essay';

  /// The question's own id when this draft came from a quiz already stored, so
  /// an edit keeps the row the answer key is attached to.
  String? questionId;

  /// How many options the question actually carries: trailing blanks are
  /// unused slots, but a blank between filled options is a hole.
  int get keptOptionCount {
    // A true/false question carries exactly two options; extra filled
    // slots left over from switching an MCQ to صح/خطأ are not sent (the
    // server refuses a TF with more, in words that named no cause).
    if (type == 'tf') return 2;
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
    final kept = keptOptionCount;
    if (correctIndex < 0 || correctIndex >= kept) return false;
    final texts = options
        .take(kept)
        .map((item) => item.text.trim())
        .toList(growable: false);
    if (texts.any((text) => text.isEmpty)) return false;
    // Two identical options cannot both be graded fairly: the stored key
    // resolves to the first copy, so picking the second identical choice
    // would be marked wrong.
    return texts.toSet().length == texts.length;
  }

  Map<String, dynamic> toMap() {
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
        if (imageUrl.trim().isNotEmpty) 'imageUrl': imageUrl.trim(),
      };
    }
    // Trailing blank options are not part of the question: a two-option quiz
    // stays a two-option quiz when its maker opens it and saves. A blank
    // between filled options is compacted out here too (publishing refuses
    // it in isComplete; the autosave must not resurrect it either), and
    // the answer key follows its own option to its new position.
    final kept = keptOptionCount;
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
      if (explanation.text.trim().isNotEmpty)
        'explanation': explanation.text.trim(),
      if (imageUrl.trim().isNotEmpty) 'imageUrl': imageUrl.trim(),
    };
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
    if (rawOptions is List) {
      for (var index = 0; index < rawOptions.length; index++) {
        final text = rawOptions[index].toString().trim();
        if (text.isEmpty) continue;
        options.add(text);
        originalPositions.add(index);
      }
    }
    final draft = QuizQuestionDraft(
      optionCount: type == 'tf' ? 2 : options.length.clamp(2, 8),
      type: type,
    );
    final id = (map['id'] ?? '').toString().trim();
    draft.questionId = id.isEmpty ? null : id;
    draft.question.text =
        (map['text'] ?? map['question'] ?? '').toString().trim();
    draft.explanation.text = (map['explanation'] ?? '').toString().trim();
    draft.imageUrl =
        (map['imageUrl'] ?? map['image_url'] ?? '').toString().trim();
    if (type == 'essay') {
      draft.modelAnswer.text =
          (map['correctAnswer'] ?? map['correct_answer'] ?? '')
              .toString()
              .trim();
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
    final parsedIndex =
        rawIndex is num ? rawIndex.round() : int.tryParse('${rawIndex ?? ''}');
    final answer =
        (map['correctAnswer'] ?? map['correct_answer'] ?? '')
            .toString()
            .trim();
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
  String? _coverNote;
  bool _titleBusy = false;

  /// A local autosave waiting for the maker's decision, and the debounce
  /// that writes the next one. Editing an existing quiz never autosaves
  /// over the create draft.
  CreatorDraft? _restorableDraft;
  Timer? _autosaveTimer;
  bool _saving = false;
  int _formEpoch = 0;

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
    final draft = await widget.draftStore.load(memberId: _extraction.memberId);
    if (!mounted || draft == null) return;
    // Only offer over a still-blank form; typed work is never displaced.
    final blank = _titleController.text.trim().isEmpty &&
        _questions.every((question) => question.question.text.trim().isEmpty);
    if (blank) setState(() => _restorableDraft = draft);
  }

  void _restoreDraft() {
    final draft = _restorableDraft;
    if (draft == null) return;
    for (final item in _questions) {
      item.dispose();
    }
    setState(() {
      _titleController.text = draft.title;
      _descriptionController.text = draft.description;
      _categoryController.text =
          draft.category.isEmpty ? 'عام' : draft.category;
      _timeLimitController.text = '${draft.timeLimit}';
      _essayGradingMode = draft.essayGradingMode;
      _coverUrl = draft.coverUrl;
      _questions
        ..clear()
        ..addAll(
          draft.questions.isEmpty
              ? [QuizQuestionDraft()]
              : draft.questions.map(QuizQuestionDraft.fromMap),
        );
      _restorableDraft = null;
      _aiTitleLocked = false;
      _error = null;
      _enteredDraft = true;
    });
  }

  Future<void> _discardDraft() async {
    setState(() => _restorableDraft = null);
    await widget.draftStore.clear(memberId: _extraction.memberId);
  }

  /// Debounced local autosave of the create form. The draft is the form
  /// exactly as typed, essays and model answers included.
  void _scheduleAutosave() {
    if (_isEditing || widget.onQuizCreated != null) return;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 800), () {
      if (!mounted) return;
      widget.draftStore.save(
        CreatorDraft(
          title: _titleController.text,
          description: _descriptionController.text,
          category: _categoryController.text,
          timeLimit: int.tryParse(_timeLimitController.text.trim()) ?? 0,
          essayGradingMode: _essayGradingMode,
          coverUrl: _coverUrl,
          questions: _questions.map((item) => item.toMap()).toList(),
          savedAt: DateTime.now(),
        ),
        memberId: _extraction.memberId,
      );
    });
  }

  /// Opens the quiz already filled: its questions, its options and the option
  /// the maker marked. The answer key comes from the server for this account
  /// alone, so a draft never arrives for someone else's quiz.
  Future<void> _loadDraft(String quizId) async {
    setState(() {
      _loadingDraft = true;
      _extractionNote = 'بنفتح الاختبار...';
    });
    try {
      final draft = await widget.repository.loadQuizEditDraft(quizId);
      if (!mounted) return;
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
      for (final item in _questions) {
        item.dispose();
      }
      setState(() {
        _titleController.text = draft.title;
        _descriptionController.text = draft.description;
        _categoryController.text =
            draft.category.isEmpty ? 'عام' : draft.category;
        _timeLimitController.text = '${draft.timeLimit}';
        _essayGradingMode = draft.essayGradingMode;
        _coverUrl = draft.coverUrl;
        _questions
          ..clear()
          ..addAll(drafts);
        _loadingDraft = false;
        _draftError = null;
        _extractionNote = missingKeys > 0
            ? 'فيه $missingKeys سؤال من غير إجابة صح محفوظة. اختار الإجابة الصح قبل الحفظ.'
            : null;
      });
    } catch (error) {
      if (!mounted) return;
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
    // An edit that could not be opened must not be saved as an empty quiz.
    if (_draftError != null) {
      setState(() => _error = _draftError);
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
    final timeLimit = int.tryParse(_timeLimitController.text.trim()) ?? -1;
    if (timeLimit < 0 || timeLimit > 1440) {
      setState(
        () => _error =
            'الحد الزمني بالدقائق من 0 (مفتوح) لحد 1440. راجعه واحفظ تاني.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final questions = _questions.map((item) => item.toMap()).toList();
      final quiz = _isEditing
          ? await widget.repository.updateOwnQuiz(
              quizId: _editingQuizId!,
              title: _titleController.text,
              description: _descriptionController.text,
              category: _categoryController.text,
              questions: questions,
              timeLimit: timeLimit,
              essayGradingMode: _essayGradingMode,
              coverUrl: _coverUrl,
            )
          : await widget.repository.createQuiz(
              title: _titleController.text,
              description: _descriptionController.text,
              category: _categoryController.text,
              questions: questions,
              timeLimit: timeLimit,
              essayGradingMode: _essayGradingMode,
              coverUrl: _coverUrl,
              classroomId: widget.classroomId,
            );
      if (!_isEditing) {
        // A debounce still pending would re-save the published quiz as a
        // restorable draft after the clear below.
        _autosaveTimer?.cancel();
        // Published: the autosave has done its job, and classification is
        // the worker's fire-and-forget (its sweep is the guarantee). A
        // «مذاكرتي» material quiz never owned the create draft, so it
        // leaves the member's saved one alone.
        if (widget.onQuizCreated == null) {
          await widget.draftStore.clear(memberId: _extraction.memberId);
        }
        final classify =
            widget.classifier ?? MobileAiService().requestQuizClassification;
        unawaited(classify(quiz.id));
      }
      if (!mounted) return;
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
                  text: _isEditing ? 'اتحفظ التعديل' : 'اتنشر الاختبار',
                  brass: true,
                ),
              ),
              const SizedBox(height: QsSpace.lg),
              Text(
                _isEditing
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
      if (!mounted) return;
      if (_isEditing) {
        Navigator.of(context).pop();
        return;
      }
      final onQuizCreated = widget.onQuizCreated;
      if (onQuizCreated != null) {
        // Back to the material that asked for this quiz, which links
        // it; resetting here would strand the member in the creator.
        onQuizCreated((id: quiz.id, title: quiz.title));
        Navigator.of(context).pop();
        return;
      }
      _resetForm();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is MobileSessionException
              ? error.message
              : 'تعذر حفظ الاختبار. حاول مرة أخرى.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _resetForm() {
    _titleController.clear();
    _descriptionController.clear();
    _categoryController.text = 'عام';
    _timeLimitController.text = '0';
    _essayGradingMode = 'manual';
    _coverUrl = '';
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
      _aiTitleLocked = false;
      _sourceFileName = '';
      // Published: the next quiz starts at the chooser again.
      _enteredDraft = false;
      _formEpoch++;
    });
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
    if (_isEditing || _extracting) return;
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
    if (!mounted || result == null) return;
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
      _applyJob(job, result.fileName, mode: result.mode);
      return;
    }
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
    if (result.failed) {
      // A finished failure must not resurface as a resumed job next opening.
      unawaited(_clearStoredJob());
    }
  }

  Future<void> _clearStoredJob() async {
    try {
      final memberId = _extraction.memberId;
      if (memberId.isNotEmpty) await widget.jobStore.clear(memberId);
    } catch (_) {
      // No session or no storage: there is nothing stored to clear.
    }
  }

  /// Runs one file job for the file page: the service, the stored job id
  /// (written the moment the job exists, so it outlives the app), and —
  /// only when the maker already backed out of the page — landing the
  /// result in this draft, since the page is no longer there to show it.
  Future<ExtractionJob> _runFileJob({
    required String fileName,
    required Uint8List bytes,
    required String mode,
    required int questionCount,
    required void Function(double fraction) onUploadProgress,
    required void Function(ExtractionJob job) onJob,
  }) async {
    final extraction = _extraction;
    final memberId = extraction.memberId;
    try {
      final job = await extraction.run(
        fileName: fileName,
        bytes: bytes,
        extractionMode: mode,
        requestedQuestionCount: questionCount,
        onUploadProgress: onUploadProgress,
        onJob: onJob,
        onCreated: (created) {
          unawaited(
            widget.jobStore.save(
              memberId: memberId,
              jobId: created.id,
              fileName: fileName,
              extractionMode: mode,
            ),
          );
        },
      );
      if (memberId.isNotEmpty) await widget.jobStore.clear(memberId);
      if (_filePageAbandoned && mounted) {
        _applyJob(job, fileName, mode: mode);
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
        unawaited(_clearStoredJob());
      }
      rethrow;
    }
  }

  /// The extraction door: the injected one in a test, the real one in the app.
  ExtractionService get _extraction =>
      widget.extractionService ??
      ExtractionService(repository: widget.repository);

  /// Puts a finished job's questions into the form. Shared by a fresh extraction
  /// and by one that finished while the app was closed, so both land the same
  /// way - which is the whole point of keeping the job.
  void _applyJob(
    ExtractionJob job,
    String fileName, {
    String mode = 'literal',
  }) {
    if (job.id.isNotEmpty && !_appliedFileJobIds.add(job.id)) return;
    final drafts = <QuizQuestionDraft>[];
    var essays = 0;
    var needsReview = 0;
    var unusable = 0;
    for (final raw in job.questions.take(200)) {
      final text = (raw['text'] ?? raw['question'] ?? '').toString().trim();
      final rawOptions = raw['options'];
      final options = rawOptions is List
          ? rawOptions
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .toList(growable: false)
          : const <String>[];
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
      final rawKey = raw['correctIndex'] ?? raw['correct_index'];
      final key = rawKey is num
          ? rawKey.round()
          : int.tryParse('${rawKey ?? ''}') ?? -1;
      // A key carried as answer text alone is a real key: fromMap has
      // already resolved it onto its option, and resetting it to the
      // first option here would silently re-key the question.
      final answerText =
          (raw['correctAnswer'] ?? raw['correct_answer'] ?? '')
              .toString()
              .trim();
      final resolved = (key >= 0 &&
              key < options.length &&
              key < draft.options.length &&
              (answerText.isEmpty || options[key] == answerText)) ||
          (answerText.isNotEmpty && options.contains(answerText));
      // Never invent a key: an unresolved one stays at the form's own default
      // and is counted, so the creator sees what to check before publishing.
      if (!resolved) {
        draft.correctIndex = 0;
        needsReview++;
      }
      drafts.add(draft);
    }
    if (drafts.isEmpty) {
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
      return;
    }
    for (final item in _questions) {
      item.dispose();
    }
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
      final head = mode == 'generate'
          ? 'اتولّد ${drafts.length} سؤال جديد من شرح «$fileName» — أسئلة جديدة مكتوبة من المحتوى، مش منقولة من الملف'
          : 'اتستخرج ${drafts.length} سؤال موجود في «$fileName» — الأسئلة والإجابات من الملف نفسه، من غير توليد';
      _extractionNote = '$head'
          '${needsReview > 0 ? '، و$needsReview سؤال محتاج مراجعة الإجابة الصح' : ''}'
          '${essays > 0 ? '، منهم $essays سؤال مقالي تقدر تعدّل إجابته النموذجية' : ''}'
          '${unusable > 0 ? '، و$unusable سؤال اتقرأ من غير اختيارات فمش هينفع يتحفظ' : ''}. راجعهم قبل النشر.'
          '${job.warnings.isEmpty ? '' : ' ${job.warnings.join(' ')}'}';
      _error = null;
      _landedSignal++;
      _enteredDraft = true;
    });
    if (_aiTitleLocked) {
      unawaited(_nameWithAi(fallbackTitle: (job.title ?? '').trim()));
    }
    _scheduleAutosave();
  }

  /// Picks up a job this account started and never finished, including one that
  /// completed while the app was closed.
  ///
  /// The read is what revives an expired job server-side, so resuming costs one
  /// GET rather than another upload and another read of the same file.
  Future<void> _resumeStoredJob() async {
    if (!mounted) return;
    final extraction = _extraction;
    final String memberId;
    final StoredExtractionJob? stored;
    try {
      memberId = extraction.memberId;
      if (memberId.isEmpty) return;
      stored = await widget.jobStore.read(memberId);
    } catch (_) {
      // No session, or no storage on this device: there is nothing to resume,
      // and a screen that opened normally must not fail over it.
      return;
    }
    if (stored == null || !stored.isUsable) return;
    if (!mounted) return;
    final remembered = stored;
    // The file's name stands at the top again, and its door is the one it
    // was started through - a resumed generation is never relabelled as an
    // extraction or the other way round.
    setState(() {
      _sourceFileName = remembered.fileName;
      _fileMode = remembered.extractionMode;
    });
    final label = remembered.fileName.trim().isEmpty
        ? 'الملف'
        : '«${remembered.fileName.trim()}»';
    try {
      final job = await extraction.fetchJob(remembered.id);
      if (!mounted) return;
      final name =
          job.fileName.trim().isEmpty ? remembered.fileName : job.fileName;
      // The worker keeps the uploaded file for three hours at most, so a
      // job older than that can never finish. Saying so is better than
      // sitting on work that will never land.
      final created = job.createdAt;
      if (created != null &&
          DateTime.now().difference(created.toLocal()) >
              ExtractionService.retention) {
        await widget.jobStore.clear(memberId);
        if (!mounted) return;
        setState(() {
          _extracting = false;
          _uploadProgress = 0;
          _extractionNote = null;
          _error = extractionJobExpiredMessage;
        });
        return;
      }
      if (job.isComplete) {
        await widget.jobStore.clear(memberId);
        if (!mounted) return;
        _applyJob(job, name, mode: remembered.extractionMode);
        return;
      }
      if (job.isFailed) {
        await widget.jobStore.clear(memberId);
        if (!mounted) return;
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
      // Still running: only now does the screen show progress, so a job that
      // finished while the app was closed lands its questions without a fake
      // progress bar first.
      setState(() {
        _extracting = true;
        _uploadProgress = 0;
        _error = null;
        _extractionNote = remembered.extractionMode == 'generate'
            ? 'بنكمّل توليد أسئلة جديدة من شرح $label اللي بدأته قبل كده...'
            : 'بنكمّل استخراج أسئلة $label اللي بدأته قبل كده...';
      });
      final finished = await extraction.watch(
        job: job,
        onJob: (current) {
          if (!mounted) return;
          setState(() {
            if (current.progress > 0 && current.progress <= 100) {
              _uploadProgress = current.progress / 100;
            }
            final message = (current.message ?? '').trim();
            if (message.isNotEmpty) _extractionNote = message;
          });
        },
      );
      await widget.jobStore.clear(memberId);
      if (!mounted) return;
      _applyJob(
        finished,
        finished.fileName.trim().isEmpty ? name : finished.fileName,
        mode: remembered.extractionMode,
      );
    } on ExtractionStillRunning {
      if (!mounted) return;
      // The phone stopped watching; the worker did not stop reading. The
      // screen keeps the job on show - «بيتقرأ», with the progress it last
      // reported - and keeps its id, so walking back in picks it up again.
      setState(() {
        _extracting = true;
        _error = null;
        _extractionNote = extractionKeepsRunningMessage;
      });
    } catch (error) {
      // Opening the creator offline used to land here and delete the
      // stored job id, so a file already paid for could never land.
      // Nothing here proves the job is gone — no connection, a timeout
      // and an ended session all read the same — so the id stays and
      // the next opening retries; the note says why it is still waiting.
      if (!mounted) return;
      setState(() {
        _extracting = false;
        _uploadProgress = 0;
        _extractionNote = error is MobileSessionException
            ? 'لسه فيه ملف بدأته قبل كده ومستني يكمّل: ${error.message} هنحاول تاني لما تفتح صفحة الإنشاء.'
            : 'لسه فيه ملف بدأته قبل كده ومستني يكمّل. هنحاول تاني لما تفتح صفحة الإنشاء.';
      });
    }
  }

  /// The extraction itself, from bytes the screen already has: the picker ends
  /// here, and so does the device run.
  Future<void> _extractBytes(String fileName, Uint8List bytes) async {
    if (bytes.isEmpty) {
      setState(() => _error = 'تعذر قراءة الملف من الجهاز. جرّب ملفًا آخر.');
      return;
    }
    final mode = _fileMode;
    setState(() {
      _sourceFileName = fileName;
      _extracting = true;
      _uploadProgress = 0;
      _extractionNote = 'بيتم رفع «$fileName»...';
      _error = null;
    });
    try {
      final extraction = _extraction;
      final memberId = extraction.memberId;
      final job = await extraction.run(
        fileName: fileName,
        bytes: bytes,
        extractionMode: mode,
        requestedQuestionCount: _fileQuestionCount,
        onUploadProgress: (fraction) {
          if (!mounted) return;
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
          if (!mounted) return;
          setState(() {
            if (job.progress > 0 && job.progress <= 100) {
              _uploadProgress = job.progress / 100;
            }
            final message = (job.message ?? '').trim();
            if (message.isNotEmpty) _extractionNote = message;
          });
        },
        // Written down the moment the job exists: from here it runs on the
        // worker whether the app stays open or not.
        onCreated: (job) {
          unawaited(
            widget.jobStore.save(
              memberId: memberId,
              jobId: job.id,
              fileName: fileName,
              extractionMode: mode,
            ),
          );
        },
      );
      if (!mounted) return;
      await widget.jobStore.clear(memberId);
      if (!mounted) return;
      _applyJob(job, fileName, mode: mode);
    } on ExtractionStillRunning {
      // Not a failure: the worker is still reading. The id stays stored, so the
      // next time this screen opens the work is picked back up instead of paid
      // for twice, and the screen keeps showing it as running rather than
      // dropping back to a blank start (Youssef, 2026-12-26).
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
    }
  }

  /// Lands a generated quiz in the editable list, the same way extraction
  /// lands: options and the marked key become form fields, essays are kept
  /// exactly as read, and a question with no usable key is counted out loud
  /// instead of silently keyed to the first option.
  void _onAiGenerated(GeneratedQuizResult result, String sourceLabel) {
    final drafts = <QuizQuestionDraft>[];
    var essays = 0;
    var needsReview = 0;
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
      // A key past the options the form can carry (more than eight, or a
      // TF key beyond صح/خطأ) is not a key the maker can see selected:
      // count it for review instead of silently publishing option one.
      final keyUsable = question.hasKey &&
          question.correctIndex >= 0 &&
          question.correctIndex < optionCount;
      draft.correctIndex = keyUsable ? question.correctIndex : 0;
      if (!keyUsable) needsReview++;
      drafts.add(draft);
    }
    if (drafts.isEmpty) {
      setState(
        () => _error =
            'الذكاء الاصطناعي مرجّعش أسئلة صالحة. جرّب موضوعًا أوضح أو نصًا أطول.',
      );
      return;
    }
    for (final item in _questions) {
      item.dispose();
    }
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
      _aiNote =
          'اتولّد ${drafts.length} سؤال جديد من $sourceLabel — أسئلة جديدة مولّدة، مش مستخرجة من ملف'
          '${result.partial && result.requestedCount > 0 ? ' (طلبت ${result.requestedCount}، والباقي ما كملش — تقدر تولّد تاني أو تضيف يدويًا)' : ''}'
          '${needsReview > 0 ? '، و$needsReview سؤال محتاج مراجعة الإجابة الصح' : ''}'
          '${essays > 0 ? '، منهم $essays سؤال مقالي تقدر تعدّل إجابته النموذجية' : ''}. راجعهم قبل النشر.';
      _error = null;
      _enteredDraft = true;
    });
    if (_aiTitleLocked) {
      unawaited(_nameWithAi(fallbackTitle: result.title.trim()));
    }
    _scheduleAutosave();
  }

  void _addQuestion() {
    if (_questions.length >= 200) return;
    setState(() => _questions.add(QuizQuestionDraft()));
    _scheduleAutosave();
  }

  void _addEssayQuestion() {
    if (_questions.length >= 200) return;
    setState(() => _questions.add(QuizQuestionDraft(type: 'essay')));
    _scheduleAutosave();
  }

  void _removeQuestion(int index) {
    if (_questions.length == 1) return;
    final item = _questions.removeAt(index);
    item.dispose();
    setState(() {});
    _scheduleAutosave();
  }

  /// Picks, crops and uploads the quiz cover through the signed slot.
  /// Fail-soft: any refusal leaves the quiz publishable without a cover
  /// and says so, instead of blocking the save on a picture.
  Future<void> _pickCover() async {
    if (_coverBusy) return;
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ProfileImageRules.allowedExtensions,
        allowMultiple: false,
        withData: true,
      );
    } on PlatformException {
      setState(
        () => _coverNote =
            'تعذر فتح اختيار الصور. الاختبار يقدر يتنشر من غير غلاف.',
      );
      return;
    }
    if (picked == null || picked.files.isEmpty || !mounted) return;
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
    if (cropped == null || !mounted) return;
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
      if (!mounted) return;
      setState(() {
        _coverUrl = upload.publicUrl;
        _coverNote = 'اترفع غلاف الاختبار. هيظهر على بطاقته بعد النشر.';
      });
      _scheduleAutosave();
    } catch (error) {
      if (mounted) {
        setState(
          () => _coverNote = error is MobileSessionException
              ? error.message
              : 'تعذر رفع الغلاف. الاختبار يقدر يتنشر من غيره، جرّب تاني بعدين.',
        );
      }
    } finally {
      if (mounted) setState(() => _coverBusy = false);
    }
  }

  /// «ولّد الاسم بالذكاء الاصطناعي»: locks the name field and hands the
  /// naming to the AI, which names the quiz once extraction/generation
  /// lands its questions (or right away, when questions are already here).
  /// Pressing it again unlocks the field and the maker names it by hand.
  void _toggleAiTitle() {
    if (_titleBusy) return;
    if (_aiTitleLocked) {
      setState(() => _aiTitleLocked = false);
      return;
    }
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

  /// Names the locked quiz from its landed questions through the worker's
  /// quiz-title route, then unlocks the field so the maker can adjust the
  /// name. A refused or empty suggestion falls back to the title the
  /// extraction/generation itself carried; with neither, the field stays
  /// locked and the maker is told to unlock and name it by hand.
  Future<void> _nameWithAi({String fallbackTitle = ''}) async {
    if (_titleBusy) return;
    final summaries = _questions
        .map((question) => question.question.text.trim())
        .where((text) => text.isNotEmpty)
        .toList(growable: false);
    if (summaries.isEmpty) return;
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
    // The maker may have unlocked while the suggestion was in flight; their
    // hand wins and nothing is written over it.
    if (!_aiTitleLocked) {
      setState(() => _titleBusy = false);
      return;
    }
    final chosen = named.length >= 2
        ? named
        : (fallbackTitle.trim().length >= 2 ? fallbackTitle.trim() : '');
    setState(() {
      _titleBusy = false;
      if (chosen.isNotEmpty) {
        _titleController.text = chosen;
        _aiTitleLocked = false;
        _error = null;
      } else {
        _error =
            'الذكاء الاصطناعي ما عرفش يسمّي الاختبار دلوقتي. اضغط زر الاسم تاني عشان تفتح الحقل وتكتبه بنفسك.';
      }
    });
    if (chosen.isNotEmpty) _scheduleAutosave();
  }

  /// The draft behind the chooser already holds work worth offering
  /// back before a new method replaces its questions.
  bool get _hasDraft =>
      _titleController.text.trim().isNotEmpty ||
      _questions.any((question) => question.question.text.trim().isNotEmpty);

  void _backToChooser() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _enteredDraft = false);
  }

  /// The chooser tapped a method: open that method's own screen, and
  /// only that screen. Manual is the draft screen itself; the others
  /// are pushed routes that return their questions here.
  void _selectMethod(QuizCreationMethod method) {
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

  /// Opens one AI source's own screen. Backing out returns nothing and
  /// preserves both the draft and what was typed on that screen (it
  /// lives in [_aiDraft]); a generated result lands in the draft and
  /// walks the maker into it for review.
  Future<void> _openAiPage(QuizCreationMethod method) async {
    if (_isEditing || _extracting) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final generator = widget.aiGenerator ?? MobileAiService();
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
    if (!mounted || result == null) return;
    _onAiGenerated(result.result, result.sourceLabel);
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
        _scheduleAutosave();
      },
      coverUrl: _coverUrl,
      coverBusy: _coverBusy,
      coverNote: _coverNote,
      onPickCover: _pickCover,
      onRemoveCover: () {
        setState(() {
          _coverUrl = '';
          _coverNote = null;
        });
        _scheduleAutosave();
      },
      onToggleAiTitle: _isEditing ? null : _toggleAiTitle,
      aiTitleLocked: _aiTitleLocked,
      titleBusy: _titleBusy,
      sourceFileName: _sourceFileName,
      fileMode: _fileMode,
      restorableDraft: _restorableDraft,
      onRestoreDraft: _restoreDraft,
      onDiscardDraft: _discardDraft,
      onFormChanged: _scheduleAutosave,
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
      onResumeJob: _extracting ? _resumeStoredJob : null,
      onAddQuestion: _addQuestion,
      onAddEssayQuestion: _addEssayQuestion,
      onRemoveQuestion: _removeQuestion,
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
                        onResumeJob: _extracting ? _resumeStoredJob : null,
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
    final value = int.tryParse(controller.text.trim());
    return value != null && value >= 0 && value <= 1440;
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
                onBack: widget.onBack,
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
    final value = int.tryParse(timeLimitController!.text.trim());
    final valid = value != null && value >= 0 && value <= 1440;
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
                index: index,
                state: form.questions[index],
                canRemove: form.questions.length > 1,
                onRemove: () => form.onRemoveQuestion(index),
                onChanged: form.onFormChanged,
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
                  onPressed: form.onAddQuestion,
                ),
              ),
              if (form.onAddEssayQuestion != null) ...[
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsGhostButton(
                    label: 'إضافة سؤال مقالي',
                    icon: Icons.edit_note_rounded,
                    onPressed: form.onAddEssayQuestion,
                  ),
                ),
              ],
            ],
          ),
        ),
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
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'الحد الزمني بالدقائق (0 يعني مفتوح)',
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
    final timeText = form.timeLimitController?.text.trim() ?? '';
    final timeLimit = int.tryParse(timeText);
    final timeLabel = form.timeLimitController == null
        ? null
        : timeLimit == null || timeLimit < 0 || timeLimit > 1440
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
                  value: category.isEmpty ? 'من غير تصنيف' : category,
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
                  done: title.length >= 2,
                  label: title.length >= 2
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
    required this.index,
    required this.state,
    required this.canRemove,
    required this.onRemove,
    this.onChanged,
  });

  final int index;
  final QuizQuestionDraft state;
  final bool canRemove;
  final VoidCallback onRemove;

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

  List<TextEditingController> get _controllers => [
        widget.state.question,
        widget.state.modelAnswer,
        ...widget.state.options,
      ];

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
    for (final c in _controllers) {
      c.addListener(_onDraftChanged);
    }
  }

  @override
  void didUpdateWidget(covariant _QuestionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      for (final c in [
        oldWidget.state.question,
        oldWidget.state.modelAnswer,
        ...oldWidget.state.options,
      ]) {
        c.removeListener(_onDraftChanged);
      }
      _wasComplete = widget.state.isComplete;
      for (final c in _controllers) {
        c.addListener(_onDraftChanged);
      }
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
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
                      state.type = value;
                      if (value == 'tf') {
                        if (state.options[0].text.trim().isEmpty) {
                          state.options[0].text = 'صح';
                        }
                        if (state.options[1].text.trim().isEmpty) {
                          state.options[1].text = 'خطأ';
                        }
                        if (state.correctIndex > 1) state.correctIndex = 0;
                      }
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
            for (var index = 0; index < state.options.length; index++)
              Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.sm),
                child: Row(
                  children: [
                    QsPressable(
                      borderRadius: 999,
                      onTap: () {
                        setState(() => state.correctIndex = index);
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
                        decoration: InputDecoration(
                          labelText: 'الاختيار ${index + 1}',
                        ),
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
