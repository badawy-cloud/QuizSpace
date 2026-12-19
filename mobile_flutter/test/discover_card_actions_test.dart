// Who may act on a card, and what they are offered.
//
// The gate is the web's: a signed-in account may act on a quiz it made, an admin on
// any. Nothing is drawn for anyone who would be refused, and the delete itself is
// the server's decision, not the card's.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';

QuizModel _quiz(String id, String title, String creatorId) => QuizModel.fromMap({
      'id': id,
      'title': title,
      'creator_id': creatorId,
      'category': 'علوم',
      'created_at': '2026-12-01T10:00:00Z',
      'questions_count': 5,
    });

ProfileModel _viewer({required String id, required bool admin}) => ProfileModel.fromMaps(
      id: id,
      user: {'name': 'يوسف', 'is_admin': admin},
      quizzes: const [],
      completions: const [],
    );

class _Stub extends QuizSpaceRepository {
  _Stub({required this.viewer, required this.rows, this.ownerDeleteSucceeds = true})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final ProfileModel viewer;
  final List<QuizModel> rows;

  /// What delete_owned_quiz answers. False is the server saying the quiz is not
  /// the caller's, which is the case an admin's card has to fall back from.
  final bool ownerDeleteSucceeds;
  final List<String> deleted = [];
  final List<String> adminDeleted = [];

  @override
  Future<ProfileModel?> cachedOwnProfile() async => viewer;

  @override
  Future<ProfileModel> loadOwnProfile() async => viewer;

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async =>
      rows;

  @override
  Future<bool> deleteQuiz(String quizId) async {
    deleted.add(quizId);
    return ownerDeleteSucceeds;
  }

  @override
  Future<bool> adminDeleteQuiz(String quizId) async {
    adminDeleted.add(quizId);
    return true;
  }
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

  testWidgets('an admin may edit, delete and see takers on any card', (tester) async {
    await _pump(tester, _Stub(viewer: _viewer(id: 'uid-admin', admin: true), rows: rows));

    expect(find.byIcon(Icons.edit_outlined), findsNWidgets(2));
    expect(find.byIcon(Icons.people_alt_outlined), findsNWidgets(2));
    // The web offers an admin the delete on any quiz, and the server decides
    // which path it takes, so the app offers the same button.
    expect(find.byIcon(Icons.delete_outline_rounded), findsNWidgets(2));
  });

  testWidgets('an admin deleting someone else\'s quiz falls back to the admin path',
      (tester) async {
    final stub = _Stub(
        viewer: _viewer(id: 'uid-admin', admin: true), rows: rows, ownerDeleteSucceeds: false);
    await _pump(tester, stub);

    await tester.ensureVisible(find.byIcon(Icons.delete_outline_rounded).last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.delete_outline_rounded).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('احذف'));
    await tester.pump(const Duration(milliseconds: 400));

    // The maker's path refused, so the admin's path is what actually deleted it.
    expect(stub.deleted, ['other']);
    expect(stub.adminDeleted, ['other']);
    expect(find.text('اختبار حد تاني'), findsNothing);
  });

  testWidgets('a maker may edit, delete and see takers on his own card',
      (tester) async {
    await _pump(tester, _Stub(viewer: _viewer(id: 'uid-me', admin: false), rows: rows));

    expect(find.byIcon(Icons.people_alt_outlined), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
    // The maker's own quiz is edited in the creator screen, which the app has now.
    expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
  });

  testWidgets('someone else\'s quiz offers nothing to a plain account', (tester) async {
    await _pump(tester, _Stub(viewer: _viewer(id: 'uid-me', admin: false),
        rows: [_quiz('other', 'اختبار حد تاني', 'uid-someone')]));

    expect(find.byIcon(Icons.people_alt_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
  });

  testWidgets('delete asks first, then the server is called and the card goes',
      (tester) async {
    final stub = _Stub(viewer: _viewer(id: 'uid-me', admin: false), rows: rows);
    await _pump(tester, stub);

    await tester.ensureVisible(find.byIcon(Icons.delete_outline_rounded));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('تحذف الاختبار؟'), findsOneWidget);
    expect(stub.deleted, isEmpty, reason: 'the quiz was deleted before asking');

    await tester.tap(find.text('احذف'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(stub.deleted, ['mine']);
    expect(find.text('اختباري'), findsNothing);
    expect(find.text('اختبار حد تاني'), findsOneWidget);
  });
}
