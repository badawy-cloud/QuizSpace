// Onboarding answers belong to the sign-up email that captured them:
// another account signing in next must not inherit the name/gender.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/onboarding_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('pending name applies only to its own email', () async {
    const store = OnboardingStore();
    await store.save(const OnboardingAnswers(
      name: 'يوسف',
      gender: 'male',
      email: 'Owner@Example.com',
    ));
    expect(await store.pendingName(email: 'other@example.com'), isNull);
    // The mismatch dropped the answers entirely.
    expect((await store.answers()).name, isEmpty);
  });

  test('matching email keeps answers, case-insensitively', () async {
    const store = OnboardingStore();
    await store.save(const OnboardingAnswers(
      name: 'يوسف',
      gender: 'male',
      birthdate: '2000-01-01',
      email: 'owner@example.com',
    ));
    expect(await store.pendingName(email: ' OWNER@example.com '), 'يوسف');
    final answers = await store.answersFor('owner@example.com');
    expect(answers.gender, 'male');
    expect(answers.birthdate, '2000-01-01');
  });
}
