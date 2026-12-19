// The start envelope of «كلمة السر»: logo, how to play, the member's own
// ladder numbers, and the one hero action — with no daily-limit copy,
// because level games play and pay all the time. Seed capture mode has no
// envelope at all: a seeded board is not a stage.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/game_logos.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  int progressReads = 0;

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() async {
    progressReads += 1;
    return const SecretWordProgress(cleared: {1: 3, 2: 2}, openStage: 3);
  }
}

/// The arcade's own faces, so the envelope is measured with the letters it
/// will really draw.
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

Future<void> _pump(WidgetTester tester, Widget home,
    {bool disableAnimations = false}) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    locale: const Locale('ar'),
    builder: (context, child) => Directionality(
      textDirection: TextDirection.rtl,
      child: MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(disableAnimations: disableAnimations),
        child: child!,
      ),
    ),
    home: Scaffold(body: SafeArea(child: home)),
  ));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
      'the envelope opens on the logo, honest progress and ابدأ اللعب, '
      'with no daily copy', (tester) async {
    final stub = _Stub();
    await _pump(tester, SecretWordScreen(repository: stub));

    // Progress loaded behind the envelope; opening it never waits on it.
    expect(stub.progressReads, 1);
    expect(find.byType(QsSecretWordLogo), findsWidgets);
    expect(find.text('ابدأ اللعب'), findsOneWidget);
    expect(find.textContaining('اسحب على حروف الكلمات'), findsOneWidget);
    // The member's own numbers: stage 3 open, two cleared, five stars.
    expect(find.text('3 من 30'), findsOneWidget);
    expect(find.text('مراحل خلصتها'), findsOneWidget);
    expect(find.text('نجومك من المراحل'), findsOneWidget);
    // Play and rewards stay open: nothing counts days or attempts.
    for (final banned in ['اليوم', 'يومي', 'محاولات', 'بكرة']) {
      expect(find.textContaining(banned), findsNothing,
          reason: 'daily-limit copy "$banned" on the start envelope');
    }

    await tester.tap(find.text('ابدأ اللعب'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ابدأ اللعب'), findsNothing);
    expect(find.byKey(const Key('secret-word-board')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('seed capture mode has no envelope and reads no progress',
      (tester) async {
    final stub = _Stub();
    await _pump(tester, SecretWordScreen(repository: stub, seed: 11));

    expect(find.text('ابدأ اللعب'), findsNothing);
    expect(find.byKey(const Key('secret-word-board')), findsOneWidget);
    expect(stub.progressReads, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion shows the whole title at once', (tester) async {
    await _pump(tester, SecretWordScreen(repository: _Stub()),
        disableAnimations: true);

    expect(find.text('ابدأ اللعب'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
