// The discover page's order is a decision the person can make, and the default is
// the newest. The rows are the ones the server already sent: the other three
// orders sort those, they do not ask again.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/discover_screen.dart';

QuizModel _quiz(
  String id,
  String title, {
  required String createdAt,
  double rating = 0,
  int plays = 0,
  String category = 'علوم',
}) =>
    QuizModel.fromMap({
      'id': id,
      'title': title,
      'category': category,
      'avg_rating': rating,
      'total_plays': plays,
      'created_at': createdAt,
      'questions_count': 5,
    });

class _Stub extends QuizSpaceRepository {
  _Stub(this.rows)
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final List<QuizModel> rows;
  int reads = 0;

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
      {String search = '',
      String category = '',
      String tag = '',
      int limit = 20, int offset = 0}) async {
    reads += 1;
    return rows;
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

/// The titles in the order they are laid out on the page, top to bottom.
List<String> _titles(WidgetTester tester, List<String> candidates) {
  final found = <(double, String)>[];
  for (final title in candidates) {
    final finder = find.text(title);
    if (finder.evaluate().isEmpty) continue;
    found.add((tester.getTopLeft(finder.first).dy, title));
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final row in found) row.$2];
}

Future<void> _choose(WidgetTester tester, String label) async {
  final chip = find.text(label);
  await tester.ensureVisible(chip);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(chip);
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  setUpAll(_loadFonts);

  // Five orders, different answers, so a control that does nothing cannot
  // pass by accident.
  final rows = [
    _quiz('a', 'أ', createdAt: '2026-12-01T10:00:00Z', rating: 4.9, plays: 10),
    _quiz('b', 'ب', createdAt: '2026-12-03T10:00:00Z', rating: 3.0, plays: 50),
    _quiz('c', 'ج', createdAt: '2026-12-02T10:00:00Z', rating: 4.0, plays: 100),
  ];
  const titles = ['أ', 'ب', 'ج'];

  testWidgets(
      'the default order is the newest, and every order is one tap away',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 1250 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _Stub(rows);
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(body: DiscoverScreen(repository: repository)),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // Newest first, with the control saying so.
    expect(_titles(tester, titles), ['ب', 'ج', 'أ']);
    expect(find.text('الترتيب'), findsOneWidget);

    await _choose(tester, 'الأعلى تقييمًا');
    expect(_titles(tester, titles), ['أ', 'ج', 'ب']);

    await _choose(tester, 'الأكثر حلًا');
    expect(_titles(tester, titles), ['ج', 'ب', 'أ']);

    await _choose(tester, 'أبجديًا');
    expect(_titles(tester, titles), ['أ', 'ب', 'ج']);

    await _choose(tester, 'الأحدث');
    expect(_titles(tester, titles), ['ب', 'ج', 'أ']);

    // Three different orders, one read: the control sorts what is on the page.
    expect(repository.reads, 1);
  });
}
