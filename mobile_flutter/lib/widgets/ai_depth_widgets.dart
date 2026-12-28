import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/mobile_ai_service.dart';

/// One AI creation source. Each source is its own screen in the app
/// (Youssef, 2026-12-28: «من ملف و من نص و من كذا كل واحد ليه صفحه
/// لواحدها»); there is no tab or mode switch between them anywhere.
enum CreatorAiSource { topic, pastedText, voice }

/// What the maker typed into the AI source screens, owned by the creator
/// screen rather than by any one source page: backing out of the topic
/// page and walking back in finds the topic exactly as it was left, and
/// the same for the pasted text, the transcript and the shared settings.
class CreatorAiDraft {
  final topic = TextEditingController();
  final pastedText = TextEditingController();
  final transcript = TextEditingController();
  int count = 10;
  String difficulty = 'متوازن';
  String language = 'تلقائي';
  final Set<String> types = {'mcq', 'tf', 'essay'};

  void dispose() {
    topic.dispose();
    pastedText.dispose();
    transcript.dispose();
  }
}

/// One AI source on one paper card: «من موضوع» (a topic becomes
/// questions), «من نص ملصق» (pasted source text becomes questions) or
/// «من الصوت» (a dictated or picked recording is transcribed, then
/// becomes questions) — whichever [source] the screen that hosts this
/// panel was opened for, and no other. The panel owns only its form;
/// the questions land in the creator's editable list through
/// [onGenerated], and nothing is saved until the maker publishes.
class CreatorAiPanel extends StatefulWidget {
  const CreatorAiPanel({
    super.key,
    required this.source,
    required this.generator,
    required this.onGenerated,
    this.draft,
  });

  /// The one source this panel is. Fixed for the panel's whole life.
  final CreatorAiSource source;
  final QuizAiGenerator generator;

  /// The maker's typed input, kept by the creator so leaving this
  /// source's screen and returning preserves it. Null in a capture,
  /// where the panel keeps its own.
  final CreatorAiDraft? draft;

  /// The generated quiz and which source made it («الموضوع» /
  /// «النص الملصق» / «التسجيل الصوتي»), for the note the creator shows
  /// over the filled list.
  final void Function(GeneratedQuizResult result, String sourceLabel)
      onGenerated;

  @override
  State<CreatorAiPanel> createState() => _CreatorAiPanelState();
}

class _CreatorAiPanelState extends State<CreatorAiPanel> {
  static const _counts = [5, 10, 20, 50];
  static const _difficulties = ['متوازن', 'سهل', 'متوسط', 'صعب'];
  static const _languages = ['تلقائي', 'العربية', 'English'];
  static const _typeLabels = {
    'mcq': 'اختيار من متعدد',
    'tf': 'صح وخطأ',
    'essay': 'مقالي',
  };

  /// The typed input lives in the draft the creator owns, so this page
  /// can be left and re-entered without losing it. A capture that hands
  /// in no draft gets a private one, disposed with the panel.
  late final CreatorAiDraft _draft = widget.draft ?? CreatorAiDraft();
  TextEditingController get _topicController => _draft.topic;
  TextEditingController get _pasteController => _draft.pastedText;
  TextEditingController get _transcriptController => _draft.transcript;
  int get _count => _draft.count;
  set _count(int value) => _draft.count = value;
  String get _difficulty => _draft.difficulty;
  set _difficulty(String value) => _draft.difficulty = value;
  String get _language => _draft.language;
  set _language(String value) => _draft.language = value;
  Set<String> get _types => _draft.types;

  final _speech = SpeechToText();
  bool _listening = false;
  bool _transcribing = false;
  String? _voiceNote;
  bool _generating = false;
  int _done = 0;
  int _total = 0;
  String? _error;

  @override
  void dispose() {
    if (_listening) _speech.cancel();
    if (widget.draft == null) _draft.dispose();
    super.dispose();
  }

  MobileAiService? get _voiceService => widget.generator is MobileAiService
      ? widget.generator as MobileAiService
      : null;

  /// Dictate the explanation on the device (the same recognizer Cosmo's
  /// composer uses); the words land in the transcript field to edit
  /// before generation, never straight into questions.
  Future<void> _toggleDictation() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (_generating || _transcribing) return;
    final available = await _speech.initialize(
      onStatus: (status) {
        if (!mounted) return;
        if (status == 'done' || status == 'notListening') {
          setState(() => _listening = false);
        }
      },
      onError: (error) {
        if (!mounted) return;
        setState(() {
          _listening = false;
          _error = 'معلش، التسجيل وقف. اتأكد إن إذن المايك مفتوح وجرّب تاني.';
        });
      },
    );
    if (!mounted) return;
    if (!available) {
      setState(
        () => _error =
            'الإدخال الصوتي مش متاح على الجهاز ده. اتأكد إن إذن المايك مفتوح، أو اختر ملفًا صوتيًا.',
      );
      return;
    }
    String? locale;
    try {
      final locales = await _speech.locales();
      for (final candidate in locales) {
        if (candidate.localeId.toLowerCase().startsWith('ar')) {
          locale = candidate.localeId;
          break;
        }
      }
    } catch (_) {
      // No locale list: let the device decide.
    }
    if (!mounted) return;
    setState(() {
      _listening = true;
      _error = null;
      _voiceNote = 'بتسمع… اشرح بصوتك وهتلاقي كلامك مكتوب تحت.';
    });
    await _speech.listen(
      listenOptions: SpeechListenOptions(
        localeId: locale,
        listenFor: const Duration(minutes: 5),
        pauseFor: const Duration(seconds: 6),
        partialResults: true,
        cancelOnError: true,
      ),
      onResult: (result) {
        if (!mounted) return;
        final words = result.recognizedWords.trim();
        if (words.isEmpty) return;
        if (result.finalResult) {
          setState(() {
            _listening = false;
            _voiceNote = null;
            final current = _transcriptController.text.trim();
            _transcriptController.text =
                current.isEmpty ? words : '$current $words';
            _transcriptController.selection = TextSelection.collapsed(
              offset: _transcriptController.text.length,
            );
          });
        } else {
          setState(() => _voiceNote = words);
        }
      },
    );
  }

  /// Pick a recorded audio file and transcribe it on the worker
  /// (lesson-stt, Whisper). The transcript lands editable, like dictation.
  Future<void> _pickAudio() async {
    final service = _voiceService;
    if (service == null) {
      setState(
        () => _error =
            'التفريغ الصوتي مش متاح في النسخة دي. جرّب الإملاء بالمايك.',
      );
      return;
    }
    if (_generating || _transcribing || _listening) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const [
        'mp3',
        'm4a',
        'wav',
        'ogg',
        'opus',
        'webm',
        'mp4',
        'aac',
        'flac',
      ],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.first;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      setState(
        () => _error = 'تعذر قراءة الملف الصوتي من الجهاز. جرّب ملفًا آخر.',
      );
      return;
    }
    setState(() {
      _transcribing = true;
      _error = null;
      _voiceNote = 'بنفرّغ «${file.name}» دلوقتي…';
    });
    try {
      final text = await service.transcribeAudio(
        bytes: bytes,
        fileName: file.name,
        mimeType: _audioMime(file.name),
      );
      if (!mounted) return;
      setState(() {
        _transcribing = false;
        _voiceNote = null;
        final current = _transcriptController.text.trim();
        _transcriptController.text = current.isEmpty ? text : '$current\n$text';
        _transcriptController.selection = TextSelection.collapsed(
          offset: _transcriptController.text.length,
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _transcribing = false;
        _voiceNote = null;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر تفريغ الصوت دلوقتي. حاول مرة أخرى.';
      });
    }
  }

  static String _audioMime(String fileName) {
    final extension = fileName.split('.').last.toLowerCase();
    return switch (extension) {
      'mp3' => 'audio/mpeg',
      'm4a' => 'audio/mp4',
      'wav' => 'audio/wav',
      'ogg' || 'opus' => 'audio/ogg',
      'webm' => 'audio/webm',
      'mp4' => 'audio/mp4',
      'aac' => 'audio/aac',
      'flac' => 'audio/flac',
      _ => 'audio/mpeg',
    };
  }

  Future<void> _generate() async {
    if (_generating) return;
    final fromPaste = widget.source == CreatorAiSource.pastedText;
    final fromVoice = widget.source == CreatorAiSource.voice;
    final topic = _topicController.text.trim();
    final pasted = _pasteController.text.trim();
    final transcript = _transcriptController.text.trim();
    if (!fromPaste && !fromVoice && topic.isEmpty) {
      setState(
        () => _error = 'اكتب موضوع الاختبار الأول، زي «أساسيات الكيمياء».',
      );
      return;
    }
    if (fromPaste && pasted.length < 40) {
      setState(
        () => _error =
            'الصق نصًا أطول شوية (فقرة على الأقل) عشان تطلع منه أسئلة.',
      );
      return;
    }
    if (fromVoice && transcript.length < 40) {
      setState(
        () => _error =
            'سجّل شرحًا أطول شوية أو اختر ملفًا صوتيًا، عشان تطلع منه أسئلة.',
      );
      return;
    }
    if (fromVoice && _voiceService == null) {
      setState(
        () => _error =
            'التوليد من الصوت مش متاح في النسخة دي. ارجع واختر طريقة تانية.',
      );
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _generating = true;
      _error = null;
      _done = 0;
      _total = _count;
    });
    void progress(int done, int total) {
      if (!mounted) return;
      setState(() {
        _done = done;
        _total = total;
      });
    }

    try {
      final result = fromVoice
          ? await _voiceService!.generateFromTranscription(
              transcription: transcript,
              count: _count,
              types: _types,
            )
          : fromPaste
              ? await widget.generator.generateFromPastedText(
                  text: pasted,
                  count: _count,
                  types: _types,
                  onProgress: progress,
                )
              : await widget.generator.generateFromTopic(
                  topic: topic,
                  count: _count,
                  difficulty: _difficulty == 'متوازن' ? '' : _difficulty,
                  language: _language == 'تلقائي' ? '' : _language,
                  types: _types,
                  onProgress: progress,
                );
      if (!mounted) return;
      setState(() => _generating = false);
      widget.onGenerated(
        result,
        fromVoice
            ? 'التسجيل الصوتي'
            : fromPaste
                ? 'النص الملصق'
                : 'الموضوع',
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _generating = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر توليد الأسئلة الآن. حاول مرة أخرى بعد لحظات.';
      });
    }
  }

  String get _title => switch (widget.source) {
        CreatorAiSource.topic => 'توليد أسئلة من موضوع',
        CreatorAiSource.pastedText => 'توليد أسئلة من نص ملصق',
        CreatorAiSource.voice => 'توليد أسئلة من الصوت',
      };

  String get _subtitle => switch (widget.source) {
        CreatorAiSource.topic =>
          'اكتب الموضوع التعليمي، وهيتولّد أسئلة جديدة عنه تراجعها '
              'وتعدلها قبل النشر. ده توليد لأسئلة جديدة، مش استخراج '
              'لأسئلة موجودة في ملف، والتوليد بيستبدل الأسئلة الحالية.',
        CreatorAiSource.pastedText =>
          'الصق النص، وهيتولّد أسئلة جديدة منه تراجعها وتعدلها قبل '
              'النشر. ده توليد لأسئلة جديدة من النص، مش استخراج '
              'لأسئلة موجودة في ملف، والتوليد بيستبدل الأسئلة الحالية.',
        CreatorAiSource.voice =>
          'سجّل شرحك بصوتك أو اختر تسجيلًا، وهيتولّد أسئلة جديدة منه '
              'تراجعها وتعدلها قبل النشر. ده توليد لأسئلة جديدة، مش '
              'استخراج لأسئلة موجودة في ملف، والتوليد بيستبدل الأسئلة '
              'الحالية.',
      };

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _title,
                  style: QsType.section(t).copyWith(fontSize: 18),
                ),
              ),
              QsIconTile(
                icon: switch (widget.source) {
                  CreatorAiSource.topic => Icons.lightbulb_outline_rounded,
                  CreatorAiSource.pastedText => Icons.content_paste_rounded,
                  CreatorAiSource.voice => Icons.mic_rounded,
                },
                size: 38,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(_subtitle, style: QsType.small(t).copyWith(height: 1.6)),
          const SizedBox(height: QsSpace.md),
          if (widget.source == CreatorAiSource.topic) ...[
            TextField(
              controller: _topicController,
              enabled: !_generating,
              textInputAction: TextInputAction.done,
              maxLength: 300,
              decoration: const InputDecoration(
                labelText: 'الموضوع التعليمي',
                hintText: 'مثال: الحرب العالمية الثانية، أساسيات الكيمياء...',
                prefixIcon: Icon(Icons.lightbulb_outline_rounded),
              ),
            ),
            const SizedBox(height: QsSpace.sm),
            _ChipRow(
              label: 'مستوى الصعوبة',
              options: _difficulties,
              selected: {_difficulty},
              onSelect: (value) => setState(() => _difficulty = value),
            ),
            const SizedBox(height: QsSpace.sm),
            _ChipRow(
              label: 'لغة الأسئلة',
              options: _languages,
              selected: {_language},
              onSelect: (value) => setState(() => _language = value),
            ),
          ] else if (widget.source == CreatorAiSource.pastedText) ...[
            TextField(
              controller: _pasteController,
              enabled: !_generating,
              minLines: 5,
              maxLines: 9,
              maxLength: 30000,
              decoration: const InputDecoration(
                labelText: 'النص الملصق',
                hintText:
                    'الصق فقرات من الكتاب أو أسئلة جاهزة، والأسئلة هتطلع منها بنفس لغتها.',
                prefixIcon: Icon(Icons.content_paste_rounded),
                alignLabelWithHint: true,
              ),
            ),
          ] else ...[
            Text(
              'اشرح الدرس بصوتك بالمايك، أو اختر تسجيلًا جاهزًا من جهازك. الكلام هيتفريغ هنا الأول عشان تراجعه وتعدله، وبعدين الأسئلة هتتولد منه.',
              style: QsType.small(t).copyWith(height: 1.6),
            ),
            const SizedBox(height: QsSpace.sm),
            Row(
              children: [
                Expanded(
                  child: QsGhostButton(
                    label: _listening ? 'إيقاف التسجيل' : 'سجّل بالمايك',
                    icon: _listening
                        ? Icons.stop_circle_outlined
                        : Icons.mic_rounded,
                    onPressed:
                        _generating || _transcribing ? null : _toggleDictation,
                  ),
                ),
                const SizedBox(width: QsSpace.sm),
                Expanded(
                  child: QsGhostButton(
                    label:
                        _transcribing ? 'بنفرّغ الصوت…' : 'اختر ملفًا صوتيًا',
                    icon: Icons.audio_file_outlined,
                    onPressed: _generating || _transcribing || _listening
                        ? null
                        : _pickAudio,
                  ),
                ),
              ],
            ),
            if (_voiceNote != null) ...[
              const SizedBox(height: QsSpace.sm),
              Text(
                _voiceNote!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: QsType.micro(t).copyWith(
                  color: _listening ? t.brick : t.inkSoft,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
            const SizedBox(height: QsSpace.sm),
            TextField(
              controller: _transcriptController,
              enabled: !_generating && !_transcribing,
              minLines: 5,
              maxLines: 9,
              maxLength: 30000,
              decoration: const InputDecoration(
                labelText: 'النص المفرّغ من الصوت',
                hintText:
                    'كلامك هيظهر هنا. راجعه وصحح أي كلمة اتسمعت غلط قبل التوليد.',
                prefixIcon: Icon(Icons.record_voice_over_outlined),
                alignLabelWithHint: true,
              ),
            ),
          ],
          const SizedBox(height: QsSpace.sm),
          _ChipRow(
            label: 'عدد الأسئلة',
            options: [for (final count in _counts) '$count'],
            selected: {'$_count'},
            onSelect: (value) => setState(() => _count = int.parse(value)),
          ),
          const SizedBox(height: QsSpace.sm),
          _ChipRow(
            label: 'أنواع الأسئلة',
            options: _typeLabels.values.toList(growable: false),
            selected: {for (final type in _types) _typeLabels[type]!},
            onSelect: (label) {
              final type = _typeLabels.entries
                  .firstWhere((entry) => entry.value == label)
                  .key;
              setState(() {
                if (_types.contains(type)) {
                  // One type always stays, the way the web cards behave.
                  if (_types.length > 1) _types.remove(type);
                } else {
                  _types.add(type);
                }
              });
            },
          ),
          if (_generating) ...[
            const SizedBox(height: QsSpace.md),
            QsProgressBar(
              value: _done,
              total: _total == 0 ? _count : _total,
              remainingLabel: 'بيتولد دلوقتي — خليك في الصفحة',
            ),
            const SizedBox(height: QsSpace.md),
            const _GeneratingSkeleton(),
          ],
          if (_error != null) ...[
            const SizedBox(height: QsSpace.md),
            _AiErrorBox(message: _error!),
          ],
          const SizedBox(height: QsSpace.md),
          QsPrimaryButton(
            label: _generating
                ? 'بيتم التوليد...'
                : switch (widget.source) {
                    CreatorAiSource.topic => 'توليد الاختبار الآن',
                    CreatorAiSource.pastedText => 'توليد الأسئلة من النص',
                    CreatorAiSource.voice => 'توليد الأسئلة من التسجيل',
                  },
            icon: _generating ? null : Icons.auto_awesome_rounded,
            busy: _generating,
            onPressed:
                _generating || _transcribing || _listening ? null : _generate,
          ),
        ],
      ),
    );
  }
}

/// «ولّد الاسم بالذكاء الاصطناعي»: the AI-name lock, shown on every
/// creation source's own screen (file extraction, file generation,
/// topic, pasted text, voice) so locking the name is never a trip back
/// to another screen. The lock itself lives in the creator draft; this
/// card only shows and toggles it. [verb] names the source's process
/// («الاستخراج» / «التوليد») in the explanation.
class AiTitleLockCard extends StatelessWidget {
  const AiTitleLockCard({
    super.key,
    required this.locked,
    required this.verb,
    required this.onToggle,
  });

  final bool locked;
  final String verb;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                locked ? Icons.lock_rounded : Icons.auto_awesome_rounded,
                size: 18,
                color: t.accent,
              ),
              const SizedBox(width: QsSpace.sm),
              Expanded(child: Text('اسم الاختبار', style: QsType.cardTitle(t))),
              if (locked)
                const QsPill(
                  label: 'مقفول للذكاء الاصطناعي',
                  tone: QsPillTone.neutral,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            locked
                ? 'حقل الاسم مقفول. أول ما $verb يخلص والأسئلة توصل، '
                    'الذكاء الاصطناعي هيسمّي الاختبار منها ويفتح الحقل '
                    'عشان تعدّله لو حبيت.'
                : 'اضغط الزر فيتقفل حقل الاسم، والذكاء الاصطناعي يسمّي '
                    'الاختبار بعد ما الأسئلة توصل من $verb.',
            style: QsType.small(t).copyWith(height: 1.65),
          ),
          const SizedBox(height: QsSpace.md),
          QsGhostButton(
            label: locked
                ? 'الاسم مقفول — اضغط للإلغاء'
                : 'ولّد الاسم بالذكاء الاصطناعي',
            icon: locked ? Icons.lock_rounded : Icons.auto_awesome_rounded,
            onPressed: onToggle,
          ),
        ],
      ),
    );
  }
}

/// A labelled row of choice chips, every chip a full 44dp target.
class _ChipRow extends StatelessWidget {
  const _ChipRow({
    required this.label,
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  final String label;
  final List<String> options;
  final Set<String> selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: QsType.micro(
            t,
          ).copyWith(fontSize: 12.5, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: QsSpace.sm,
          runSpacing: QsSpace.sm,
          children: [
            for (final option in options)
              _ChoiceChip(
                label: option,
                selected: selected.contains(option),
                onTap: () => onSelect(option),
              ),
          ],
        ),
      ],
    );
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: QsPressable(
        borderRadius: QsRadius.chip,
        onTap: onTap,
        semanticLabel: label,
        child: AnimatedContainer(
          duration:
              qsReduceMotion(context) ? Duration.zero : QsMotion.tabSwitch,
          curve: QsMotion.easeTravel,
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? t.primaryFill : t.paperRaised,
            borderRadius: BorderRadius.circular(QsRadius.chip),
            border: Border.all(color: selected ? t.brass : t.lineStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: selected ? t.onPrimary : t.inkSoft),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: QsType.micro(t).copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: selected ? t.onPrimary : t.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Question-card silhouettes while generation runs (static under reduced
/// motion, through the shared shimmer).
class _GeneratingSkeleton extends StatelessWidget {
  const _GeneratingSkeleton();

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

class _AiErrorBox extends StatelessWidget {
  const _AiErrorBox({required this.message});

  final String message;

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
            child: Text(
              message,
              style: QsType.small(t).copyWith(
                color: t.brick,
                fontWeight: FontWeight.w800,
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The Cosmo composer's mode row: «تلقائي» plus the web's eight modes, and
/// the web-search toggle as its own stamped chip. One horizontal scroll, so
/// the composer never grows taller than a thumb's reach.
class CosmoModeBar extends StatefulWidget {
  const CosmoModeBar({
    super.key,
    required this.mode,
    required this.webSearch,
    required this.onModeChanged,
    required this.onWebSearchChanged,
  });

  /// Null is «تلقائي» (detected from the words, like the web).
  final CosmoMode? mode;
  final bool webSearch;
  final ValueChanged<CosmoMode?> onModeChanged;
  final ValueChanged<bool> onWebSearchChanged;

  @override
  State<CosmoModeBar> createState() => _CosmoModeBarState();
}

class _CosmoModeBarState extends State<CosmoModeBar> {
  final _scrollController = ScrollController();
  final _selectedKey = GlobalKey();

  static const _icons = {
    CosmoMode.instant: Icons.bolt_rounded,
    CosmoMode.thinking: Icons.psychology_rounded,
    CosmoMode.search: Icons.travel_explore_rounded,
    CosmoMode.deepResearch: Icons.menu_book_rounded,
    CosmoMode.study: Icons.school_rounded,
    CosmoMode.problemSolving: Icons.calculate_rounded,
    CosmoMode.creation: Icons.auto_awesome_rounded,
    CosmoMode.analysis: Icons.bar_chart_rounded,
  };

  @override
  void initState() {
    super.initState();
    // A remembered mode can sit past the fold of the row; bring it into
    // view so the composer shows the choice it will send with.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _selectedKey.currentContext;
      if (context != null) {
        Scrollable.ensureVisible(
          context,
          alignment: 0.5,
          duration: Duration.zero,
        );
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final mode = widget.mode;
    final webSearch = widget.webSearch;
    return SizedBox(
      height: 44,
      child: ListView(
        controller: _scrollController,
        scrollDirection: Axis.horizontal,
        children: [
          _ChoiceChip(
            key: mode == null ? _selectedKey : null,
            label: 'تلقائي',
            icon: Icons.auto_fix_high_rounded,
            selected: mode == null,
            onTap: () => widget.onModeChanged(null),
          ),
          for (final entry in CosmoMode.values) ...[
            const SizedBox(width: QsSpace.sm),
            _ChoiceChip(
              key: mode == entry ? _selectedKey : null,
              label: entry.labelAr,
              icon: _icons[entry],
              selected: mode == entry,
              onTap: () => widget.onModeChanged(entry),
            ),
          ],
          const SizedBox(width: QsSpace.md),
          Container(
            width: 1,
            margin: const EdgeInsets.symmetric(vertical: 8),
            color: t.lineStrong,
          ),
          const SizedBox(width: QsSpace.md),
          Semantics(
            toggled: webSearch,
            label: 'بحث الويب',
            child: _ChoiceChip(
              label: 'بحث الويب',
              icon: Icons.public_rounded,
              selected: webSearch,
              onTap: () => widget.onWebSearchChanged(!webSearch),
            ),
          ),
        ],
      ),
    );
  }
}

/// Explanations already fetched this session, keyed by the question and its
/// key, so reopening the review never pays for the same شرح twice.
final Map<String, String> _explanationCache = {};

/// Test seam: the cache is session state, so a test that drives the card
/// twice starts from a clean one.
void clearAiExplanationCache() => _explanationCache.clear();

String _explanationKey(String question, List<String> options, String correct) =>
    '$question\u0000${options.join('\u0001')}\u0000$correct';

/// «اشرح لي الإجابة» under one reviewed question. Only ever built in the
/// post-submit review, where the correct answer is already the member's to
/// see; the button, its loading skeleton and its retry live here, the
/// explanation is cached for the session.
class AiExplainCard extends StatefulWidget {
  const AiExplainCard({
    super.key,
    required this.questionText,
    required this.options,
    required this.correctAnswer,
    required this.explainer,
  });

  final String questionText;
  final List<String> options;
  final String correctAnswer;
  final QuestionExplainer explainer;

  @override
  State<AiExplainCard> createState() => _AiExplainCardState();
}

class _AiExplainCardState extends State<AiExplainCard> {
  String? _explanation;
  String? _error;
  bool _loading = false;

  String get _key => _explanationKey(
        widget.questionText,
        widget.options,
        widget.correctAnswer,
      );

  @override
  void initState() {
    super.initState();
    _explanation = _explanationCache[_key];
  }

  Future<void> _explain() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final text = await widget.explainer(
        questionText: widget.questionText,
        options: widget.options,
        correctAnswer: widget.correctAnswer,
      );
      _explanationCache[_key] = text;
      if (!mounted) return;
      setState(() {
        _explanation = text;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر جلب الشرح الآن. حاول مرة أخرى.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (_explanation != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(QsSpace.md),
        decoration: BoxDecoration(
          color: t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: t.brass.withValues(alpha: .55)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 16, color: t.accent),
                const SizedBox(width: 6),
                Text(
                  'شرح Cosmo',
                  style: QsType.micro(
                    t,
                  ).copyWith(fontSize: 12.5, fontWeight: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 6),
            QsBidiText(
              _explanation!,
              style: QsType.small(t).copyWith(color: t.ink, height: 1.7),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loading) ...[
          QsShimmer(
            delay: Duration.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: const [
                QsSkeleton(height: 16, radius: 8),
                SizedBox(height: 8),
                QsSkeleton(height: 16, width: 220, radius: 8),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.sm),
          Text('Cosmo بيكتب الشرح...', style: QsType.micro(t)),
          const SizedBox(height: QsSpace.sm),
        ],
        if (_error != null) ...[
          _AiErrorBox(message: _error!),
          const SizedBox(height: QsSpace.sm),
        ],
        QsGhostButton(
          label: _loading
              ? 'بيتم جلب الشرح...'
              : (_error != null
                  ? 'حاول جلب الشرح تاني'
                  : 'اشرح لي الإجابة بالذكاء الاصطناعي'),
          icon: _loading ? null : Icons.auto_awesome_rounded,
          onPressed: _loading ? null : _explain,
        ),
      ],
    );
  }
}
