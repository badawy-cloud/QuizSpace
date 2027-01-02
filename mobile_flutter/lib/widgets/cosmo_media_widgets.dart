import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';

/// Media a Cosmo reply carries as a labelled link: the member asked for
/// voice/PDF, or the reply embeds an image. On the web these render in
/// place (player / PDF card / square); the app drew them as underlined
/// external links, so «ابعتلي الصوت» looked like nothing arrived.
enum CosmoMediaKind { audio, pdf, image }

CosmoMediaKind? cosmoMediaKindOf(String url) {
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
  if (RegExp(r'\.(mp3|m4a|ogg|oga|wav|aac|opus|flac)$').hasMatch(path)) {
    return CosmoMediaKind.audio;
  }
  if (path.endsWith('.pdf')) return CosmoMediaKind.pdf;
  if (RegExp(r'\.(png|jpe?g|webp|gif)$').hasMatch(path)) {
    return CosmoMediaKind.image;
  }
  return null;
}

/// The media links in [links], in order, each once. A reply that repeats
/// the same voice/PDF/image link used to draw a player or card per repeat.
List<({CosmoMediaKind kind, String url})> cosmoMediaIn(List<String> links) {
  final seen = <String>{};
  return [
    for (final url in links)
      if (seen.add(url))
        if (cosmoMediaKindOf(url) case final kind?) (kind: kind, url: url),
  ];
}

/// One media item drawn in place under the reply words.
class CosmoMediaCard extends StatelessWidget {
  const CosmoMediaCard({super.key, required this.kind, required this.url});

  final CosmoMediaKind kind;
  final String url;

  @override
  Widget build(BuildContext context) {
    return switch (kind) {
      CosmoMediaKind.audio => _CosmoAudioPlayer(url: url),
      CosmoMediaKind.pdf => _CosmoPdfCard(url: url),
      CosmoMediaKind.image => _CosmoSquareImage(url: url),
    };
  }
}

BoxDecoration _cardDecoration(QsTokens t) => BoxDecoration(
      color: t.paperRaised,
      borderRadius: BorderRadius.circular(QsRadius.card),
      border: Border.all(color: t.lineStrong),
    );

/// In-chat player for a voice reply: play/pause and a progress bar, the
/// signed link itself never shown.
class _CosmoAudioPlayer extends StatefulWidget {
  const _CosmoAudioPlayer({required this.url});

  final String url;

  @override
  State<_CosmoAudioPlayer> createState() => _CosmoAudioPlayerState();
}

class _CosmoAudioPlayerState extends State<_CosmoAudioPlayer> {
  final _player = AudioPlayer();
  final _subs = <StreamSubscription<dynamic>>[];
  bool _playing = false;
  bool _failed = false;
  bool _toggling = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  @override
  void initState() {
    super.initState();
    _subs.add(_player.onPlayerStateChanged.listen((state) {
      if (mounted) setState(() => _playing = state == PlayerState.playing);
    }, onError: (_) {}));
    _subs.add(_player.onPositionChanged.listen((position) {
      if (!mounted) return;
      // The stream ticks far oftener than the card can show: the
      // clock reads in seconds and the bar in hundredths, so a
      // tick that changes neither must not rebuild the whole card
      // (pressable, texts, progress) under the scrolling reply.
      final sameSecond = position.inSeconds == _position.inSeconds;
      final total = _duration.inMilliseconds;
      final fractionDelta = total == 0
          ? 0.0
          : (position.inMilliseconds - _position.inMilliseconds).abs() /
              total;
      // _position stays at the last shown value while skipping, so
      // the delta accumulates and the bar still steps every 1%.
      if (sameSecond && fractionDelta < 0.01) return;
      setState(() => _position = position);
    }, onError: (_) {}));
    _subs.add(_player.onDurationChanged.listen((duration) {
      if (mounted) setState(() => _duration = duration);
    }, onError: (_) {}));
    _subs.add(_player.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _playing = false;
          _position = Duration.zero;
        });
      }
    }, onError: (_) {}));
  }

  @override
  void didUpdateWidget(_CosmoAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      // The list reuses this state by position across conversations: the
      // new card must not keep playing (or resuming) the previous clip
      // under its own label.
      unawaited(_player.stop());
      _playing = false;
      _failed = false;
      _position = Duration.zero;
      _duration = Duration.zero;
    }
  }

  @override
  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_toggling) return;
    _toggling = true;
    try {
      if (_playing) {
        await _player.pause();
      } else if (_position > Duration.zero && _position < _duration) {
        await _player.resume();
      } else {
        await _player.play(UrlSource(widget.url));
      }
      if (mounted) setState(() => _failed = false);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _toggling = false;
    }
  }

  static String _clock(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fraction = _duration.inMilliseconds == 0
        ? 0.0
        : (_position.inMilliseconds / _duration.inMilliseconds)
            .clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 14, 8),
      decoration: _cardDecoration(t),
      child: Row(
        children: [
          QsPressable(
            borderRadius: 999,
            minHitSize: 44,
            semanticLabel: _playing ? 'وقف الصوت' : 'اسمع الشرح',
            onTap: _toggle,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: t.primaryFill,
                shape: BoxShape.circle,
              ),
              child: Icon(
                _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: t.onPrimary,
                size: 24,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _failed ? 'تعذر تشغيل الصوت، حاول تاني' : 'اسمع الشرح',
                  style: QsType.micro(t).copyWith(
                    color: _failed ? t.brick : t.ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 5,
                    backgroundColor: t.paperDeep,
                    valueColor: AlwaysStoppedAnimation(t.accent),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _duration == Duration.zero
                ? _clock(_position)
                : '${_clock(_position)} / ${_clock(_duration)}',
            style: QsType.micro(t).copyWith(color: t.inkSoft),
          ),
        ],
      ),
    );
  }
}

/// PDF reply as a card that opens the file, link hidden.
class _CosmoPdfCard extends StatelessWidget {
  const _CosmoPdfCard({required this.url});

  final String url;

  Future<void> _open(BuildContext context) async {
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(url),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تعذر فتح ملف الـPDF دلوقتي. حاول تاني.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 12, 10),
      decoration: _cardDecoration(t),
      child: Row(
        children: [
          Icon(Icons.picture_as_pdf_outlined, size: 26, color: t.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ملف PDF',
                    style: QsType.micro(t).copyWith(
                        color: t.ink, fontWeight: FontWeight.w800)),
                Text('اضغط عشان تفتحه أو تنزله',
                    style: QsType.micro(t).copyWith(color: t.inkSoft)),
              ],
            ),
          ),
          QsPressable(
            borderRadius: 999,
            minHitSize: 44,
            semanticLabel: 'افتح ملف PDF',
            onTap: () => _open(context),
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                color: t.primaryFill,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text('افتح',
                  style: QsType.micro(t).copyWith(
                      color: t.onPrimary, fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A markdown image in the reply, drawn as the square itself.
class _CosmoSquareImage extends StatelessWidget {
  const _CosmoSquareImage({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ClipRRect(
      borderRadius: BorderRadius.circular(QsRadius.card),
      child: AspectRatio(
        aspectRatio: 1,
        child: Image.network(
          url,
          // The square is at most a screen wide; decoding a full-size
          // original into memory for it is waste the scroll feels.
          cacheWidth: 1080,
          fit: BoxFit.cover,
          loadingBuilder: (context, child, progress) => progress == null
              ? child
              : Container(
                  color: t.paperDeep,
                  alignment: Alignment.center,
                  child: CircularProgressIndicator(color: t.accent),
                ),
          errorBuilder: (context, error, stack) => Container(
            color: t.paperDeep,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(16),
            child: Text('تعذر تحميل الصورة',
                style: QsType.micro(t).copyWith(color: t.inkSoft)),
          ),
        ),
      ),
    );
  }
}
