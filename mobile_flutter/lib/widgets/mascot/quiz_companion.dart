import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../design/qs_motion.dart';
import '../../design/qs_tokens.dart';
import 'mascot_video_options.dart';
import 'quiz_companion_phase.dart';

export 'quiz_companion_phase.dart';

/// كوزمو في لاعب الاختبار، نسخة الأبلكيشن من نفس سلوك الويب.
///
/// دايرة أفاتار زي كل ظهور لكوزمو: مات دافي حوالين نافذة بيضة دائرية،
/// والفيديو/الصورة جوّاها على النافذة البيضة — خلفية الكليب بيضة
/// صريحة، فالنتيجة صورة مؤطّرة مش مربع أبيض ملزوق على الكارت، وده
/// اللي بيخليها مقبولة في الوضع الليلي كمان. حلقة الدايرة بتتلوّن
/// بحالة المرحلة (نحاسي/أخضر/طوبي).
///
/// الحركة كلها متحسوبة من الوقت الحقيقي: [QuizCompanionTiming] بتقرا الفرق
/// بين دلوقتي ولحظة الاختيار، والتايمر هنا للرسم بس — لو فريم اتأخر أو
/// التطبيق راح في الخلفية، المرحلة بتتطلع صح.
class QuizCompanion extends StatefulWidget {
  const QuizCompanion({
    super.key,
    required this.outcome,
    this.pickedAt,
    this.questionKey = 0,
    this.pickLabel,
    this.streak = false,
    this.size = 92,
  });

  /// نتيجة السؤال زي ما الشاشة حسبتها (لسه بيحقق/صح/غلط/تعذّر/اتسجّل).
  final QuizCompanionOutcome outcome;

  /// لحظة ما المستخدم اختار، بالساعة الحقيقية. null = مفيش اختيار في
  /// الجلسة دي، فكوزمو بيشتغل أو بيعرض حكم محفوظ.
  final DateTime? pickedAt;

  /// رقم السؤال: بيولّد إيقاع شغل مختلف لكل سؤال.
  final int questionKey;

  /// حرف الاختيار اللي المستخدم اختاره، بيظهر على ورقة التحليل.
  final String? pickLabel;

  /// سلسلة إجابات صح: رشّة احتفال أكبر شوية.
  final bool streak;

  /// عرض البطاقة بالنقاط.
  final double size;

  @override
  State<QuizCompanion> createState() => _QuizCompanionState();
}

class _QuizCompanionState extends State<QuizCompanion> {
  static const _workingClip = 'assets/mascot/videos/working.mp4';
  static const _workingPoster = 'assets/mascot/working-poster.webp';

  Timer? _frames;
  DateTime? _phaseStartedAt;
  QuizCompanionPhase _phase = QuizCompanionPhase.working;
  VideoPlayerController? _video;
  bool _videoReady = false;
  bool _reduceMotion = false;

  /// الدايرة قطرها [size]؛ صف الحالة في الاختبار متمركز عموديًا
  /// فالارتفاع الزيادة عن البطاقة العرضية القديمة ما بيزقّش السؤال.
  double get _height => widget.size;

  Duration get _phaseElapsed =>
      DateTime.now().difference(_phaseStartedAt ?? DateTime.now());

  @override
  void initState() {
    super.initState();
    _phase = _phaseNow();
    _phaseStartedAt = DateTime.now();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = qsReduceMotion(context);
    if (reduce != _reduceMotion) {
      _reduceMotion = reduce;
      if (reduce) _video?.pause();
    }
    // الفيديو بيبدأ بعد ما نعرف إعداد تقليل الحركة، ومش بنعمله أصلاً لو
    // الحركة مقلّلة — الصورة هي اللي بتفضل.
    if (!_reduceMotion && _video == null) _startVideo();
    _syncFrames();
  }

  @override
  void didUpdateWidget(covariant QuizCompanion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.questionKey != widget.questionKey) {
      // سؤال جديد: كوزمو بيرجع للشغل من الأول. الكنترولر نفسه بيعيش
      // عبر الأسئلة (الشاشة ما بقتش تعيد بناء الودجت لكل سؤال)، فلو
      // السؤال الجديد مرحلته مش شغل — رجوع لسؤال متجاوب مثلًا — لازم
      // نوقف الفيديو هنا، وإلا يفضل يفكّ تشفير ورا الصورة الثابتة.
      _phaseStartedAt = DateTime.now();
      _phase = _phaseNow();
      if (_phase == QuizCompanionPhase.working) {
        _playVideo();
      } else {
        _video?.pause();
      }
    } else {
      final next = _phaseNow();
      if (next != _phase) _enter(next);
    }
    _syncFrames();
  }

  @override
  void dispose() {
    _frames?.cancel();
    _video?.dispose();
    super.dispose();
  }

  QuizCompanionPhase _phaseNow() => QuizCompanionTiming.phaseFor(
    sincePick: widget.pickedAt == null
        ? null
        : DateTime.now().difference(widget.pickedAt!),
    outcome: widget.outcome,
  );

  /// الرسم محتاج فريمات طول ما كوزمو شغال أو بيحلّل، وفي أول 700ms من
  /// رد الفعل (نبضة/هزّة واحدة). غير كده التايمر بيقف.
  bool get _needsFrames {
    if (_reduceMotion) return false;
    if (_phase == QuizCompanionPhase.working ||
        _phase == QuizCompanionPhase.analysing) {
      return true;
    }
    return _phaseElapsed < const Duration(milliseconds: 700);
  }

  void _syncFrames() {
    final needed = _needsFrames;
    if (needed && _frames == null) {
      _frames = Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _onFrame(),
      );
    } else if (!needed && _frames != null) {
      _frames!.cancel();
      _frames = null;
    }
  }

  void _onFrame() {
    if (!mounted) return;
    final next = _phaseNow();
    if (next != _phase) {
      _enter(next);
    } else {
      setState(() {});
    }
    _syncFrames();
  }

  void _enter(QuizCompanionPhase next) {
    _phase = next;
    _phaseStartedAt = DateTime.now();
    if (next == QuizCompanionPhase.working) {
      _playVideo();
    } else {
      // الوقوف فوري: مش بنستنى أي مؤقّت.
      _video?.pause();
    }
    if (mounted) setState(() {});
  }

  void _playVideo() {
    final video = _video;
    if (video == null || !_videoReady || _reduceMotion) return;
    if (!video.value.isPlaying) video.play();
  }

  Future<void> _startVideo() async {
    if (_reduceMotion) return;
    try {
      // كليب صامت: من غير تركيز صوت، فموسيقى الخلفية (حتى من تطبيق تاني)
      // ما تتوقفش لما الاختبار يتفتح. السبب بالتفصيل في mascot_video_options.
      final controller = VideoPlayerController.asset(
        _workingClip,
        videoPlayerOptions: qsSilentVideoOptions(),
      );
      _video = controller;
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      await controller.setLooping(true);
      await controller.setVolume(0);
      if (_phase == QuizCompanionPhase.working) await controller.play();
      setState(() => _videoReady = true);
    } catch (_) {
      // من غير فيديو البطاقة بتفضل على صورة الكليب الأول، ومفيش كسر.
      if (mounted) setState(() => _videoReady = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final phase = _phase;
    final elapsed = _phaseElapsed;

    final matColors = t.isDark
        ? const [Color(0xFF123331), Color(0xFF0A2220)]
        : const [Color(0xFFFDF3E4), Color(0xFFF6E6CF)];
    final ring = switch (phase) {
      QuizCompanionPhase.working => t.brass.withValues(alpha: .22),
      QuizCompanionPhase.stopped => t.brass.withValues(alpha: .45),
      QuizCompanionPhase.analysing => const Color(
        0xFFD97706,
      ).withValues(alpha: .55),
      QuizCompanionPhase.resting => t.brass.withValues(alpha: .16),
      QuizCompanionPhase.right => t.success.withValues(alpha: .65),
      QuizCompanionPhase.wrong => t.brick.withValues(alpha: .5),
      QuizCompanionPhase.failed => const Color(
        0xFFD97706,
      ).withValues(alpha: .55),
    };

    return Semantics(
      label: _semanticsLabel(phase),
      child: SizedBox(
        width: widget.size,
        height: _height,
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: matColors,
            ),
            border: Border.all(color: ring, width: 2),
            boxShadow: [
              BoxShadow(
                color: t.shadowHard.withValues(alpha: t.isDark ? .55 : .18),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          padding: const EdgeInsets.all(3),
          child: ClipOval(
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.white),
                _figure(t, phase, elapsed),
                _desk(),
                if (phase == QuizCompanionPhase.working) _dots(t, elapsed),
                if (phase == QuizCompanionPhase.analysing && !_reduceMotion)
                  _scan(phase, elapsed),
                if (phase == QuizCompanionPhase.analysing &&
                    (widget.pickLabel ?? '').isNotEmpty)
                  _chip(widget.pickLabel!),
                if (phase == QuizCompanionPhase.right) _burst(t, elapsed),
                if (phase == QuizCompanionPhase.right)
                  _mark(t, Icons.check_rounded),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _semanticsLabel(QuizCompanionPhase phase) => switch (phase) {
    QuizCompanionPhase.working => 'كوزمو بيحل معاك',
    QuizCompanionPhase.stopped => 'كوزمو وقف يبص على اختيارك',
    QuizCompanionPhase.analysing => 'كوزمو بيراجع اختيارك',
    QuizCompanionPhase.resting => 'كوزمو مستني السؤال اللي بعده',
    QuizCompanionPhase.right => 'كوزمو فرحان إن الإجابة صح',
    QuizCompanionPhase.wrong => 'كوزمو زعلان إن الإجابة غلط',
    QuizCompanionPhase.failed => 'كوزمو مش عارف يتأكد من الإجابة',
  };

  Widget _figure(QsTokens t, QuizCompanionPhase phase, Duration elapsed) {
    final wantsVideo = phase == QuizCompanionPhase.working ||
        phase == QuizCompanionPhase.stopped;
    // وقت الشغل بنعرض فريم الكليب الأول كبوستر لحد ما الفيديو يجهز، عشان
    // مايبقاش فيه قفزة من وضعية التفكير لوضعية اللابتوب.
    final still = wantsVideo
        ? _workingPoster
        : switch (phase) {
            QuizCompanionPhase.resting => 'assets/mascot/idle.webp',
            QuizCompanionPhase.right => 'assets/mascot/celebrate.webp',
            QuizCompanionPhase.wrong => 'assets/mascot/wrong.webp',
            QuizCompanionPhase.failed => 'assets/mascot/error.webp',
            _ => 'assets/mascot/thinking.webp',
          };

    var scale = 1.0;
    var dx = 0.0;
    if (!_reduceMotion) {
      final ms = elapsed.inMilliseconds;
      if (phase == QuizCompanionPhase.right && ms < 560) {
        // نبضة تصفيق واحدة، مش تذبذب دايم.
        scale = 1 + .045 * math.sin(math.pi * ms / 560);
      } else if (phase == QuizCompanionPhase.wrong && ms < 380) {
        // هزّة الغلط: تذبذبتين وبس.
        dx = 2.2 * math.sin(ms / 380 * math.pi * 3);
      }
    }

    final figure = wantsVideo && _videoReady && !_reduceMotion
        ? _videoFigure()
        : _stillFigure(still, poster: wantsVideo);

    return Transform.translate(
      offset: Offset(dx, phase == QuizCompanionPhase.wrong ? _height * .02 : 0),
      child: Transform.scale(
        scale: scale,
        alignment: Alignment.bottomCenter,
        child: figure,
      ),
    );
  }

  Widget _stillFigure(String asset, {required bool poster}) {
    if (poster) {
      // بوستر الكليب مربع أصلاً: cover من غير تشويه.
      return ClipRect(
        child: Transform.scale(
          scale: 1.04,
          alignment: Alignment.topCenter,
          child: Image.asset(
            asset,
            // 480px poster in a ~92dp disc: decode at display size.
            cacheWidth:
                (widget.size * MediaQuery.devicePixelRatioOf(context))
                    .ceil(),
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
          ),
        ),
      );
    }
    // صور الحالات 640×800: نفس عرض BEFORE في CosmoMascot — الشخصية
    // كاملة جوّه الدايرة بارتفاع 92% من القطر وبنسبة الأبعاد الأصلية.
    final bustHeight = widget.size * 0.92;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: widget.size * .04,
          left: (widget.size - bustHeight * 640 / 800) / 2,
          child: Image.asset(
            asset,
            width: bustHeight * 640 / 800,
            height: bustHeight,
            // 640x800 artwork at bust width, not full decode.
            cacheWidth: (bustHeight *
                    640 /
                    800 *
                    MediaQuery.devicePixelRatioOf(context))
                .ceil(),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
          ),
        ),
      ],
    );
  }

  Widget _videoFigure() {
    final video = _video!;
    final size = video.value.size;
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        alignment: Alignment.center,
        child: SizedBox(
          width: size.width == 0 ? 480 : size.width,
          height: size.height == 0 ? 480 : size.height,
          child: VideoPlayer(video),
        ),
      ),
    );
  }

  Widget _desk() => Positioned(
    left: -6,
    right: -6,
    bottom: 0,
    height: widget.size * .15,
    child: const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFEFD9B9), Color(0xFFE4C8A1)],
        ),
      ),
    ),
  );

  Widget _dots(QsTokens t, Duration elapsed) {
    final active = (elapsed.inMilliseconds ~/ 420) % 3;
    final dot = widget.size * .045;
    return Positioned(
      left: 0,
      right: 0,
      bottom: widget.size * .08,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < 3; i++)
            Container(
              width: dot,
              height: dot,
              margin: EdgeInsets.symmetric(horizontal: dot * .35),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: t.primaryFill.withValues(alpha: i == active ? 1 : .22),
              ),
            ),
        ],
      ),
    );
  }

  Widget _scan(QuizCompanionPhase phase, Duration elapsed) {
    final pass = 1700.0;
    final ms = elapsed.inMilliseconds.toDouble();
    final progress = ms < pass * 2 ? (ms % pass) / pass : .5;
    final band = widget.size * .26;
    return Positioned(
      left: 0,
      right: 0,
      top: progress * (_height - band),
      height: band,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0xFFF59E0B).withValues(alpha: 0),
                const Color(0xFFF59E0B).withValues(alpha: .32),
                const Color(0xFFF59E0B).withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String label) => Positioned(
    left: 0,
    right: 0,
    bottom: widget.size * .07,
    child: Center(
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: widget.size * .06,
          vertical: widget.size * .015,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFDF8),
          borderRadius: BorderRadius.circular(widget.size * .07),
          border: Border.all(
            color: const Color(0xFF7C4A12).withValues(alpha: .22),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: widget.size * .17,
            height: 1.1,
            fontWeight: FontWeight.w900,
            color: const Color(0xFF7C4A12),
          ),
        ),
      ),
    ),
  );

  Widget _burst(QsTokens t, Duration elapsed) {
    final progress = (elapsed.inMilliseconds / 620).clamp(0.0, 1.0);
    return IgnorePointer(
      child: CustomPaint(
        painter: _BurstPainter(
          progress: progress,
          rays: widget.streak ? 10 : 6,
          colors: const [
            Color(0xFFFBBF24),
            Color(0xFF10B981),
            Color(0xFFF97316),
            Color(0xFF14B8A6),
            Color(0xFFF43F5E),
          ],
        ),
      ),
    );
  }

  Widget _mark(QsTokens t, IconData icon) => Positioned(
    top: widget.size * .13,
    right: widget.size * .13,
    child: Container(
      width: widget.size * .26,
      height: widget.size * .26,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: t.success,
        boxShadow: [
          BoxShadow(
            color: t.shadowHard.withValues(alpha: .35),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Icon(icon, size: widget.size * .17, color: Colors.white),
    ),
  );
}

/// رشّة الاحتفال: خطوط بتطلع من النص مرة واحدة وبس.
class _BurstPainter extends CustomPainter {
  _BurstPainter({
    required this.progress,
    required this.rays,
    required this.colors,
  });

  final double progress;
  final int rays;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final center = Offset(size.width / 2, size.height * .46);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2;
    final fade = progress < .35 ? progress / .35 : 1 - (progress - .35) / .65;
    for (var i = 0; i < rays; i++) {
      final angle = (2 * math.pi / rays) * i;
      final direction = Offset(math.cos(angle), math.sin(angle));
      final start = center + direction * (size.width * .18);
      final end = center + direction * (size.width * (.18 + .24 * progress));
      paint.color = colors[i % colors.length].withValues(
        alpha: fade.clamp(0.0, 1.0),
      );
      canvas.drawLine(start, end, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BurstPainter old) =>
      old.progress != progress || old.rays != rays;
}
