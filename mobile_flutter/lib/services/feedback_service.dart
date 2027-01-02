import 'dart:async';

import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter/foundation.dart';

import '../security/pinned_http.dart';
import 'account_security_api.dart';

/// What a member is telling us: something broke, something could be better, or
/// a plain note.
///
/// The wire values are the web's own (`problem`, `suggestion`, `note`) so the
/// worker stores one vocabulary no matter which platform sent the row.
enum FeedbackKind {
  problem('problem', 'مشكلة', 'حاجة مش شغالة صح'),
  suggestion('suggestion', 'اقتراح', 'حاجة نفسك تتحسن'),
  note('note', 'ملاحظة', 'أي كلام تحبه');

  const FeedbackKind(this.wire, this.label, this.hint);

  /// What goes in the body's `kind` field.
  final String wire;

  /// The chip the member taps.
  final String label;

  /// One line under the chips, so the choice explains itself.
  final String hint;

  static FeedbackKind parse(String? value) => FeedbackKind.values.firstWhere(
        (kind) => kind.wire == value,
        orElse: () => FeedbackKind.problem,
      );
}

/// A refused or failed send, carrying the line the member should read.
class FeedbackException implements Exception {
  const FeedbackException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Sends one piece of feedback to the worker the web uses.
///
/// The endpoint, the method and the body are the web's own
/// (`POST /api/feedback`, `{kind, message, email?, pageUrl, pageTitle}`), so a
/// row posted from the phone looks exactly like a row posted from the site.
/// Auth is the app's existing one: the Firebase ID token as a bearer, plus the
/// device handshake headers every worker call already carries, so a member
/// with two-factor on is not read as a guest.
class FeedbackService {
  const FeedbackService();

  static const workerUrl = String.fromEnvironment('AI_WORKER_URL');

  /// The most a single message may carry. Long enough for a real complaint,
  /// short enough that the worker never has to truncate silently.
  static const int maxMessage = 2000;

  Future<void> submit({
    required FeedbackKind kind,
    required String message,
    String? email,
    required String pageUrl,
    required String pageTitle,
  }) async {
    final text = message.trim();
    if (text.isEmpty) {
      throw const FeedbackException('اكتب رسالتك الأول.');
    }
    // Runes, not UTF-16 units: the form's counter counts characters,
    // so a message of 1,500 emoji read as within the limit there and
    // was then refused here for being twice as long.
    if (text.runes.length > maxMessage) {
      throw const FeedbackException('الرسالة طويلة أوي. قصّرها شوية.');
    }
    final replyTo = (email ?? '').trim();
    if (replyTo.isNotEmpty && !_looksLikeEmail(replyTo)) {
      throw const FeedbackException('الإيميل مش مظبوط. راجعه أو سيب الخانة فاضية.');
    }
    if (workerUrl.trim().isEmpty) {
      throw const FeedbackException(
          'الإرسال مش مضبوط في نسخة التطبيق دي. جرّب من الموقع.');
    }
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const FeedbackException('سجّل الدخول الأول عشان نعرف مين بيكلمنا.');
    }

    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    try {
      // Bounded like every other step: a token refresh that never
      // answered left the sheet busy forever with no way out.
      final token =
          await user.getIdToken(true).timeout(const Duration(seconds: 10));
      // The account may have switched (or signed out) while the token
      // was refreshing; the message must not land under the previous
      // account, and a null token must not go out as «Bearer null».
      if (token == null ||
          firebase.FirebaseAuth.instance.currentUser?.uid != user.uid) {
        throw const FeedbackException(
            'جلسة الحساب انتهت. سجّل الدخول تاني وجرّب.');
      }
      final endpoint = Uri.parse(
          '${workerUrl.replaceFirst(RegExp(r'/+$'), '')}/api/feedback');
      final request =
          await client.postUrl(endpoint).timeout(const Duration(seconds: 10));
      await attachWorkerDeviceHeaders(request.headers);
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json');
      request.add(utf8.encode(jsonEncode(<String, dynamic>{
        'kind': kind.wire,
        'message': text,
        if (replyTo.isNotEmpty) 'email': replyTo,
        'pageUrl': pageUrl,
        'pageTitle': pageTitle,
      })));

      final response =
          await request.close().timeout(const Duration(seconds: 20));
      final raw = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 8));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        // A 2xx body that itself reports failure is not a delivered
        // message; claiming «وصلتنا» for it would be a lie.
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map &&
              (decoded['ok'] == false || decoded['success'] == false)) {
            throw FeedbackException(_refusal(response.statusCode, raw));
          }
        } on FeedbackException {
          rethrow;
        } catch (_) {
          // A non-JSON 2xx body is still a success.
        }
        // The reply is not shown to anyone; in a debug build it is printed so
        // a run can say what the worker answered, including the row it
        // archived the report as when it sends one back.
        if (kDebugMode) {
          debugPrint('UAT feedback: HTTP ${response.statusCode} '
              '${raw.length > 300 ? raw.substring(0, 300) : raw}');
        }
        return;
      }

      // The member gets one readable line. The status is kept for the log,
      // never for the screen.
      throw FeedbackException(_refusal(response.statusCode, raw));
    } on FeedbackException {
      rethrow;
    } on SocketException {
      throw const FeedbackException(
          'مفيش اتصال بالإنترنت. جرّب تاني لما الشبكة ترجع.');
    } on TimeoutException {
      throw const FeedbackException('السيرفر اتأخر في الرد. جرّب تاني.');
    } on HandshakeException {
      throw const FeedbackException(
          'الاتصال اتقطع قبل ما توصل الرسالة. جرّب تاني.');
    } catch (error) {
      if (error is FeedbackException) rethrow;
      throw const FeedbackException('الرسالة موصلتش. جرّب تاني.');
    } finally {
      client.close(force: true);
    }
  }

  /// The worker's own words when it sends them, the app's when it does not.
  String _refusal(int status, String raw) {
    String? serverMessage;
    if (raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final value = decoded['error'] ?? decoded['message'];
          if (value is String && value.trim().isNotEmpty) {
            serverMessage = value.trim();
          }
        }
      } catch (_) {
        // Not JSON: nothing readable to pass on.
      }
    }
    // Only the worker's Arabic, human-sized words reach the member;
    // an English or stack-trace-shaped server error falls back to
    // the app's own line for the status.
    if (serverMessage != null &&
        serverMessage.length <= 200 &&
        RegExp(r'[\u0600-\u06FF]').hasMatch(serverMessage)) {
      return serverMessage;
    }
    return switch (status) {
      401 || 403 => 'جلسة الحساب انتهت. سجّل الدخول تاني وجرّب.',
      413 => 'الرسالة أطول من المسموح. قصّرها وجرّب تاني.',
      429 => 'وصلت رسائل كتير في وقت قصير. استنى شوية وجرّب تاني.',
      _ => 'الرسالة موصلتش. جرّب تاني بعد شوية.',
    };
  }

  static bool _looksLikeEmail(String value) {
    // One @, no whitespace anywhere (a pasted address can carry a
    // tab or newline the old space-only check waved through), and a
    // sane length, so an oversized paste is refused here with a
    // readable line instead of by the worker as a bare 413.
    if (value.length > 254) return false;
    if (RegExp(r'\s').hasMatch(value)) return false;
    final at = value.indexOf('@');
    if (at <= 0 || at == value.length - 1) return false;
    if (value.indexOf('@', at + 1) != -1) return false;
    final domain = value.substring(at + 1);
    return domain.contains('.') &&
        !domain.startsWith('.') &&
        !domain.endsWith('.') &&
        !domain.contains('..');
  }
}
