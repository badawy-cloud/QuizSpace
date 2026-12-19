// A maker editing his own quiz.
//
// The screen opens filled from the server's draft, the answer key included, and
// saving patches that same quiz through the server. A different account is
// refused by the server, and the screen says so instead of pretending.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';

class _Stub extends QuizSpaceRepository {
  _Stub({this.draft, this.draftError, this.saveError})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final QuizDetailModel? draft;
  final MobileSessionException? draftError;
  final MobileSessionException? saveError;

  final List<Map<String, dynamic>> saved = [];
  final List<Map<String, dynamic>> created = [];

  @override
  Future<QuizDetailModel> loadQuizEditDraft(String quizId) async {
    if (draftError != null) throw draftError!;
    return draft!;
  }

  @override
  Future<QuizDetailModel> updateOwnQuiz({
    required String quizId,
    required String title,
    required String description,
    required String category,
    required List<Map<String, dynamic>> questions,
    int? timeLimit,
    String? essayGradingMode,
    String? coverUrl,
  }) async {
    if (saveError != null) throw saveError!;
    saved.add({
      'quiz_id': quizId,
      'title': title,
      'description': description,
      'category': category,
      'questions': questions,
    });
    return QuizDetailModel.fromMap({
      'id': quizId,
      'title': title,
      'description': description,
      'category': category,
      'questions': questions,
    });
  }

  @override
  Future<QuizDetailModel> createQuiz({
    required String title,
    required String description,
    required String category,
    required List<Map<String, dynamic>> questions,
    String? classroomId,
    int timeLimit = 0,
    String essayGradingMode = 'manual',
    String coverUrl = '',
  }) async {
    created.add({'title': title, 'classroomId': classroomId});
    return QuizDetailModel.fromMap({'id': 'new', 'title': title});
  }
}

QuizDetailModel _mine() => QuizDetailModel.fromMap({
      'id': 'quiz-mine',
      'title': 'عواصم العالم',
      'description': 'أسئلة على العواصم',
      'category': 'جغرافيا',
      'questions': [
        {
          'id': 'q1',
          'question': 'عاصمة مصر؟',
          'options': ['القاهرة', 'الجيزة'],
          'correctIndex': 0,
          'correctAnswer': 'القاهرة',
        },
        {
          'id': 'q2',
          'question': 'عاصمة فرنسا؟',
          'options': ['ليون', 'باريس'],
          'correctIndex': 1,
          'correctAnswer': 'باريس',
        },
      ],
    });

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
}

Future<void> _pump(WidgetTester tester, _Stub stub) async {
  tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Scaffold(
      body: Navigator(
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: QuizCreatorScreen(repository: stub, initialQuizId: 'quiz-mine'),
          ),
        ),
      ),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

/// Publish lives on the wizard's review step: walk التالي until the
/// save action is the nav bar's primary button, then tap it.
Future<void> _tapSave(WidgetTester tester) async {
  final save = find.text('احفظ التعديل');
  for (var i = 0; i < 3 && save.evaluate().isEmpty; i++) {
    await tester.tap(find.text('التالي'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }
  await tester.tap(save);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('a maker opens his own quiz filled, keeps the key, and saves the change',
      (tester) async {
    final stub = _Stub(draft: _mine());
    await _pump(tester, stub);

    // Filled from the draft, not an empty creator: basics first, then
    // the questions step holds the quiz as it was left.
    expect(find.text('تعديل الاختبار'), findsOneWidget);
    expect(find.text('عواصم العالم'), findsOneWidget);
    await tester.tap(find.text('التالي'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('عاصمة مصر؟'), findsOneWidget);
    expect(find.text('عاصمة فرنسا؟'), findsOneWidget);
    expect(find.text('باريس'), findsOneWidget);

    // Change one question and save.
    await tester.enterText(find.widgetWithText(TextField, 'عاصمة مصر؟'), 'عاصمة مصر الحالية؟');
    await tester.pump();
    await _tapSave(tester);

    expect(stub.created, isEmpty, reason: 'an edit must not publish a new quiz');
    expect(stub.saved, hasLength(1));
    final sent = stub.saved.single;
    expect(sent['quiz_id'], 'quiz-mine');
    expect(sent['title'], 'عواصم العالم');
    final questions = (sent['questions'] as List).cast<Map<String, dynamic>>();
    expect(questions, hasLength(2));
    expect(questions.first['question'], 'عاصمة مصر الحالية؟');
    expect(questions.first['id'], 'q1', reason: 'the question keeps the row its key is on');
    // The key the maker never touched is still the second option of question two.
    expect(questions[1]['correctAnswer'], 'باريس');
    expect((questions[1]['options'] as List), ['ليون', 'باريس'],
        reason: 'a two-option question stays two options, not four with two blanks');
    expect(find.text('اتحفظ التعديل'), findsOneWidget);
  });

  testWidgets('the server refusing the save is shown, and nothing claims success',
      (tester) async {
    final stub = _Stub(
      draft: _mine(),
      saveError: const MobileSessionException('الاختبار ده مش من اختباراتك، فمش هينفع تعدله.'),
    );
    await _pump(tester, stub);

    await _tapSave(tester);

    // The refusal is pinned above the wizard nav, on the review step.
    expect(find.text('الاختبار ده مش من اختباراتك، فمش هينفع تعدله.'), findsOneWidget);
    expect(find.text('اتحفظ التعديل'), findsNothing);
    expect(stub.created, isEmpty);
  });

  testWidgets('a draft the server refuses leaves no form to publish from', (tester) async {
    final stub = _Stub(
      draftError: const MobileSessionException('الاختبار ده مش من اختباراتك، فمش هينفع تعدله.'),
    );
    await _pump(tester, stub);

    expect(find.text('الاختبار ده مش من اختباراتك، فمش هينفع تعدله.'), findsOneWidget);

    // Even with a title and a complete question typed in, save cannot
    // publish a new quiz or overwrite the quiz it could not open.
    await tester.enterText(find.byType(TextFormField).first, 'اختبار جديد');
    await tester.pump();
    await tester.tap(find.text('التالي'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).at(0), 'سؤال؟');
    await tester.enterText(find.byType(TextField).at(1), 'أ');
    await tester.enterText(find.byType(TextField).at(2), 'ب');
    await tester.pump();
    await _tapSave(tester);

    expect(stub.saved, isEmpty);
    expect(stub.created, isEmpty);
  });
}
