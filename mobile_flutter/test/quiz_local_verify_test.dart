// Local-first verification: direction of English/numeric options and
// obfuscated pack storage (answers load once, taps judge locally).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:quizspace_mobile/services/quiz_offline_pack.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('english numeric options read LTR, arabic reads RTL', () {
    expect(quizTextDirection('500 kg / 1,000 kg'), TextDirection.ltr);
    expect(quizTextDirection('Estimated milk yield loss'), TextDirection.ltr);
    expect(quizTextDirection('القاهرة'), TextDirection.rtl);
  });

  test('pack storage is not a plain readable answer list', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = QuizOfflinePackStore(prefs: prefs);
    await store.save(QuizOfflinePack(
      quizId: 'q1',
      ownerUid: 'u1',
      fetchedAtMs: DateTime.now().millisecondsSinceEpoch,
      quiz: {
        'id': 'q1',
        'questions': [
          {
            'question': 'Milk loss?',
            'options': ['500 kg / 1,000 kg', '700 kg / 1,200 kg'],
            'correctIndex': 1,
          }
        ],
      },
    ));
    final raw = prefs.getString('qs_quiz_pack_v1_q1') ?? '';
    expect(raw.contains('correctIndex'), isFalse);
    expect(raw.contains('500 kg'), isFalse);
    final loaded = await store.load('q1', 'u1');
    expect(loaded?.verdict(0, 1), isTrue);
    expect(loaded?.verdict(0, 0), isFalse);
  });
}
