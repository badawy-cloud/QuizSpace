import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('patch label names the running patch, or says none yet', () {
    expect(settingsPatchLabel(1), 'باتش رقم 1 شغال');
    expect(settingsPatchLabel(67), 'باتش رقم 67 شغال');
    expect(settingsPatchLabel(null), 'التحديث السريع: لسه مفيش باتش شغال');
  });

  test('patch label never claims none before Shorebird answers', () {
    expect(settingsPatchLabelFor(SettingsPatchState.loading, null),
        contains('جاري التحقق'));
    expect(settingsPatchLabelFor(SettingsPatchState.unknown, null),
        contains('معرفناش'));
    expect(settingsPatchLabelFor(SettingsPatchState.none, null),
        'التحديث السريع: لسه مفيش باتش شغال');
    expect(settingsPatchLabelFor(SettingsPatchState.running, 5),
        'باتش رقم 5 شغال');
  });

  test('save errors are classified by type and code, not substring', () {
    expect(settingsSaveErrorAr(const SocketException('failed')),
        contains('مفيش اتصال بالإنترنت'));
    expect(settingsSaveErrorAr(TimeoutException('slow')),
        contains('وقت طويل'));
    expect(
        settingsSaveErrorAr(const OfflineNetworkException('offline')),
        contains('مفيش اتصال بالإنترنت'));
    expect(
        settingsSaveErrorAr(
            const OfflineNetworkException('slow', ambiguous: true)),
        contains('وقت طويل'));
    expect(
        settingsSaveErrorAr(
            const MobileSessionException('server', transient: true)),
        contains('السيرفر'));
    expect(
        settingsSaveErrorAr(
            FirebaseAuthException(code: 'user-token-expired')),
        contains('جلستك'));
    expect(
        settingsSaveErrorAr(
            FirebaseAuthException(code: 'network-request-failed')),
        contains('مفيش اتصال بالإنترنت'));
    // The server's own Arabic sentence is the real cause and is kept,
    // even when it happens to contain a number substring matching
    // used to read as an expired session or a server failure.
    expect(
        settingsSaveErrorAr(
            const MobileSessionException('الحد الأقصى 401 حرف في الاسم.')),
        contains('الحد الأقصى 401 حرف'));
    // A bare status-like string is not evidence of anything: the
    // honest generic line, not a guessed cause.
    expect(settingsSaveErrorAr(Exception('HTTP 503')),
        contains('تعذر حفظ التعديلات'));
    expect(settingsSaveErrorAr(Exception('401 unauthorized session')),
        contains('تعذر حفظ التعديلات'));
    // The repository's generic catch-all names no cause we know, so
    // it must not be re-labelled as an internet problem.
    expect(
        settingsSaveErrorAr(const MobileSessionException(
            'تعذر تحميل حسابك الآن. تحقق من الإنترنت وحاول مرة أخرى.')),
        contains('تعذر حفظ التعديلات'));
  });
}
