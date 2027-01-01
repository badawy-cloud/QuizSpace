import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../security/pinned_http.dart';

/// Whether the phone can actually reach Quiz Space right now.
///
/// There is no connectivity plugin in this app, and a radio-state plugin
/// would only say a network exists, not that it answers (a captive portal
/// or a dead router both look "connected"). So this probes the site itself
/// over the pinned transport — the same check the old internet gate ran
/// once at launch, now kept running: fast while offline so the banner and
/// the sync queue react the moment the connection returns, slow while
/// online so it costs almost no data. A failed API call also reports
/// offline immediately ([reportOffline]), so the banner appears with the
/// failure instead of up to one probe interval later.
class ConnectivityService {
  ConnectivityService({Future<bool> Function()? probe})
      : _probe = probe ?? _probeSite;

  static final ConnectivityService instance = ConnectivityService();

  final Future<bool> Function() _probe;

  /// True online, false offline, null until the first probe lands. The
  /// banner only ever shows on an explicit false, so a cold start never
  /// flashes an offline warning before it knows.
  final ValueNotifier<bool?> online = ValueNotifier<bool?>(null);

  bool get isOffline => online.value == false;
  bool get isOnline => online.value == true;

  Timer? _timer;
  bool _started = false;
  Future<bool>? _inFlightProbe;

  /// Bumped by every real-traffic report (and stop): a probe that
  /// started before the report describes an older road and must not
  /// overwrite what the report just proved.
  int _generation = 0;

  /// When real traffic last proved the road closed. A site probe
  /// answering moments later does not prove the API road is open
  /// (the site and Supabase fail independently), so it must not flip
  /// the state back and force-flush the outbox into the same wall
  /// every few seconds.
  DateTime? _offlineReportedAt;

  static const Duration _offlineInterval = Duration(seconds: 6);
  static const Duration _onlineInterval = Duration(seconds: 25);

  void start() {
    if (_started) return;
    _started = true;
    unawaited(checkNow());
  }

  void stop() {
    _started = false;
    _generation++;
    _timer?.cancel();
    _timer = null;
  }

  /// Probes now and reschedules the next probe from the result. Safe to
  /// call on app resume and after a failed request.
  Future<bool> checkNow() {
    final inFlight = _inFlightProbe;
    if (inFlight != null) return inFlight;
    final future = _checkNow();
    _inFlightProbe = future;
    return future.whenComplete(() {
      if (identical(_inFlightProbe, future)) _inFlightProbe = null;
    });
  }

  Future<bool> _checkNow() async {
    final generation = _generation;
    var reachable = false;
    try {
      reachable = await _probe();
    } catch (_) {
      reachable = false;
    }
    // A real request landed (or failed) while this probe was out:
    // believe the traffic, not the older probe — but keep the probe
    // loop scheduled, or a discarded probe ends it for good.
    if (generation != _generation) {
      _schedule();
      return isOnline;
    }
    final reportedAt = _offlineReportedAt;
    if (reachable &&
        isOffline &&
        reportedAt != null &&
        DateTime.now().difference(reportedAt) <
            const Duration(seconds: 10)) {
      _schedule();
      return false;
    }
    if (reachable) _offlineReportedAt = null;
    _set(reachable);
    return reachable;
  }

  /// A real request just failed at the socket: believe it at once, then
  /// let the probe loop find the moment the connection comes back.
  void reportOffline() {
    _generation++;
    _offlineReportedAt = DateTime.now();
    _set(false);
  }

  /// A real request just landed: the connection is back whatever the
  /// last probe said.
  void reportOnline() {
    _generation++;
    _offlineReportedAt = null;
    _set(true);
  }

  void _set(bool value) {
    if (online.value != value) online.value = value;
    _schedule();
  }

  void _schedule() {
    if (!_started) return;
    _timer?.cancel();
    _timer = Timer(isOffline ? _offlineInterval : _onlineInterval, () {
      unawaited(checkNow());
    });
  }

  /// One probe client for the process, so the 25s online probe
  /// reuses its TLS connection instead of paying a fresh handshake
  /// every time. Recreated when the pinning switch flips (the old
  /// client would keep the trust store it was born with), and after
  /// a failure on a client that had already proved itself — that
  /// failure may be the pooled connection going stale, so it gets
  /// exactly one retry on a fresh client before reporting offline.
  static HttpClient? _probeClient;
  static bool? _probeClientPinned;
  static bool _probeClientProved = false;

  static HttpClient _clientForProbe() {
    final existing = _probeClient;
    if (existing != null && _probeClientPinned == pinningAllowed) {
      return existing;
    }
    existing?.close(force: true);
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 5))
          // The default 15s idle timeout would drop the pooled
          // connection between 25s online probes, defeating reuse.
          ..idleTimeout = const Duration(seconds: 60);
    _probeClient = client;
    _probeClientPinned = pinningAllowed;
    _probeClientProved = false;
    return client;
  }

  static Future<bool> _probeOnce(HttpClient client) async {
    final request = await client
        .openUrl('HEAD', Uri.parse('https://quiz-space.live/'))
        .timeout(const Duration(seconds: 6));
    final response =
        await request.close().timeout(const Duration(seconds: 6));
    // No timeout here used to freeze connectivity for the process
    // lifetime: a proxy holding the HEAD response open left the
    // in-flight probe pending forever and every later check
    // returned that same hung future.
    await response.drain<void>().timeout(const Duration(seconds: 6));
    // Any HTTP answer at all means the road to the server is open;
    // the status is the server's business, not the connection's.
    return true;
  }

  static Future<bool> _probeSite() async {
    final client = _clientForProbe();
    try {
      final reachable = await _probeOnce(client);
      if (reachable) _probeClientProved = true;
      return reachable;
    } catch (_) {
      if (!_probeClientProved) return false;
      // The pooled connection may simply have gone stale while
      // idle; retry once on a fresh client so reuse never reports
      // a healthy road as offline. A genuinely dead road fails
      // again here and the fresh client stays unproved, so later
      // probes do not keep paying for two attempts.
      client.close(force: true);
      if (identical(_probeClient, client)) {
        _probeClient = null;
        _probeClientPinned = null;
        _probeClientProved = false;
      }
      try {
        final reachable = await _probeOnce(_clientForProbe());
        if (reachable) _probeClientProved = true;
        return reachable;
      } catch (_) {
        return false;
      }
    }
  }
}
