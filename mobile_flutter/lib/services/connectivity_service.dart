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

  /// Whether real API traffic has proved the road open since the
  /// last real failure. The probe only proves the *site* answers;
  /// site-up/API-down used to flip [online] back every probe cycle
  /// and the repository force-flushed the outbox into the same
  /// failing API, defeating every backoff clock. So a probe-only
  /// online clears the banner but does not earn a force-flush —
  /// only [reportOnline] (a success-class API answer) sets this.
  bool get trafficConfirmedOnline => _trafficConfirmedOnline;
  bool _trafficConfirmedOnline = false;

  /// Ticks when real traffic confirms the road after a failure,
  /// even if [online] was already true from a probe (no value
  /// change for listeners to hear). The repository force-flushes
  /// the outbox on this tick.
  final ValueNotifier<int> trafficOnlineTick = ValueNotifier<int>(0);

  Timer? _timer;
  bool _started = false;

  /// True only after an explicit [stop]. Distinct from "never
  /// started": a fresh service still answers one-shot [checkNow]
  /// and traffic reports, but a stopped one must stay stopped —
  /// a queued re-probe or a late traffic report used to resurrect
  /// a stale online/offline answer (and tick a force-flush) for a
  /// service nobody was running anymore.
  bool _stopped = false;
  Future<bool>? _inFlightProbe;
  int _inFlightGeneration = -1;

  /// One shared re-probe queued behind a stale in-flight probe (see
  /// [checkNow]); every waiter on the stale probe joins this
  /// instead of each starting its own.
  Future<bool>? _pendingRecheck;

  /// Bumped by every real-traffic report (and stop): a probe that
  /// started before the report describes an older road and must not
  /// overwrite what the report just proved.
  int _generation = 0;


  static const Duration _offlineInterval = Duration(seconds: 6);
  static const Duration _onlineInterval = Duration(seconds: 25);

  void start() {
    if (_started) return;
    _started = true;
    _stopped = false;
    unawaited(checkNow());
  }

  void stop() {
    _started = false;
    _stopped = true;
    _trafficConfirmedOnline = false;
    _generation++;
    _timer?.cancel();
    _timer = null;
    // Unknown again, not whatever the last probe said: leaving a
    // stale `true` behind let `isOnline` keep answering for a
    // service nobody was running anymore (and a later [start]
    // inherited it until its first probe landed). The banner
    // only shows on an explicit false, so this flashes nothing.
    if (online.value != null) online.value = null;
  }

  /// Probes now and reschedules the next probe from the result. Safe to
  /// call on app resume and after a failed request.
  Future<bool> checkNow() {
    if (_stopped) return Future<bool>.value(isOnline);
    final inFlight = _inFlightProbe;
    if (inFlight != null) {
      if (_inFlightGeneration == _generation) return inFlight;
      // The in-flight probe started before the latest real-traffic
      // report (or stop), so its answer will be discarded as
      // stale. Joining it used to make this explicit check a
      // silent no-check: it returned the pre-report state and the
      // next real probe waited for the timer. Queue exactly one
      // fresh probe behind it instead — fresh, so it reads the
      // road as it is now, and behind it, so probes never pile
      // up on the shared client.
      return _pendingRecheck ??= inFlight.then((_) {
        _pendingRecheck = null;
        return checkNow();
      }, onError: (_) {
        _pendingRecheck = null;
        return checkNow();
      });
    }
    final future = _checkNow();
    _inFlightProbe = future;
    _inFlightGeneration = _generation;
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
    // A probe success flips the banner state, but it does not
    // confirm the API road: [_trafficConfirmedOnline] stays as the
    // last real traffic left it, so the repository will not
    // force-flush on this transition alone. A probe failure does
    // clear the confirmation — the road it proved is gone.
    if (!reachable) _trafficConfirmedOnline = false;
    _set(reachable);
    return reachable;
  }

  /// A real request just failed at the socket: believe it at once, then
  /// let the probe loop find the moment the connection comes back.
  void reportOffline() {
    if (_stopped) return;
    _generation++;
    _trafficConfirmedOnline = false;
    _set(false);
  }

  /// A real request just landed with a success-class answer: the
  /// connection is back whatever the last probe said, and the API
  /// road is confirmed open for a force-flush.
  void reportOnline() {
    if (_stopped) return;
    _generation++;
    final wasConfirmed = _trafficConfirmedOnline;
    _trafficConfirmedOnline = true;
    _set(true);
    if (!wasConfirmed) trafficOnlineTick.value++;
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
    HttpClientRequest? request;
    try {
      request = await client
          .openUrl('HEAD', Uri.parse('https://quiz-space.live/'))
          .timeout(const Duration(seconds: 6));
      final response =
          await request.close().timeout(const Duration(seconds: 6));
      // No timeout here used to freeze connectivity for the process
      // lifetime: a proxy holding the HEAD response open left the
      // in-flight probe pending forever and every later check
      // returned that same hung future.
      await response.drain<void>().timeout(const Duration(seconds: 6));
    } catch (_) {
      // A timeout alone abandons the request but not its socket:
      // the pooled client kept a half-open connection a proxy
      // could hold indefinitely. Abort so the connection dies
      // with the probe that gave up on it.
      try {
        request?.abort();
      } catch (_) {
        // Already gone; the original failure is the answer.
      }
      rethrow;
    }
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
