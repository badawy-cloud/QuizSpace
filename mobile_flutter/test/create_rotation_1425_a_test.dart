// Create-surface rotation 1425 (agent A): the chooser's tap guard
// (double-tap must not stack two source screens or fire restore and
// discard together), a failed draft discard said out loud instead of
// dropped, no dead restorable-draft card, honest Arabic counts and
// error copy, and the AI-name lock following a parent rebuild.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_creation_screens.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/ai_depth_widgets.dart';

class _FakeGenerator implements QuizAiGenerator {
  @override
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(
        title: 't',
        description: '',
        questions: [],
        requestedCount: 0,
      );

  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(
        title: 't',
        description: '',
        questions: [],
        requestedCount: 0,
      );
}

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      home: Scaffold(body: home),
    );

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 3600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('restorable count label: clamped and pluralised', () {
    expect(quizRestorableDraftCountLabel(-5), 'من غير أسئلة');
    expect(quizRestorableDraftCountLabel(0), 'من غير أسئلة');
    expect(quizRestorableDraftCountLabel(1), 'سؤال واحد');
    expect(quizRestorableDraftCountLabel(2), 'سؤالين');
    expect(quizRestorableDraftCountLabel(3), '3 أسئلة');
    expect(quizRestorableDraftCountLabel(10), '10 أسئلة');
    expect(quizRestorableDraftCountLabel(11), '11 سؤال');
    expect(quizRestorableDraftCountLabel(100), '100 سؤال');
  });

  testWidgets('double-tap on a method selects it once; later tap works',
      (tester) async {
    _tall(tester);
    final selected = <QuizCreationMethod>[];
    await tester.pumpWidget(_app(QuizCreationChooserScreen(
      onSelect: selected.add,
    )));
    await tester.pump();
    final card = find.text(QuizCreationMethod.topic.title);
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.tap(card);
    await tester.pump();
    expect(selected, [QuizCreationMethod.topic]);

    // A deliberate tap after the guard window is not eaten.
    await tester
        .pump(quizCreationTapGuardWindow + const Duration(milliseconds: 50));
    await tester.tap(card);
    await tester.pump();
    expect(selected, [QuizCreationMethod.topic, QuizCreationMethod.topic]);
    await tester.pump(quizCreationTapGuardWindow);
  });

  testWidgets('restore then discard in one fumble fires only restore',
      (tester) async {
    _tall(tester);
    var restored = 0;
    var discarded = 0;
    await tester.pumpWidget(_app(QuizCreationChooserScreen(
      onSelect: (_) {},
      restorableDraftTitle: 'مسودة',
      restorableDraftQuestions: 2,
      onRestoreDraft: () => restored++,
      onDiscardDraft: () async => discarded++,
    )));
    await tester.pump();
    expect(find.textContaining('سؤالين'), findsOneWidget);
    await tester.tap(find.text('استعدها'));
    await tester.tap(find.text('ابدأ من جديد'));
    await tester.pump();
    expect(restored, 1);
    expect(discarded, 0);
    await tester.pump(quizCreationTapGuardWindow);
  });

  testWidgets('restore cannot race an in-flight discard', (tester) async {
    _tall(tester);
    var restored = 0;
    var discarded = 0;
    final gate = Completer<void>();
    await tester.pumpWidget(_app(QuizCreationChooserScreen(
      onSelect: (_) {},
      restorableDraftTitle: 'مسودة',
      restorableDraftQuestions: 1,
      onRestoreDraft: () => restored++,
      onDiscardDraft: () {
        discarded++;
        return gate.future;
      },
    )));
    await tester.pump();
    await tester.tap(find.text('ابدأ من جديد'));
    await tester.pump();
    // Past the tap-guard window, the discard is still in flight.
    await tester
        .pump(quizCreationTapGuardWindow + const Duration(milliseconds: 50));
    await tester.tap(find.text('استعدها'));
    await tester.tap(find.text('ابدأ من جديد'));
    await tester.pump();
    expect(discarded, 1);
    expect(restored, 0);
    gate.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed discard is said out loud, not dropped', (tester) async {
    _tall(tester);
    await tester.pumpWidget(_app(QuizCreationChooserScreen(
      onSelect: (_) {},
      restorableDraftTitle: 'مسودة',
      restorableDraftQuestions: 4,
      onRestoreDraft: () {},
      onDiscardDraft: () async => throw StateError('store unavailable'),
    )));
    await tester.pump();
    await tester.tap(find.text('ابدأ من جديد'));
    await tester.pump();
    await tester.pump();
    expect(
        find.textContaining('ما عرفناش نمسح المسودة المحفوظة'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(quizCreationTapGuardWindow);
  });

  testWidgets('no dead restorable card; only wired doors show', (tester) async {
    _tall(tester);
    await tester.pumpWidget(_app(QuizCreationChooserScreen(
      onSelect: (_) {},
      restorableDraftTitle: 'مسودة',
      restorableDraftQuestions: 3,
    )));
    await tester.pump();
    expect(find.text('فيه مسودة محفوظة على الجهاز'), findsNothing);
    expect(find.text('استعدها'), findsNothing);
    expect(find.text('ابدأ من جديد'), findsNothing);

    await tester.pumpWidget(_app(QuizCreationChooserScreen(
      onSelect: (_) {},
      restorableDraftTitle: 'مسودة',
      restorableDraftQuestions: 3,
      onDiscardDraft: () async {},
    )));
    await tester.pump();
    expect(find.text('فيه مسودة محفوظة على الجهاز'), findsOneWidget);
    expect(find.text('استعدها'), findsNothing);
    expect(find.text('ابدأ من جديد'), findsOneWidget);
  });

  testWidgets('error copy does not invite a closed method while extracting',
      (tester) async {
    _tall(tester);
    await tester.pumpWidget(_app(QuizCreationChooserScreen(
      onSelect: (_) {},
      extracting: true,
      sourceFileName: 'ملف.pdf',
      error: 'حصلت مشكلة',
    )));
    await tester.pump();
    expect(find.textContaining('مقفولة لحد ما شغل الملف يخلص'), findsWidgets);
    expect(find.textContaining('جرّب الطريقة تاني'), findsNothing);

    await tester.pumpWidget(_app(QuizCreationChooserScreen(
      onSelect: (_) {},
      error: 'حصلت مشكلة',
    )));
    await tester.pump();
    expect(find.textContaining('جرّب الطريقة تاني'), findsOneWidget);
  });

  testWidgets('AI-name lock follows a parent rebuild without a reader',
      (tester) async {
    _tall(tester);
    final draft = CreatorAiDraft();
    addTearDown(draft.dispose);
    Widget screen(bool locked) => _app(QuizTopicGenerationScreen(
          generator: _FakeGenerator(),
          draft: draft,
          aiTitleLocked: locked,
          onToggleAiTitle: () {},
        ));
    await tester.pumpWidget(screen(false));
    await tester.pump();
    expect(find.text('مقفول للذكاء الاصطناعي'), findsNothing);

    // Draft reset / account switch behind the open page.
    await tester.pumpWidget(screen(true));
    await tester.pump();
    expect(find.text('مقفول للذكاء الاصطناعي'), findsOneWidget);
  });
}
