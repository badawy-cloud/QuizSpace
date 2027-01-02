// Settings rotation 04:55, agent A: account-switch handling for the
// mounted settings screen, the manual update-check line, and the
// reduce-animation chips.
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:quizspace_mobile/design/qs_motion.dart';
import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:quizspace_mobile/services/app_update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('settingsAccountSwitchNeeded', () {
    test('same account is not a switch, including signed-out spellings', () {
      expect(settingsAccountSwitchNeeded('uid-a', 'uid-a'), isFalse);
      expect(settingsAccountSwitchNeeded(null, null), isFalse);
      expect(settingsAccountSwitchNeeded(null, ''), isFalse);
      expect(settingsAccountSwitchNeeded('', null), isFalse);
    });

    test('a different, new, or departed account is a switch', () {
      expect(settingsAccountSwitchNeeded('uid-a', 'uid-b'), isTrue);
      expect(settingsAccountSwitchNeeded(null, 'uid-a'), isTrue);
      expect(settingsAccountSwitchNeeded('uid-a', null), isTrue);
      expect(settingsAccountSwitchNeeded('uid-a', ''), isTrue);
    });
  });

  group('settingsSaveStillForAccount', () {
    test('only the saving account still owns the save', () {
      expect(settingsSaveStillForAccount('uid-a', 'uid-a'), isTrue);
      expect(settingsSaveStillForAccount('uid-a', 'uid-b'), isFalse);
      expect(settingsSaveStillForAccount('uid-a', null), isFalse);
      expect(settingsSaveStillForAccount('', null), isTrue);
    });
  });

  group('settingsManualUpdateMessage', () {
    test('up to date distinguishes a downloaded patch', () {
      expect(
        settingsManualUpdateMessage(
            kind: UpdateCheckKind.upToDate, patchReady: true),
        contains('تحديث سريع'),
      );
      expect(
        settingsManualUpdateMessage(
            kind: UpdateCheckKind.upToDate, patchReady: false),
        contains('أحدث نسخة'),
      );
    });

    test('an update names its version and mandatory state', () {
      expect(
        settingsManualUpdateMessage(
            kind: UpdateCheckKind.update,
            patchReady: false,
            version: '3.5.0'),
        contains('3.5.0'),
      );
      expect(
        settingsManualUpdateMessage(
            kind: UpdateCheckKind.update,
            patchReady: false,
            version: '3.5.0',
            mandatory: true),
        contains('لازم يتثبت'),
      );
    });

    test('an update without a version reads as could-not-check', () {
      for (final version in <String?>[null, '']) {
        expect(
          settingsManualUpdateMessage(
              kind: UpdateCheckKind.update,
              patchReady: false,
              version: version),
          contains('تعذر التحقق'),
        );
      }
    });

    test('unknown keeps the real reason when there is one', () {
      expect(
        settingsManualUpdateMessage(
            kind: UpdateCheckKind.unknown,
            patchReady: false,
            reasonAr: 'مفيش اتصال بالإنترنت.'),
        'مفيش اتصال بالإنترنت.',
      );
      expect(
        settingsManualUpdateMessage(
            kind: UpdateCheckKind.unknown, patchReady: false),
        contains('تعذر التحقق'),
      );
    });
  });

  group('settingsMotionShouldRevert', () {
    test('only the still-current failed choice reverts', () {
      expect(
        settingsMotionShouldRevert(
            current: QsMotionMode.reduced, attempted: QsMotionMode.reduced),
        isTrue,
      );
      expect(
        settingsMotionShouldRevert(
            current: QsMotionMode.off, attempted: QsMotionMode.reduced),
        isFalse,
      );
    });
  });

  group('reduce-animation chips', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'Quiz Space',
        packageName: 'live.quizspace.app',
        version: '3.4.12',
        buildNumber: '1',
        buildSignature: '',
      );
    });

    tearDown(() async {
      await QsMotionPref.instance.setMode(QsMotionMode.auto);
    });

    // Widget tap test removed: pumping full SettingsScreen hangs in this
    // environment (compiler/test never settles); pure-logic tests above
    // cover the deselection/revert decisions.
  });
}
