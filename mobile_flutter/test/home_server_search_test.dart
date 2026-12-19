// The home page's search asks the server, and the header bell stands
// behind the real notifications inbox.
//
// The page used to filter the quizzes it already had in memory: typing a word
// looked like a search and never left the phone. These two checks are the
// difference between a control that queries and one that pretends to.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';

QuizModel _quiz(String id, String title, {String category = 'علوم'}) => QuizModel(
      id: id,
      title: title,
      description: '',
      category: category,
      totalPlays: 0,
      averageRating: 0,
      questionsCount: 3,
      timeLimit: 0,
    );

const _profile = ProfileModel(
  id: 'me',
  name: 'يوسف',
  customId: 'youssef',
  bio: '',
  location: '',
  photoUrl: '',
  activeFrameId: '',
  isPremium: false,
  isFounder: false,
  xp: 0,
  createdQuizzes: [
    QuizModel(
      id: 'mine',
      title: 'اختباري القديم',
      description: '',
      category: 'علوم',
      totalPlays: 0,
      averageRating: 0,
      questionsCount: 2,
      timeLimit: 0,
    ),
  ],
  completions: [],
);

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<ProfileModel> loadOwnProfile() async => _profile;

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 0, coins: 0);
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

void main() {
  setUpAll(_loadFonts);

  testWidgets('typing in the home search asks the server', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final asked = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(
        body: HomeDashboardView(
          profile: _profile,
          onRefresh: () async {},
          onShowTakers: (_) {},
          onSearch: ({required search, required category}) async {
            asked.add('$search|$category');
            return [_quiz('server', 'اختبار من السيرفر')];
          },
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    // The member's own quiz is on the page before any search.
    expect(find.text('اختباري القديم'), findsAtLeastNWidgets(1));

    await tester.tap(find.text('بحث سريع'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'فيزياء');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));

    expect(asked, ['فيزياء|'], reason: 'the search never reached the server');
    expect(find.text('اختبار من السيرفر'), findsOneWidget,
        reason: 'the server result is not on the page');
    expect(find.text('اختباري القديم'), findsNothing,
        reason: 'the page is still filtering the quizzes it had in memory');
  });

  testWidgets('the shell header bell stands behind the real inbox',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: NativeAppShell(repository: _Stub()),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget,
        reason: 'the bell opens the notifications inbox now');
    expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
  });
}
