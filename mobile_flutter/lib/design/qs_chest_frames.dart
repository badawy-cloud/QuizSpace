import 'dart:async';

import 'package:flutter/material.dart';

/// The chest is the web's own model, rendered frame by frame in one light setup
/// and played here as a still sequence. It keeps the object the user asked for
/// instead of a drawing of it, and the same frames serve both themes.
class QsChestFrames extends StatefulWidget {
  const QsChestFrames(
      {super.key,
      required this.open,
      this.size = 160,
      this.frameDuration = const Duration(milliseconds: 45)});

  final bool open;
  final double size;
  final Duration frameDuration;

  @override
  State<QsChestFrames> createState() => _QsChestFramesState();
}

class _QsChestFramesState extends State<QsChestFrames> {
  static const _lastFrame = 12;
  Timer? _timer;
  int _frame = 0;

  @override
  void initState() {
    super.initState();
    if (widget.open) _play();
  }

  @override
  void didUpdateWidget(QsChestFrames old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    if (widget.open) {
      _play();
    } else {
      _timer?.cancel();
      setState(() => _frame = 0);
    }
  }

  void _play() {
    _timer?.cancel();
    setState(() => _frame = 0);
    _timer = Timer.periodic(widget.frameDuration, (timer) {
      if (!mounted) return;
      if (_frame >= _lastFrame) {
        timer.cancel();
        return;
      }
      setState(() => _frame += 1);
    });
  }

  bool _precached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_precached) return;
    _precached = true;
    // Decode the whole 13-frame sequence up front at display size:
    // switching assets every 45ms otherwise paid a fresh 600px PNG
    // decode mid-animation, which is exactly where it stuttered.
    final rig =
        Theme.of(context).brightness == Brightness.dark ? 'dark' : 'light';
    final cacheWidth =
        (widget.size * MediaQuery.devicePixelRatioOf(context)).ceil();
    for (var i = 0; i <= _lastFrame; i++) {
      precacheImage(
        ResizeImage(
          AssetImage(
              'assets/chest/chest-$rig-${i.toString().padLeft(2, '0')}.png'),
          width: cacheWidth,
        ),
        context,
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rig =
        Theme.of(context).brightness == Brightness.dark ? 'dark' : 'light';
    final index = _frame.toString().padLeft(2, '0');
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Image.asset(
        'assets/chest/chest-$rig-$index.png',
        cacheWidth:
            (widget.size * MediaQuery.devicePixelRatioOf(context)).ceil(),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        gaplessPlayback: true,
      ),
    );
  }
}
