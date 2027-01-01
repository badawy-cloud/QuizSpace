import 'dart:async';

import 'package:flutter/material.dart';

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
              // Icon only, pinned at the top (Youssef, Dec 28): the old
              // bottom banner covered content underneath it.
              PositionedDirectional(
                start: 14,
                top: MediaQuery.paddingOf(context).top + 8,
                // The pill sits over the header's first control (the
                // drawer menu in RTL, back on pushed routes): it must
                // never swallow that tap while it floats there.
                child: IgnorePointer(
                  child: _ConnectivityIcon(offline: offline, queue: _queue),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ConnectivityIcon extends StatelessWidget {
  const _ConnectivityIcon({required this.offline, required this.queue});

  final bool offline;
  final OfflineQueue queue;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return ValueListenableBuilder<int>(
      valueListenable: queue.pendingCount,
      builder: (context, pending, _) {
        final label = offline
            ? 'بدون اتصال بالإنترنت${pending > 0 ? ' — $pending حاجة محفوظة على الجهاز هتتزامن عند عودة الاتصال' : ''}'
            : pending > 0
                ? 'رجع الاتصال بالإنترنت — بنزامن المحفوظ على الجهاز'
                : 'رجع الاتصال بالإنترنت';
        return Semantics(
          liveRegion: true,
          label: label,
          child: Tooltip(
            message: label,
            // Same pill as the selected «الرئيسية» bottom-nav item
            // (Youssef, Dec 30): accent fill, ink icon, in the header.
            child: Material(
              color: t.brass,
              shape: const StadiumBorder(),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Badge(
                  isLabelVisible: pending > 0,
                  label: Text('$pending'),
                  child: Icon(
                    offline ? Icons.wifi_off_rounded : Icons.wifi_rounded,
                    size: 18,
                    color: t.ink,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
