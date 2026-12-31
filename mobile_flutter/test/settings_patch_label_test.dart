import 'package:quizspace_mobile/screens/settings_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('patch label names the running patch, or says none yet', () {
    expect(settingsPatchLabel(1), 'باتش رقم 1 شغال');
    expect(settingsPatchLabel(67), 'باتش رقم 67 شغال');
    expect(settingsPatchLabel(null), 'التحديث السريع: لسه مفيش باتش شغال');
  });
}
