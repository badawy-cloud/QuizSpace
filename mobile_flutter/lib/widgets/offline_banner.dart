import 'dart:async';

import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../services/connectivity_service.dart';
import '../services/offline_queue.dart';

/// The offline notice that rides over every screen without blocking any
/// of them: «أنت تتجول بدون اتصال بالإنترنت — لن يُحفظ أي شيء على
/// الموقع إلا عند عودة الاتصال». It floats above the bottom bar, can be
/// folded down to a small persistent pill, and says how many results
/// are waiting on the phone to sync. When the connection returns it
/// confirms the sync once, then leaves.
class OfflineBanner extends StatefulWidget {
  const OfflineBanner({
    super.key,
    required this.child,
    this.connectivity,
    this.queue,
  });

  final Widget child;

  /// Replaceable in tests.
  final ConnectivityService? connectivity;
  final OfflineQueue? queue;

  @override
  State<OfflineBanner> createState() => _OfflineBannerState();
}

class _OfflineBannerState extends State<OfflineBanner>
    with WidgetsBindingObserver {
  late final ConnectivityService _connectivity =
      widget.connectivity ?? ConnectivityService.instance;
  late final OfflineQueue _queue = widget.queue ?? OfflineQueue.instance;

  bool _folded = false;
  bool _showBackOnline = false;
  Timer? _backOnlineTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _connectivity.online.addListener(_onConnectivityChanged);
    unawaited(_queue.refreshCount());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivity.online.removeListener(_onConnectivityChanged);
    _backOnlineTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back to the app is the moment a connection most likely
    // changed underneath it; ask at once instead of waiting a probe.
    if (state == AppLifecycleState.resumed) {
      unawaited(_connectivity.checkNow());
    }
  }

  void _onConnectivityChanged() {
    if (!mounted) return;
    if (_connectivity.isOffline) {
      _backOnlineTimer?.cancel();
      setState(() {
        _showBackOnline = false;
        _folded = false;
      });
    } else if (_connectivity.isOnline) {
      setState(() => _showBackOnline = true);
      _backOnlineTimer?.cancel();
      _backOnlineTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _showBackOnline = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool?>(
      valueListenable: _connectivity.online,
      builder: (context, online, _) {
        final offline = online == false;
        final visible = offline || _showBackOnline;
        return Stack(
          children: [
            Positioned.fill(child: widget.child),
            if (visible)
              PositionedDirectional(
                start: 14,
                end: 14,
                // Clear of the floating bottom bar and its centre button.
                bottom: MediaQuery.paddingOf(context).bottom + 108,
                child: _BannerCard(
                  offline: offline,
                  folded: offline && _folded,
                  queue: _queue,
                  onFold: () => setState(() => _folded = true),
                  onUnfold: () => setState(() => _folded = false),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _BannerCard extends StatelessWidget {
  const _BannerCard({
    required this.offline,
    required this.folded,
    required this.queue,
    required this.onFold,
    required this.onUnfold,
  });

  final bool offline;
  final bool folded;
  final OfflineQueue queue;
  final VoidCallback onFold;
  final VoidCallback onUnfold;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final reduced = qsReduceMotion(context);
    return Semantics(
      liveRegion: true,
      label: offline
          ? 'أنت تتجول بدون اتصال بالإنترنت. لن يُحفظ أي شيء على الموقع إلا عند عودة الاتصال.'
          : 'رجع الاتصال بالإنترنت. جارٍ مزامنة نتائجك المحفوظة.',
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : QsMotion.tabSwitch,
        child: folded
            ? Align(
                key: const ValueKey('offline-pill'),
                alignment: AlignmentDirectional.centerEnd,
                child: Material(
                  color: t.ink,
                  borderRadius: BorderRadius.circular(QsRadius.chip),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(QsRadius.chip),
                    onTap: onUnfold,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.wifi_off_rounded,
                            size: 16, color: t.brassBright),
                        const SizedBox(width: 6),
                        Text('بدون اتصال',
                            style: QsType.micro(t).copyWith(color: t.onInk)),
                      ]),
                    ),
                  ),
                ),
              )
            : Material(
                key: const ValueKey('offline-card'),
                color: t.ink,
                borderRadius: BorderRadius.circular(QsRadius.card),
                elevation: 0,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(QsRadius.card),
                    border: Border.all(color: t.brass),
                    boxShadow: t.hardShadow(dx: 0, dy: 4),
                  ),
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 6, 10),
                  child: Row(children: [
                    Icon(
                      offline ? Icons.wifi_off_rounded : Icons.wifi_rounded,
                      size: 20,
                      color: t.brassBright,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ValueListenableBuilder<int>(
                        valueListenable: queue.pendingCount,
                        builder: (context, pending, _) => Text(
                          offline
                              ? 'أنت تتجول بدون اتصال بالإنترنت — لن يُحفظ أي شيء على الموقع إلا عند عودة الاتصال.'
                                  '${pending > 0 ? ' عندك $pending نتيجة محفوظة على الجهاز وهتتزامن تلقائيًا.' : ''}'
                              : 'رجع الاتصال بالإنترنت — بنزامن نتائجك المحفوظة على الجهاز.',
                          style: QsType.small(t).copyWith(color: t.onInk),
                        ),
                      ),
                    ),
                    if (offline)
                      IconButton(
                        tooltip: 'تصغير التنبيه',
                        icon: Icon(Icons.remove_rounded, color: t.onInk),
                        onPressed: onFold,
                      ),
                  ]),
                ),
              ),
      ),
    );
  }
}
