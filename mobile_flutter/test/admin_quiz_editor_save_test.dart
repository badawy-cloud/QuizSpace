// Can the super admin actually change something from the app, and does the
// screen show the server's answer rather than its own local state?
//
// He said he could get into the admin area but "couldn't edit anything". The
// screen calls the server function and then re-reads the quiz, so this drives
// exactly that path with the server stubbed: the stub answers the save with a
// value the test never typed, and the screen must show that value.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/admin_quiz_editor_screen.dart';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository() : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final List<Map<String, dynamic>> savedPatches = <Map<String, dynamic>>[];
  int auditReads = 0;

  /// What the server holds. The save below rewrites it, the way the function
  /// does, so a re-read can differ from what the screen typed.
  String title = 'اختبار قديم';
  String questionText = 'إيه عاصمة مصر؟';

  @override
  Future<Map<String, dynamic>> loadAdminQuizAudit(String quizId) async {
    auditReads += 1;
    return {
      'id': quizId,
      'title': title,
      'description': 'وصف',
      'category': 'عام',
      'time_limit': 0,
      'questions': [
        {
          'question_id': 'q1',
          'type': 'mcq',
          'text': questionText,
          'options': ['القاهرة', 'الإسكندرية', 'أسوان', 'بورسعيد'],
          'correct_index': 0,
          'has_key': true,
        },
      ],
    };
  }

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems({int limit = 50}) async => const [];

  @override
  Future<Map<String, dynamic>> adminUpdateQuiz(String quizId, Map<String, dynamic> patch) async {
    savedPatches.add(patch);
    // The server normalises the title, so a screen that only trusted its own
    // text would show something different from the server's answer.
    title = '${patch['title']} - محفوظ على السيرفر';
    final questions = patch['questions'];
    if (questions is List && questions.isNotEmpty && questions.first is Map) {
      questionText = ((questions.first as Map)['text'] ?? questionText).toString();
    }
    return {'id': quizId, 'title': title};
  }
}

Future<void> _openEditor(WidgetTester tester, QuizSpaceRepository repository) async {
  // A phone-sized surface, so the editor's save row is laid out and tappable.
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: QsTheme.light(),
      home: AdminQuizEditorScreen(repository: repository, initialQuizId: 'quiz-1'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an admin edit is saved to the server and the server answer is shown', (tester) async {
    final repository = _StubRepository();
    await _openEditor(tester, repository);

    expect(find.text('اختبار قديم'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'اسم الاختبار'), 'اختبار بعد التعديل');
    await tester.pumpAndSettle();
    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();

    // The save reached the server with the edited title and the questions.
    expect(repository.savedPatches, hasLength(1));
    expect(repository.savedPatches.single['title'], 'اختبار بعد التعديل');
    expect(repository.savedPatches.single['questions'], isA<List<dynamic>>());

    // And the screen shows what the server returned, not the text that was typed.
    expect(repository.auditReads, greaterThanOrEqualTo(2));
    expect(find.text('اختبار بعد التعديل - محفوظ على السيرفر'), findsOneWidget);
    expect(find.text('اتحفظ التعديل. راجع تحذيرات المفاتيح تحت.'), findsOneWidget);
  });

  testWidgets('a rejected edit says so and keeps the screen usable', (tester) async {
    final repository = _RejectingRepository();
    await _openEditor(tester, repository);

    await tester.tap(find.text('حفظ'));
    await tester.pumpAndSettle();

    // A session error shows the server's own message; the generic line is only
    // for failures that arrive without one.
    expect(find.text('الصلاحية الإدارية مطلوبة.'), findsOneWidget);
    expect(find.text('حفظ'), findsOneWidget);
  });
}

class _RejectingRepository extends _StubRepository {
  @override
  Future<Map<String, dynamic>> adminUpdateQuiz(String quizId, Map<String, dynamic> patch) async {
    throw const MobileSessionException('الصلاحية الإدارية مطلوبة.');
  }
}
