// كوزمو — ماسكوت المنصة: ولد كرتوني ثلاثي الأبعاد ناعم (شعر بني،
// تيشيرت مرجاني، بنطلون كريمي)، صورة شفافة لكل حالة في
// assets/mascot/<state>.webp والحركة تحويلات (نطّة/تمايل/هزّة) فوقها.
//
// الشكل الافتراضي دائري زي الأفاتار: قرص ورقي بحلقة نحاسية والشخصية
// والشخصية كاملة جوّاه، في كل مكان تظهر فيه (الاختبار،
// الألعاب، الرئيسية). [CosmoMascot.circular] بـ false بترجع الجسم
// الكامل المستطيل لو سطح احتاجه فعلًا.
//
// الاستخدام: CosmoMascot(state: MascotState.celebrate, size: 96)
// حالات الاحتفال والغلط بترجع لوحدها لـ idle بعد شوية (autoReturn)،
// وكل الحركة بتقف مع MediaQuery.disableAnimations.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../design/qs_motion.dart';
import '../../design/qs_tokens.dart';
import 'mascot_video_options.dart';

/// حالات الماسكوت. كل حالة ليها صورة وحركة خاصة بيها.
enum MascotState {
  idle, // هادي، بيتنفس
  welcome, // بيلوّح
  thinking, // بيفكّر (تحميل/ذكاء اصطناعي)
  waiting, // مستني (ساعة)
  celebrate, // إجابة صح: بيسقّف وكونفيتي، وبيرجع idle لوحده
  wrong, // إجابة غلط: علامة × وهزّة، وبيرجع idle لوحده
  sad, // زعلان ودمعة على خده
  win, // كسب: ناطط بالكاس
  lose, // خسر: مكتئب تحت المطر
  streak, // سلسلة صح: شعلة فوق راسه
  success, // إنجاز/مرحلة مهمة: إبهام لفوق وعلامة صح
  error, // خطأ: مثلث تنبيه وإيديه على خدوده
  empty, // فاضي: واقف في صندوق فاضي وبيهز كتافه
  sleep, // نايم: عينيه مقفولة وZzz طالعة (انتظار طويل/أوفلاين)
}

extension MascotStateLabel on MascotState {
  String get semanticsLabel => switch (this) {
        MascotState.idle => 'كوزمو هادي',
        MascotState.welcome => 'كوزمو بيرحّب بيك',
        MascotState.thinking => 'كوزمو بيفكّر',
        MascotState.waiting => 'كوزمو مستني',
        MascotState.celebrate => 'كوزمو بيسقّف لك، إجابة صحيحة',
        MascotState.wrong => 'كوزمو بيقول الإجابة غلط',
        MascotState.sad => 'كوزمو زعلان',
        MascotState.win => 'كوزمو بيحتفل بالفوز',
        MascotState.lose => 'كوزمو زعلان على الخسارة',
        MascotState.streak => 'كوزمو مولّع، سلسلة إجابات صحيحة',
        MascotState.success => 'كوزمو بيحتفل بإنجاز',
        MascotState.error => 'كوزمو بينبّه إن فيه خطأ',
        MascotState.empty => 'كوزمو بيقول مفيش حاجة هنا',
        MascotState.sleep => 'كوزمو نايم ومستني',
      };

  /// حالات لحظية بترجع لـ idle لوحدها بعد الاحتفال/التنبيه.
  bool get isTransient =>
      this == MascotState.celebrate || this == MascotState.wrong;

  String get assetPath => 'assets/mascot/$name.webp';

  /// فيديو الحالة المتحرك (نفس شخصية الأفاتار)، بيشتغل مرة واحدة
  /// وبعدين يرجع لصورة idle — من غير تكرار يقفز. الحالات اللي لسه
  /// ملهاش فيديو (زعل/غلط/خسارة/خطأ/فاضي) بتفضل على صورتها لحد ما
  /// فيديو الزعل يجهز.
  String? get videoPath => switch (this) {
        MascotState.idle => 'assets/mascot/videos/idle.mp4',
        MascotState.welcome => 'assets/mascot/videos/waking.mp4',
        MascotState.thinking ||
        MascotState.waiting =>
          'assets/mascot/videos/working.mp4',
        MascotState.celebrate => 'assets/mascot/videos/celebrate-clap.mp4',
        MascotState.win ||
        MascotState.streak ||
        MascotState.success =>
          'assets/mascot/videos/level-up.mp4',
        MascotState.wrong ||
        MascotState.sad ||
        MascotState.lose ||
        MascotState.error ||
        MascotState.empty ||
        MascotState.sleep =>
          null,
      };
}

class CosmoMascot extends StatefulWidget {
  const CosmoMascot({
    super.key,
    this.state = MascotState.idle,
    this.size = 128,
    this.circular = true,
    this.autoReturn = true,
    this.onReturnedToIdle,
  });

  final MascotState state;

  /// قطر الدايرة بالنقاط في الشكل الدائري؛ وفي الشكل الكامل العرض،
  /// والارتفاع بيتحسب بنسبة 800/640 (مقاس الصور).
  final double size;

  /// دايرة أفاتار (الافتراضي في كل الأسطح) ولا الجسم الكامل.
  final bool circular;

  /// لو true (الافتراضي) حالات celebrate/wrong بترجع idle بعد 2.6 ثانية.
  final bool autoReturn;
  final VoidCallback? onReturnedToIdle;

  @override
  State<CosmoMascot> createState() => _CosmoMascotState();
}

class _CosmoMascotState extends State<CosmoMascot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _returnTimer;
  int _cycles = 0;
  bool _returned = false;
  bool _reduceMotion = false;
  double _devicePixelRatio = 1;

  /// Decode width for the mascot as displayed: the circular bust is
  /// 92% of the diameter tall at the artwork's 640/800 ratio, the full
  /// body is [CosmoMascot.size] wide. The 640px artwork decoded whole
  /// for a 48dp avatar was pure memory and decode time.
  int get _cacheWidth {
    final displayWidth =
        widget.circular ? widget.size * 0.92 * 640 / 800 : widget.size;
    return math.max(1, (displayWidth * _devicePixelRatio).ceil());
  }

  /// Precache at the same decode size the [Image] will ask for, so the
  /// warmed entry is the one actually used (a plain [AssetImage]
  /// precache warmed a full-size decode nothing then displayed).
  void _precache(MascotState state) {
    precacheImage(
      ResizeImage(AssetImage(state.assetPath), width: _cacheWidth),
      context,
    );
  }

  Duration get _cycle => switch (widget.state) {
        MascotState.celebrate => const Duration(milliseconds: 620),
        MascotState.win ||
        MascotState.streak ||
        MascotState.success =>
          const Duration(milliseconds: 900),
        MascotState.wrong ||
        MascotState.error =>
          const Duration(milliseconds: 1100),
        MascotState.welcome => const Duration(milliseconds: 1200),
        _ => const Duration(milliseconds: 2600),
      };

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _cycle);
    _controller.addStatusListener(_onCycle);
    _scheduleReturn();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The in-app «تقليل الأنيميشن» setting and the weak-device
    // sensor, not only the system flag: the mascot kept bouncing
    // (and playing its video) in reduced/off mode.
    _reduceMotion = qsReduceMotion(context);
    _devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    if (_reduceMotion) {
      _controller.stop();
      _controller.value = 0.25; // وضعية ثابتة واضحة من غير حركة
    } else if (!_controller.isAnimating && _cycles < 4) {
      _controller.forward(from: 0);
    }
    // تجهيز صور الحالات اللحظية والرجوع عشان التبديل ما يومضش.
    _precache(MascotState.idle);
    _precache(widget.state);
  }

  @override
  void didUpdateWidget(CosmoMascot old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      _returned = false;
      _cycles = 0;
      _controller.duration = _cycle;
      if (!_reduceMotion) _controller.forward(from: 0);
      _scheduleReturn();
      _precache(widget.state);
    } else if (old.size != widget.size || old.circular != widget.circular) {
      // A new display size is a new decode size: warm that entry.
      _precache(widget.state);
    }
  }

  void _scheduleReturn() {
    _returnTimer?.cancel();
    if (!widget.autoReturn || !widget.state.isTransient) return;
    // حالة ليها فيديو: الرجوع بيحصل لما الفيديو يخلص، والمؤقّت ده
    // شبكة أمان بس لو الفيديو ما اشتغلش أو علّق.
    final delay = widget.state.videoPath != null && !_reduceMotion
        ? const Duration(seconds: 7)
        : const Duration(milliseconds: 2600);
    _returnTimer = Timer(delay, () {
      if (!mounted) return;
      setState(() => _returned = true);
      widget.onReturnedToIdle?.call();
    });
  }

  /// الحركة بتقف بعد كام دورة وترتاح الشخصية — حركة لا نهائية بتعلّق
  /// pumpAndSettle في التيستات وبتاكل بطارية على الجهاز.
  void _onCycle(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _cycles++;
    if (_cycles < 4 && !_reduceMotion) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _returnTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// تحويلات الحركة لكل حالة: نطّة فرح، نبضة تصفيق، تلويح متمايل،
  /// هزّة غلط، وتمايل زعل — كلها حوالين قاعدة الشخصية.
  Widget _animated(MascotState state, Widget child) {
    return AnimatedBuilder(
      animation: _controller,
      child: child,
      builder: (context, child) {
        final phase = _controller.value;
        final wave = math.sin(phase * 2 * math.pi);
        final size = widget.size;
        var dx = 0.0;
        var dy = 0.0;
        var angle = 0.0;
        var scale = 1.0;
        switch (state) {
          case MascotState.celebrate:
            // نطّة + نبضة تكبير على إيقاع التصفيق
            dy = -wave.abs() * size * 0.045;
            scale = 1 + wave.abs() * 0.035;
          case MascotState.win || MascotState.streak || MascotState.success:
            dy = -wave.abs() * size * 0.06;
            angle = wave * 0.02;
          case MascotState.welcome:
            angle = wave * 0.045;
            dy = -wave.abs() * size * 0.012;
          case MascotState.wrong || MascotState.error:
            dx = math.sin(phase * 6 * math.pi) * size * 0.018;
          case MascotState.sad || MascotState.lose:
            angle = wave * 0.018;
            dy = size * 0.012;
          case MascotState.thinking:
            angle = wave * 0.03;
          case MascotState.idle ||
                MascotState.waiting ||
                MascotState.empty ||
                MascotState.sleep:
            // تنفّس هادي
            dy = wave * size * 0.014;
            scale = 1 + wave * 0.008;
        }
        return Transform.translate(
          offset: Offset(dx, dy),
          child: Transform.rotate(
            angle: angle,
            alignment: Alignment.bottomCenter,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.bottomCenter,
              child: child,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _returned ? MascotState.idle : widget.state;
    final media = AnimatedSwitcher(
      duration:
          _reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.92, end: 1).animate(animation),
          alignment: Alignment.bottomCenter,
          child: child,
        ),
      ),
      child: _MascotMedia(
        key: ValueKey(state),
        state: state,
        size: widget.size,
        circular: widget.circular,
        reduceMotion: _reduceMotion,
        onVideoEnded: () {
          if (!mounted || !widget.autoReturn) return;
          if (!widget.state.isTransient) return;
          setState(() => _returned = true);
          widget.onReturnedToIdle?.call();
        },
      ),
    );
    return Semantics(
      image: true,
      label: state.semanticsLabel,
      child: RepaintBoundary(
        child: SizedBox(
          width: widget.size,
          height: widget.circular ? widget.size : widget.size * 800 / 640,
          child: widget.circular
              ? _AvatarDisc(size: widget.size, child: _animated(state, media))
              : _animated(state, media),
        ),
      ),
    );
  }
}

/// قرص الأفاتار: ورق دافي متدرّج، حلقة نحاسية، وظل ناعم — نفس عيلة
/// أفاتار المستخدم، فكوزمو بيقرا كشخصية مش كصورة ملزوقة. القصّ
/// الدائري هنا، والشخصية جوّه بتتحرك فوق القرص الثابت.
class _AvatarDisc extends StatelessWidget {
  const _AvatarDisc({required this.size, required this.child});

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [t.paperRaised, t.paperDeep],
        ),
        border: Border.all(
          color: t.brass.withValues(alpha: t.isDark ? .65 : .55),
          width: math.max(1.5, size * .022),
        ),
        boxShadow: [
          BoxShadow(
            color: t.shadowHard.withValues(alpha: t.isDark ? .5 : .16),
            blurRadius: size * .14,
            offset: Offset(0, size * .05),
          ),
        ],
      ),
      child: ClipOval(child: child),
    );
  }
}

/// صورة الحالة، وفوقها فيديو الحالة لو موجود: بيشتغل مرة واحدة بس
/// (من غير loop) وبعد ما يخلص الصورة بتفضل، والحالات اللحظية بترجع
/// idle عن طريق [onVideoEnded]. مع تقليل الحركة مفيش فيديو أصلًا.
class _MascotMedia extends StatefulWidget {
  const _MascotMedia({
    super.key,
    required this.state,
    required this.size,
    required this.circular,
    required this.reduceMotion,
    required this.onVideoEnded,
  });

  final MascotState state;
  final double size;
  final bool circular;
  final bool reduceMotion;
  final VoidCallback onVideoEnded;

  @override
  State<_MascotMedia> createState() => _MascotMediaState();
}

class _MascotMediaState extends State<_MascotMedia> {
  VideoPlayerController? _video;
  bool _videoReady = false;
  bool _videoDone = false;

  @override
  void initState() {
    super.initState();
    final path = widget.state.videoPath;
    if (path == null || widget.reduceMotion) return;
    // كليب صامت: من غير تركيز صوت، فموسيقى الخلفية ما تتوقفش. السبب بالتفصيل
    // في mascot_video_options.
    final controller = VideoPlayerController.asset(
      path,
      videoPlayerOptions: qsSilentVideoOptions(),
    );
    _video = controller;
    controller.addListener(_onVideoTick);
    controller.initialize().then((_) {
      if (!mounted) return;
      controller.setLooping(false);
      controller.setVolume(0);
      setState(() => _videoReady = true);
      controller.play();
    }).catchError((_) {
      // الفيديو إضافة؛ الصورة لوحدها تكفي لو ما اشتغلش، والحالة
      // اللحظية ترجع idle كأن الفيديو خلص.
      if (mounted) setState(() => _videoDone = true);
    });
  }

  void _onVideoTick() {
    final controller = _video;
    if (controller == null || _videoDone) return;
    final value = controller.value;
    if (value.isInitialized &&
        value.duration > Duration.zero &&
        value.position >= value.duration) {
      _videoDone = true;
      if (mounted) setState(() {});
      widget.onVideoEnded();
    }
  }

  @override
  void dispose() {
    _video?.removeListener(_onVideoTick);
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final controller = _video;
    if (controller != null && _videoReady && !_videoDone) {
      // كليبات الأفاتار مربعة بخلفية بيضة: بتملأ الدايرة cover،
      // وفي الشكل الكامل بتتقصّ بحواف ناعمة زي ما كانت.
      final video = SizedBox(
        width: size,
        height: widget.circular ? size : size * 800 / 640,
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: controller.value.size.width,
            height: controller.value.size.height,
            child: VideoPlayer(controller),
          ),
        ),
      );
      return widget.circular
          ? video
          : ClipRRect(
              borderRadius: BorderRadius.circular(size * 0.18),
              child: video,
            );
    }
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    if (!widget.circular) {
      return Image.asset(
        widget.state.assetPath,
        width: size,
        height: size * 800 / 640,
        // Decode for the displayed size, not the artwork's 640px.
        cacheWidth: math.max(1, (size * devicePixelRatio).ceil()),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
        errorBuilder: (context, error, stackTrace) =>
            SizedBox(width: size, height: size),
      );
    }
    // عرض BEFORE اللي اختاره يوسف: الشخصية كاملة جوّه الدايرة
    // بنسبة أبعادها الأصلية (640×800) من غير أي ضغط، وارتفاعها
    // 92% من القطر ففيه هامش صغير فوق الراس وتحت الرجلين.
    final bustHeight = size * 0.92;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: size * .04,
            left: (size - bustHeight * 640 / 800) / 2,
            child: Image.asset(
              widget.state.assetPath,
              width: bustHeight * 640 / 800,
              height: bustHeight,
              cacheWidth: math.max(
                1,
                (bustHeight * 640 / 800 * devicePixelRatio).ceil(),
              ),
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
              errorBuilder: (context, error, stackTrace) =>
                  SizedBox(width: size, height: size),
            ),
          ),
        ],
      ),
    );
  }
}
