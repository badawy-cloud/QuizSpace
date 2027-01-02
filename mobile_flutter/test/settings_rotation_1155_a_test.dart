// Settings rotation 11:55, agent A: malformed cached preferences,
// the manual update-check line carrying both independent answers,
// and honest version/patch labels for empty metadata.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/services/app_update_service.dart';

void main() {
  group('settingsCachedPreference', () {
    test('a stored bool is the cached switch', () {
      expect(settingsCachedPreference(true), isTrue);
      expect(settingsCachedPreference(false), isFalse);
    });

    test('a wrong-typed or missing value is unknown, never a throw', () {
      // getBool on any of these threw inside _load, wedging the
      // screen before the remote read ever ran.
      for (final stored in <Object?>[null, 'true', 1, 0.0, ['x']]) {
        expect(settingsCachedPreference(stored), isNull);
      }
    });
  });

  group('settingsManualUpdateMessage', () {
    test('a downloaded patch is named beside an app update', () {
      final message = settingsManualUpdateMessage(
        kind: UpdateCheckKind.update,
        patchReady: true,
        version: '3.5.0',
      );
      expect(message, contains('3.5.0'));
      expect(message, contains('تحديث سريع'));
    });

    test('a downloaded patch survives an unanswered app check', () {
      final message = settingsManualUpdateMessage(
        kind: UpdateCheckKind.unknown,
        patchReady: true,
        reasonAr: 'مفيش اتصال بالإنترنت.',
      );
      expect(message, contains('مفيش اتصال'));
      expect(message, contains('تحديث سريع'));
    });

    test('a failed patch check is never «no new updates»', () {
      final message = settingsManualUpdateMessage(
        kind: UpdateCheckKind.upToDate,
        patchReady: false,
        patchCheckFailed: true,
      );
      expect(message, contains('أحدث نسخة من التطبيق'));
      expect(message, contains('معرفناش نتحقق من التحديث السريع'));
      expect(message, isNot(contains('مفيش تحديثات جديدة')));
    });

    test('a failed patch check is named beside an app update', () {
      final message = settingsManualUpdateMessage(
        kind: UpdateCheckKind.update,
        patchReady: false,
        version: '3.5.0',
        patchCheckFailed: true,
      );
      expect(message, contains('3.5.0'));
      expect(message, contains('معرفناش نتحقق من التحديث السريع'));
    });

    test('a blank version reads as could-not-check, patch still named', () {
      final message = settingsManualUpdateMessage(
        kind: UpdateCheckKind.update,
        patchReady: true,
        version: '  ',
      );
      expect(message, contains('تعذر التحقق'));
      expect(message, contains('تحديث سريع'));
    });
  });

  group('settingsVersionLabel', () {
    test('full metadata prints name and build', () {
      expect(settingsVersionLabel('3.4.12', '42'), 'إصدار التطبيق 3.4.12 (42)');
    });

    test('empty metadata prints no line instead of empty brackets', () {
      expect(settingsVersionLabel('', ''), isEmpty);
      expect(settingsVersionLabel('  ', ' '), isEmpty);
    });

    test('a lone half prints only itself', () {
      expect(settingsVersionLabel('3.4.12', ''), 'إصدار التطبيق 3.4.12');
      expect(settingsVersionLabel('', '42'), 'إصدار التطبيق (42)');
    });
  });

  group('settingsPatchLabelFor', () {
    test('a real running patch names its number', () {
      expect(
        settingsPatchLabelFor(SettingsPatchState.running, 32),
        'باتش رقم 32 شغال',
      );
    });

    test('running without a real number is unknown, never patch zero', () {
      for (final number in <int?>[null, 0, -1]) {
        final label =
            settingsPatchLabelFor(SettingsPatchState.running, number);
        expect(label, contains('معرفناش نقرأ'));
        expect(label, isNot(contains('رقم')));
      }
      expect(settingsPatchLabel(0), contains('معرفناش نقرأ'));
    });
  });
}
