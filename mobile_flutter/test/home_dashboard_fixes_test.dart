// Home/dashboard rotation fixes: no «no results» flash during the
// search debounce, a stale search answer never lands under a new
// query, and a duplicated quiz id renders (and counts) once.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';

QuizModel _quiz(String id, String title,
        {double averageRating = 0, int ratingsCount = 0}) =>
    QuizModel(
      id: id,
      title: title,
      description: '',
      category: 'علوم',
      totalPlays: 5,
      averageRating: averageRating,
      ratingsCount: ratingsCount,
      questionsCount: 3,
      timeLimit: 0,
    );

ProfileModel _profile(List<QuizModel> quizzes,
        {String id = 'me',
        String name = '  يوسف  ',
        bool isPremium = false,
        List<CompletionModel> completions = const []}) =>
    ProfileModel(
      id: id,
      name: name,
      customId: 'youssef',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: isPremium,
      isFounder: false,
      xp: 0,
      createdQuizzes: quizzes,
      completions: completions,
    );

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

Widget _home(
  ProfileModel profile, {
  Future<List<QuizModel>> Function(
          {required String search, required String category})?
      onSearch,
  Future<void> Function()? onRefresh,
}) =>
    MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(
        body: HomeDashboardView(
          profile: profile,
          onRefresh: onRefresh ?? () async {},
          onShowTakers: (_) {},
          onSearch: onSearch,
        ),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('duplicated quiz id renders once per surface, name trimmed',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_home(_profile([
      _quiz('dup', 'اختبار مكرر'),
      _quiz('dup', 'اختبار مكرر'),
      _quiz('other', 'اختبار تاني'),
    ])));
    await tester.pump(const Duration(milliseconds: 600));

    // Once in the continue rail, once as a card — not twice in each.
    expect(find.text('اختبار مكرر'), findsNWidgets(2));
    // Greeting words render trimmed: «يوسف» alone, no padded variant.
    expect(find.text('يوسف'), findsOneWidget);
  });

  testWidgets('no empty-state flash while the search debounce is pending',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_home(
      _profile([_quiz('mine', 'اختباري')]),
      onSearch: ({required search, required category}) async => const [],
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('بحث سريع'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'فيزياء');
    // Inside the 350ms debounce: the server has not been asked yet.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('مفيش نتائج للبحث ده'), findsNothing,
        reason: 'empty state flashed before the search ran');
    // Debounce fires, the (empty) answer lands, now the empty state is due.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('مفيش نتائج للبحث ده'), findsOneWidget);
  });

  testWidgets('a stale search answer does not land under the new query',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final first = Completer<List<QuizModel>>();
    var calls = 0;
    await tester.pumpWidget(_home(
      _profile([_quiz('mine', 'اختباري')]),
      onSearch: ({required search, required category}) {
        calls++;
        if (calls == 1) return first.future;
        return Future.value([_quiz('new', 'نتيجة البحث الجديد')]);
      },
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('بحث سريع'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'أول');
    await tester.pump(const Duration(milliseconds: 500)); // first request out
    await tester.enterText(find.byType(TextField), 'تاني');
    await tester.pump(const Duration(milliseconds: 500)); // second answers
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('نتيجة البحث الجديد'), findsOneWidget);
    // The first request finally answers: it must be dropped.
    first.complete([_quiz('old', 'نتيجة قديمة')]);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('نتيجة قديمة'), findsNothing);
    expect(find.text('نتيجة البحث الجديد'), findsOneWidget);
  });

  testWidgets('first search keystroke keeps text and focus', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_home(
      _profile([_quiz('mine', 'اختباري')]),
      onSearch: ({required search, required category}) async => const [],
    ));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('بحث سريع'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 100));
    // The first letter hides the continue rail and shifts every
    // header index; the field must survive that rebuild.
    await tester.enterText(find.byType(TextField), 'ف');
    await tester.pump(const Duration(milliseconds: 100));
    final editable =
        tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.controller.text, 'ف');
    expect(editable.focusNode.hasFocus, isTrue);
  });

  testWidgets('old results leave when the query changes', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_home(
      _profile([_quiz('mine', 'اختباري')]),
      onSearch: ({required search, required category}) async =>
          [_quiz('r-$search', 'نتيجة $search')],
    ));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('بحث سريع'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'أول');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('نتيجة أول'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'تاني');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('نتيجة أول'), findsNothing,
        reason: 'stale results shown under the new query');
  });

  testWidgets('account change clears the search', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_home(
      _profile([_quiz('mine', 'اختباري')]),
      onSearch: ({required search, required category}) async =>
          [_quiz('r', 'نتيجة البحث')],
    ));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('بحث سريع'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'فيزياء');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('نتيجة البحث'), findsOneWidget);

    await tester.pumpWidget(_home(
      _profile([_quiz('theirs', 'اختبار العضو التاني')], id: 'other'),
      onSearch: ({required search, required category}) async => const [],
    ));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('نتيجة البحث'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('بحث سريع'), findsOneWidget);
  });

  testWidgets('rating is weighted, empty completions show no accuracy',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_home(_profile(
      [
        _quiz('a', 'أ', averageRating: 5, ratingsCount: 1),
        _quiz('b', 'ب', averageRating: 1, ratingsCount: 9),
      ],
      isPremium: true,
      completions: const [CompletionModel(score: 0, totalQuestions: 0)],
    )));
    await tester.pump(const Duration(milliseconds: 900));
    // Weighted: (5*1 + 1*9) / 10 = 1.4, not the plain mean 3.0.
    expect(find.textContaining('1.4'), findsOneWidget);
    expect(find.textContaining('3.0'), findsNothing);
    expect(find.text('الدقة —'), findsOneWidget);
    expect(find.textContaining('0%'), findsNothing);
    // Premium without a known plan name is not «diamond».
    expect(find.text('عضو مميز'), findsOneWidget);
    expect(find.text('خطة الماسية'), findsNothing);
  });

  testWidgets('pull to refresh works on short content', (tester) async {
    _phone(tester);
    var refreshes = 0;
    await tester.pumpWidget(_home(
      _profile(const []),
      onRefresh: () async => refreshes++,
    ));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.drag(find.byType(ListView).first, const Offset(0, 320));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 600));
    expect(refreshes, 1);
  });

  testWidgets('greeting survives a narrow phone and a long name',
      (tester) async {
    tester.view.physicalSize = const Size(320 * 3, 700 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_home(_profile(
      [_quiz('mine', 'اختباري', averageRating: 4.5, ratingsCount: 3)],
      name: 'عبدالرحمنمحمدالشاذليالطويلجدا',
      isPremium: true,
    )));
    await tester.pump(const Duration(milliseconds: 900));
    expect(tester.takeException(), isNull);
  });
}
