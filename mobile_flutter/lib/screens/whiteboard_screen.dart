// Native whiteboard lesson screen: generate a lesson from a topic and watch it
// drawn step by step with the explanation typed on the board. The Flutter port
// of the web whiteboard player (no webview).
//
// Phase 3 chrome: paper sheet, stamped composer/history cards, brass-framed
// board, token transport and ask bar. The painting engine, lesson generation
// and canvas logic are untouched.
import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../widgets/whiteboard_lock.dart';
import '../design/qs_motion.dart';
import '../whiteboard/whiteboard_models.dart';
import '../whiteboard/whiteboard_stickers.dart';
import '../whiteboard/whiteboard_painter.dart';
import '../whiteboard/whiteboard_service.dart';
import '../whiteboard/whiteboard_library.dart';

class WhiteboardScreen extends StatefulWidget {
  const WhiteboardScreen({
    super.key,
    this.initialLesson,
    this.enableAudio = true,
    this.initialStepMs = 0,
    this.repository,
    this.onSubscribe,
  });

  /// Used for one thing only: asking the server which plan this account has.
  /// The whiteboard is Gold and Diamond on the web, verified from the account
  /// row, and the app reads the same answer so the two cannot disagree.
  final QuizSpaceRepository? repository;

  /// Opens the plans. The shell passes its own billing door.
  final VoidCallback? onSubscribe;

  /// Opens straight into the player with this lesson instead of generating
  /// one. Used by the capture harness and tests, where there is no network.
  final WhiteboardLesson? initialLesson;

  /// False keeps the teacher-voice player out of the widget tree, which the
  /// widget-test renderer cannot host (no platform channels there).
  final bool enableAudio;

  /// Milliseconds into the first step the player opens at. Used by the capture
  /// harness so a still can show the board mid-drawing instead of blank.
  final double initialStepMs;

  @override
  State<WhiteboardScreen> createState() => _WhiteboardScreenState();
}

class _WhiteboardScreenState extends State<WhiteboardScreen> {
  final _topicCtrl = TextEditingController();
  WhiteboardLesson? _lesson;
  bool _generating = false;
  bool _composerOpen = true;
  String? _error;

  int _stepIndex = 0;
  bool _playing = false;
  double _tInStep = 0; // ms into the current step

  /// Mirror of [_tInStep] for the board alone. The 50ms ticker used to
  /// setState the whole screen — composer, saved-lessons tile, slider,
  /// ask bar — twenty times a second just to advance the drawing.
  /// Now only the CustomPaint listens; step changes still setState.
  final ValueNotifier<double> _tNotifier = ValueNotifier<double>(0);
  Timer? _ticker;
  DateTime _tickStarted = DateTime.now();

  // Teacher voice (Munsit via the worker); silent reading when unavailable.
  late final AudioPlayer? _player = widget.enableAudio ? AudioPlayer() : null;
  final Map<int, double> _audioMs = {};
  int _ttsCharsUsed = 0;
  static const _ttsCharBudget = 2000;
  int _ttsToken = 0;

  /// null while the server is being asked; false means the locked view.
  bool? _planAllowed;

  // Sticker art preloaded for the current lesson (name -> picture, null = unavailable).
  final Map<String, PictureInfo?> _stickerPics = {};
  int _stickerVersion = 0;

  /// Bumped on every lesson switch so a slow sticker preload (or a
  /// generation) from the previous lesson cannot land in the new
  /// lesson's cleared maps / yank the user off the lesson they opened.
  int _lessonSwitchToken = 0;

  /// Sticker loads in flight, by name -> the switch token that
  /// started them, so overlapping preloads don't fetch twice.
  final Map<String, int> _stickersLoading = {};

  // Pan/zoom on the board + mid-lesson questions.
  final TransformationController _boardZoom = TransformationController();
  final TextEditingController _askCtrl = TextEditingController();
  bool _asking = false;
  String? _askError;

  // Per-account lesson history: fast local cache, reconciled with the server library.
  List<WhiteboardLesson> _saved = [];

  @override
  void initState() {
    super.initState();
    _loadPlanAccess();
    if (widget.initialLesson != null) {
      _lesson = widget.initialLesson;
      _tInStep = widget.initialStepMs;
      _tNotifier.value = _tInStep;
      return;
    }
    _loadHistory();
  }

  /// The account's plan, from the server's own membership answer — the same
  /// row the worker reads before it generates a lesson. No local flag, no
  /// remembered choice: a downgrade or an expiry locks the board on the next
  /// open, and a member who cannot be asked keeps the board rather than losing
  /// it to a network failure.
  Future<void> _loadPlanAccess() async {
    final repository = widget.repository;
    if (repository == null) {
      // No server to ask (the capture harness, tests): the screen behaves as
      // it always has.
      if (mounted) setState(() => _planAllowed = true);
      return;
    }
    try {
      final status = await repository.loadMembershipStatus();
      if (!mounted) return;
      setState(() => _planAllowed = status?.hasGoldOrDiamondAccess ?? true);
    } catch (_) {
      // The answer did not arrive: do not lock a member out on a failed read.
      if (mounted) setState(() => _planAllowed = true);
    }
  }

  Future<void> _loadHistory() async {
    final local = await WhiteboardLibrary.loadSaved();
    if (mounted) setState(() => _saved = local);
    // Reconcile with the server in the background; null = offline or migration pending.
    final merged = await WhiteboardLibrary.syncFromServer();
    if (mounted && merged != null) setState(() => _saved = merged);
  }

  /// Load a saved lesson into the player (same state reset as a fresh generation).
  void _openLesson(WhiteboardLesson lesson) {
    _ticker?.cancel();
    _ttsToken++;
    _lessonSwitchToken++;
    _stopPlayer();
    setState(() {
      _lesson = lesson;
      _stepIndex = 0;
      _tInStep = _duration;
      _playing = false;
      _audioMs.clear();
      _ttsCharsUsed = 0;
      _ttsCache.clear();
      _stickerPics.clear();
    });
    _tNotifier.value = _tInStep;
    _preloadStickers(lesson);
  }

  void _stopPlayer() {
    final player = _player;
    if (player != null) unawaited(player.stop().catchError((_) {}));
  }

  Future<void> _deleteSaved(String id) async {
    final next = await WhiteboardLibrary.removeLocal(id);
    if (mounted) setState(() => _saved = next);
    unawaited(WhiteboardLibraryApi.deleteLesson(id));
  }

  /// Load the sticker SVGs the lesson uses, once each, then repaint.
  /// Loads run in parallel (they used to queue behind each other) and
  /// a load that finishes after a lesson switch is dropped instead of
  /// leaking into the new lesson's map.
  Future<void> _preloadStickers(WhiteboardLesson lesson) async {
    final token = _lessonSwitchToken;
    final names = <String>{};
    for (final s in lesson.steps) {
      for (final n in s.nodes) {
        final name = n.name;
        if (n.type != 'sticker' || name == null) continue;
        if (_stickerPics.containsKey(name)) continue;
        if (_stickersLoading[name] == token) continue;
        names.add(name);
      }
    }
    if (names.isEmpty) return;
    for (final name in names) {
      _stickersLoading[name] = token;
    }
    var changed = false;
    await Future.wait([
      for (final name in names)
        () async {
          final file = kStickerFiles[name];
          PictureInfo? info;
          if (file != null) {
            try {
              info = await vg.loadPicture(
                  SvgAssetLoader('assets/whiteboard/stickers/$file'), null);
            } catch (_) {
              info = null;
            }
          }
          if (_stickersLoading[name] == token) _stickersLoading.remove(name);
          if (token != _lessonSwitchToken) return;
          _stickerPics[name] = info;
          changed = true;
        }(),
    ]);
    if (changed && mounted && token == _lessonSwitchToken) {
      setState(() => _stickerVersion++);
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _ttsToken++;
    _lessonSwitchToken++;
    _tNotifier.dispose();
    _player?.dispose();
    _topicCtrl.dispose();
    _askCtrl.dispose();
    _boardZoom.dispose();
    super.dispose();
  }

  LessonStep get _step => _lesson!.steps[_stepIndex];
  double get _duration {
    final estimate = stepDurationMs(_step, 1);
    final audio = _audioMs[_stepIndex];
    return audio != null && audio > estimate ? audio : estimate;
  }

  /// Per-step clip cache: the next step's audio is fetched while the current one
  /// plays, so the voice starts with the step instead of seconds into it.
  final Map<int, Future<List<int>?>> _ttsCache = {};

  Future<List<int>?> _stepClip(int index) {
    final lesson = _lesson;
    if (lesson == null || index < 0 || index >= lesson.steps.length) return Future.value(null);
    final cached = _ttsCache[index];
    if (cached != null) return cached;
    final step = lesson.steps[index];
    final lang = step.lang ?? lesson.lang;
    if (lang != 'ar') return Future.value(null); // native v1 speaks Arabic narration only
    final text = step.narration;
    if (_ttsCharsUsed + text.length > _ttsCharBudget) return Future.value(null);
    _ttsCharsUsed += text.length;
    final future = WhiteboardService.fetchTts(text, voice: index.isEven ? 'boy' : 'girl');
    _ttsCache[index] = future;
    return future;
  }

  /// Fetch and play the teacher clip for the step; extends the step so speech is never cut.
  Future<void> _speakStep(int index) async {
    if (_lesson == null || _player == null) return;
    final token = ++_ttsToken;
    final bytes = await _stepClip(index);
    // Warm the next step's clip while this one plays.
    unawaited(_stepClip(index + 1));
    if (!mounted || bytes == null || token != _ttsToken) return;
    try {
      await _player.stop();
      if (!mounted || token != _ttsToken) return;
      await _player.setSource(BytesSource(Uint8List.fromList(bytes)));
      if (!mounted || token != _ttsToken) return;
      final d = await _player.getDuration();
      if (d != null && mounted && token == _ttsToken) {
        setState(() => _audioMs[index] = d.inMilliseconds.toDouble());
      }
      if (mounted && _playing && token == _ttsToken) await _player.resume();
    } catch (_) {
      // Silent board reading remains the fallback.
    }
  }

  List<LessonStep>? _carriedCache;
  (int, int, int)? _carriedKey;

  /// Steps carried into the current one, memoised: this used to be
  /// rebuilt (with O(n) insert(0) per step) on every build, and the
  /// fresh list also defeated the painter's shouldRepaint check.
  List<LessonStep> get _carried {
    final lesson = _lesson!;
    final key = (identityHashCode(lesson), lesson.steps.length, _stepIndex);
    if (_carriedKey == key && _carriedCache != null) return _carriedCache!;
    final out = <LessonStep>[];
    for (var i = _stepIndex; i > 0 && (lesson.steps[i].continues ?? false); i--) {
      out.add(lesson.steps[i - 1]);
    }
    final result = out.reversed.toList(growable: false);
    _carriedKey = key;
    _carriedCache = result;
    return result;
  }

  Future<void> _generate() async {
    final topic = _topicCtrl.text.trim();
    if (topic.length < 3 || _generating) return;
    setState(() {
      _generating = true;
      _error = null;
    });
    final switchAtStart = _lessonSwitchToken;
    try {
      final lesson = await WhiteboardService.generateLesson(topic);
      if (!mounted) return;
      // The user opened a saved lesson while this generated: keep the
      // new lesson in the library below, but don't yank them off the
      // lesson they are reading.
      if (switchAtStart == _lessonSwitchToken) {
        _lessonSwitchToken++;
        setState(() {
          _lesson = lesson;
          _stepIndex = 0;
          _tInStep = 0;
          _playing = false;
          _audioMs.clear();
          _ttsCharsUsed = 0;
          _ttsCache.clear();
          _stickerPics.clear();
        });
        _tNotifier.value = 0;
        _preloadStickers(lesson);
        unawaited(_stepClip(0));
        unawaited(_stepClip(1));
      }
      // History: every generated lesson lands in the account's library (cache + server).
      final saved = await WhiteboardLibrary.saveLocal(lesson);
      if (mounted) setState(() => _saved = saved);
      unawaited(WhiteboardLibraryApi.saveLesson(lesson));
    } on WhiteboardPlanRequired {
      // The server refused the plan: show the board behind glass, not an error.
      if (!mounted) return;
      setState(() {
        _planAllowed = false;
        _generating = false;
      });
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('HttpException: ', ''));
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  void _setPlaying(bool play) {
    _ticker?.cancel();
    _ticker = null;
    if (!play) {
      _ttsToken++;
      final player = _player;
      if (player != null) unawaited(player.pause().catchError((_) {}));
    }
    if (play) {
      _speakStep(_stepIndex);
      _tickStarted = DateTime.now();
      _ticker = Timer.periodic(const Duration(milliseconds: 50), (_) {
        final lesson = _lesson;
        if (!mounted || lesson == null) {
          _ticker?.cancel();
          _ticker = null;
          return;
        }
        final now = DateTime.now();
        _tInStep += now.difference(_tickStarted).inMilliseconds.toDouble();
        _tickStarted = now;
        if (_tInStep >= _duration) {
          if (_stepIndex < lesson.steps.length - 1) {
            setState(() {
              _stepIndex += 1;
              _tInStep = 0;
            });
            _tNotifier.value = 0;
            _speakStep(_stepIndex);
          } else {
            _tInStep = _duration;
            _tNotifier.value = _tInStep;
            _setPlaying(false);
          }
        } else {
          // Board only: no whole-screen rebuild for a drawing tick.
          _tNotifier.value = _tInStep;
        }
      });
    }
    if (mounted) setState(() => _playing = play);
  }

  /// Send the learner's question to the worker; insert the returned branch step
  /// right after the current one and show it, like the web player.
  Future<void> _ask([String? preset]) async {
    final lesson = _lesson;
    final question = (preset ?? _askCtrl.text).trim();
    if (lesson == null || question.length < 2 || _asking) return;
    setState(() {
      _asking = true;
      _askError = null;
    });
    final askedIndex = _stepIndex;
    try {
      final branch = await WhiteboardService.askFollowup(
        question: question,
        lang: _step.lang ?? lesson.lang,
        lessonTitle: lesson.title,
        step: _step,
      );
      // Another lesson is open now: inserting here would move the
      // wrong lesson's step index and stop its playback.
      if (!mounted || _lesson != lesson) return;
      final stillOnAskedStep = _stepIndex == askedIndex;
      if (stillOnAskedStep) {
        _ticker?.cancel();
        _ttsToken++;
        _stopPlayer();
      }
      setState(() {
        lesson.steps.insert(askedIndex + 1, branch);
        _askCtrl.clear();
        // Every step after the insert shifts by one, so index-keyed
        // voice clips/durations would play the wrong narration.
        _ttsCache.clear();
        _audioMs.clear();
        if (stillOnAskedStep) {
          _stepIndex = askedIndex + 1;
          _tInStep = 0;
          _playing = false;
        }
      });
      if (stillOnAskedStep) _tNotifier.value = 0;
      _preloadStickers(lesson);
      // Warm the inserted branch step and the one after it.
      unawaited(_stepClip(askedIndex + 1));
      unawaited(_stepClip(askedIndex + 2));
    } catch (e) {
      if (!mounted) return;
      setState(() => _askError = e.toString().replaceFirst('HttpException: ', ''));
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  void _goTo(int index) {
    final lesson = _lesson;
    if (lesson == null) return;
    final target = index.clamp(0, lesson.steps.length - 1);
    // The slider fires onChanged repeatedly for the same step while
    // dragging; re-stopping the voice and rebuilding for it is waste.
    if (target == _stepIndex && !_playing && _tInStep >= _duration) return;
    _ticker?.cancel();
    _ttsToken++;
    _stopPlayer();
    setState(() {
      _stepIndex = target;
      _tInStep = _duration; // paused steps render fully drawn, like the web player
      _playing = false;
    });
    _tNotifier.value = _tInStep;
  }

  @override
  Widget build(BuildContext context) {
    final lesson = _lesson;
    final t = context.qs;
    if (_planAllowed == false) {
      return QsPaper(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(QsSpace.page),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('السبورة الذكية', style: QsType.hero(t).copyWith(fontSize: 24)),
              const SizedBox(height: QsSpace.sm),
              Text(
                'دروس السبورة متاحة في الباقتين الذهبية والماسية. اللي وراك ده درس حقيقي على السبورة.',
                style: QsType.body(t).copyWith(color: t.inkSoft),
              ),
              const SizedBox(height: QsSpace.md),
              SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.62,
                child: WhiteboardLockedView(onSubscribe: widget.onSubscribe),
              ),
            ],
          ),
        ),
      );
    }
    return QsPaper(
      child: Directionality(
      textDirection: TextDirection.rtl,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(QsSpace.page),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The web keeps the topic composer on the page while a lesson is
            // playing, inside a card the user can collapse (إخفاء / افتح).
            QsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const QsIconTile(icon: Icons.edit_note_rounded),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(child: Text('درس جديد على السبورة', style: QsType.cardTitle(t))),
                      QsPressable(
                        borderRadius: 999,
                        minHitSize: 44,
                        semanticLabel: _composerOpen ? 'إخفاء' : 'افتح',
                        onTap: () => setState(() => _composerOpen = !_composerOpen),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _composerOpen ? 'إخفاء' : 'افتح',
                                style: QsType.small(t).copyWith(color: t.accent, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(width: 2),
                              AnimatedRotation(
                                turns: _composerOpen ? 0.5 : 0,
                                duration: qsReduceMotion(context)
                                    ? Duration.zero
                                    : QsMotion.press,
                                child: Icon(Icons.expand_more_rounded,
                                    size: 18, color: t.accent),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_composerOpen) ...[
                    const SizedBox(height: QsSpace.sm),
                    TextField(
                      controller: _topicCtrl,
                      decoration: const InputDecoration(hintText: 'اكتب موضوع الدرس (مثال: جمع الكسور)'),
                      onSubmitted: (_) => _generate(),
                    ),
                    const SizedBox(height: QsSpace.sm),
                    QsPrimaryButton(
                      label: _generating ? 'بيولّد…' : 'ولّد الدرس',
                      icon: _generating ? null : Icons.auto_awesome_rounded,
                      busy: _generating,
                      onPressed: _generating ? null : () => _generate(),
                    ),
                  ],
                ],
              ),
            ),
            if (_saved.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: QsSpace.sm),
                child: QsCard(
                  padding: EdgeInsets.zero,
                  child: ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    leading: const QsIconTile(
                        icon: Icons.history_edu_rounded, size: 38),
                    title: Text('دروسي (${_saved.length})',
                        style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                    subtitle: Text('ولّدتها قبل كده — افتحها في أي وقت',
                        style: QsType.micro(t)),
                    children: [
                      for (final saved in _saved)
                        ListTile(
                          minTileHeight: 56,
                          leading: Icon(Icons.play_circle_outline_rounded,
                              color: t.accent),
                          title: Text(saved.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: QsType.body(t)
                                  .copyWith(fontWeight: FontWeight.w700)),
                          subtitle: Text('${saved.steps.length} خطوات',
                              style: QsType.micro(t)),
                          trailing: IconButton(
                            icon: Icon(Icons.delete_outline_rounded,
                                size: 20, color: t.brick),
                            tooltip: 'احذف الدرس',
                            onPressed: () => _deleteSaved(saved.id),
                          ),
                          onTap: () => _openLesson(saved),
                        ),
                    ],
                  ),
                ),
              ),
            if (_generating)
              Padding(
                padding: const EdgeInsets.only(top: QsSpace.md),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: t.accent),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Flexible(
                      child: Text('التوليد يستغرق دقيقة إلى دقيقتين…',
                          style: QsType.small(t)),
                    ),
                  ],
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: QsSpace.md),
                child: QsErrorState(
                  title: 'الدرس ما اتولّدش',
                  body: _error!,
                  onRetry: _generate,
                  retrying: _generating,
                ),
              ),
            if (lesson != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  QsPill(
                      label:
                          'خطوة ${_stepIndex + 1} من ${lesson.steps.length}'),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Text(
                      _step.title ?? lesson.title,
                      style: QsType.cardTitle(t),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              AspectRatio(
                aspectRatio: lesson.canvasW / lesson.canvasH,
                child: Container(
                  decoration: BoxDecoration(
                    // The board stays light paper in both themes: the
                    // painter draws dark ink on it, so in dark mode it is
                    // a lit board framed in brass on the dark sheet.
                    color: QsTokens.light.paperRaised,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: t.brass, width: 1.5),
                    boxShadow: t.hardShadow(),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: GestureDetector(
                    // The controller is itself listenable; setState here
                    // rebuilt the whole screen for a zoom reset.
                    onDoubleTap: () => _boardZoom.value = Matrix4.identity(),
                    child: InteractiveViewer(
                      transformationController: _boardZoom,
                      minScale: 1,
                      maxScale: 4,
                      child: RepaintBoundary(
                        child: ValueListenableBuilder<double>(
                          valueListenable: _tNotifier,
                          builder: (context, tInStep, _) => CustomPaint(
                            painter: WhiteboardPainter(
                              lesson: lesson,
                              step: _step,
                              carried: _carried,
                              tInStepMs: tInStep,
                              durationMs: _duration,
                              stickerPictures: _stickerPics,
                              stickerVersion: _stickerVersion,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text('اسحب بإصبعين للتكبير، وانقر مرتين للعودة.', textAlign: TextAlign.center, style: QsType.micro(t).copyWith(color: t.inkFaint)),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    onPressed: _stepIndex > 0 ? () => _goTo(_stepIndex - 1) : null,
                    icon: const Icon(Icons.skip_next_rounded),
                    tooltip: 'السابقة',
                    color: t.ink,
                    disabledColor: t.inkFaint.withValues(alpha: .45),
                  ),
                  QsPrimaryButton(
                    label: _playing ? 'إيقاف' : 'تشغيل',
                    icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    height: 48,
                    expand: false,
                    onPressed: () => _setPlaying(!_playing),
                  ),
                  IconButton(
                    onPressed: _stepIndex < lesson.steps.length - 1 ? () => _goTo(_stepIndex + 1) : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                    tooltip: 'التالية',
                    color: t.ink,
                    disabledColor: t.inkFaint.withValues(alpha: .45),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: t.brass,
                  inactiveTrackColor: t.lineStrong,
                  thumbColor: t.primaryFill,
                  overlayColor: t.brass.withValues(alpha: .16),
                ),
                child: Slider(
                  value: _stepIndex.toDouble(),
                  min: 0,
                  max: (lesson.steps.length - 1).toDouble(),
                  divisions: lesson.steps.length > 1 ? lesson.steps.length - 1 : 1,
                  onChanged: (v) => _goTo(v.round()),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _askCtrl,
                      decoration: const InputDecoration(
                        hintText: 'عندك سؤال؟ اكتبه والمعلّم يجاوب على نفس السبورة',
                        prefixIcon: Icon(Icons.help_outline_rounded),
                      ),
                      onSubmitted: (_) => _ask(),
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  QsPressable(
                    borderRadius: 999,
                    semanticLabel: 'اسأل المعلّم',
                    onTap: _asking ? null : () => _ask(),
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: _asking ? t.paperDeep : t.primaryFill,
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: _asking ? t.lineStrong : t.brass),
                        boxShadow:
                            _asking ? null : t.hardShadow(dx: 2, dy: 2),
                      ),
                      child: _asking
                          ? Padding(
                              padding: const EdgeInsets.all(14),
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: t.inkSoft),
                            )
                          : Icon(Icons.send_rounded,
                              color: t.onPrimary, size: 21),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final chip in const ['أعد الشرح ببساطة', 'مثال آخر', 'لخصها'])
                    _AskChip(label: chip, onTap: _asking ? null : () => _ask(chip)),
                ],
              ),
              if (_askError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_askError!, style: QsType.micro(t).copyWith(color: t.brick)),
                ),
              const SizedBox(height: 4),
              Text(
                'الخطوة ${_stepIndex + 1} / ${lesson.steps.length} — الصوت بمعلّم ${qsIsolate('Munsit')} عند توفر الرصيد.',
                textAlign: TextAlign.center,
                style: QsType.micro(t).copyWith(color: t.inkFaint),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }
}

/// Suggestion pill under the ask bar: a stamped paper chip, at least
/// 44dp tall, instead of a Material ActionChip.
class _AskChip extends StatelessWidget {
  const _AskChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.chip,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding:
            const EdgeInsets.symmetric(horizontal: QsSpace.md, vertical: 8),
        decoration: BoxDecoration(
          color: t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.chip),
          border: Border.all(color: t.lineStrong),
          boxShadow: onTap == null ? null : t.hardShadow(dx: 2, dy: 2),
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            label,
            style: QsType.small(t)
                .copyWith(color: t.ink, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}
