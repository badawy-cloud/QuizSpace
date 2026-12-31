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

  test('save errors name the real cause', () {
    expect(settingsSaveErrorAr(Exception('SocketException: failed')),
        contains('مفيش اتصال بالإنترنت'));
    expect(settingsSaveErrorAr(Exception('TimeoutException')),
        contains('وقت طويل'));
    expect(settingsSaveErrorAr(Exception('HTTP 503')), contains('السيرفر'));
    expect(settingsSaveErrorAr(Exception('401 unauthorized')),
        contains('جلستك'));
  });
}
