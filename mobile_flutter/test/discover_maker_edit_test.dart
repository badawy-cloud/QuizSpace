// The pencil on استكشاف belongs to the quiz's own maker, and nowhere else.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';

QuizModel _quiz(String id, String title, String creatorId) => QuizModel.fromMap({
      'id': id,
      'title': title,
      'creator_id': creatorId,
      'category': 'علوم',
      'created_at': '2026-12-01T10:00:00Z',
      'questions_count': 5,
    });

class _Stub extends QuizSpaceRepository {
  _Stub({required this.viewerId, required this.rows})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final String viewerId;
  final List<QuizModel> rows;

  @override
  Future<ProfileModel?> cachedOwnProfile() async => _profile();

  @override
  Future<ProfileModel> loadOwnProfile() async => _profile();

  ProfileModel _profile() => ProfileModel.fromMaps(
        id: viewerId,
        user: const {'name': 'يوسف'},
        quizzes: const [],
        completions: const [],
      );

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async =>
      rows;

  @override
  Future<QuizDetailModel> loadQuizEditDraft(String quizId) async =>
      QuizDetailModel.fromMap({
        'id': quizId,
        'title': 'اختباري',
        'category': 'علوم',
        'questions': [
          {'id': 'q1', 'question': 'سؤال', 'options': ['أ', 'ب'], 'correctIndex': 0},
        ],
      });
}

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
  tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Scaffold(body: DiscoverScreen(repository: stub)),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(_loadFonts);

  final rows = [
    _quiz('mine', 'اختباري', 'uid-me'),
    _quiz('other', 'اختبار حد تاني', 'uid-someone'),
  ];

  testWidgets('the pencil is on his own card only', (tester) async {
    await _pump(tester, _Stub(viewerId: 'uid-me', rows: rows));
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
  });

  testWidgets('someone else sees no pencil at all', (tester) async {
    await _pump(tester, _Stub(viewerId: 'uid-nobody', rows: rows));
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
  });

  testWidgets('the pencil opens his quiz in the creator, already filled',
      (tester) async {
    await _pump(tester, _Stub(viewerId: 'uid-me', rows: rows));

    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));

    expect(find.text('تعديل الاختبار'), findsOneWidget);
    expect(find.text('اختباري'), findsOneWidget,
        reason: 'the title field arrived filled, not an empty form');
  });
}
