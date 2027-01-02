// Create-surface rotation, 3rd pass slice A: member-facing text on
// the chooser can no longer be a raw English exception/link or a
// bidi-spoofed label, a discard still in flight cannot label or
// block a different saved draft, the draft-replacement warning shows
// even without a continue door, the restorable card is honest about
// which door is busy, an AI result arriving under a covering route
// is held instead of dropped (and a source swap drops the previous
// source's held result), and the manual screen's back return fires
// once per fumble.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/quiz_creation_screens.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/ai_depth_widgets.dart';

class _FakeGenerator implements QuizAiGenerator {
  Completer<GeneratedQuizResult>? pending;

  Future<GeneratedQuizResult> _run() {
    pending = Completer<GeneratedQuizResult>();
    return pending!.future;
  }

  void complete() => pending!.complete(
        const GeneratedQuizResult(
          title: 't',
          description: '',
          questions: [],
          requestedCount: 0,
        ),
      );

  @override
  Future<GeneratedQuizResult> generateFromTopic({
    required String topic,
    required int count,
    String difficulty = '',
    String language = '',
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) =>
      _run();

  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) =>
      _run();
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
  tester.view.physicalSize = const Size(1080, 3600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _chooser({
  String? error,
  String? note,
  String? classroomName,
  bool extracting = false,
  bool hasDraft = false,
  VoidCallback? onContinueDraft,
  String? restorableTitle,
  VoidCallback? onRestoreDraft,
  Future<void> Function()? onDiscardDraft,
}) =>
    _app(QuizCreationChooserScreen(
      onSelect: (_) {},
      classroomName: classroomName,
      extracting: extracting,
      extractionNote: note,
      error: error,
      hasDraft: hasDraft,
      onContinueDraft: onContinueDraft,
      restorableDraftTitle: restorableTitle,
      restorableDraftQuestions: 3,
      onRestoreDraft: onRestoreDraft,
      onDiscardDraft: onDiscardDraft,
    ));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('member text: raw English, links and codes never reach the maker', () {
    const fallback = 'حصلت مشكلة.';
    expect(
      quizCreationMemberText(
        'SocketException: Failed host lookup https://example.com/x',
        fallback: fallback,
      ),
      fallback,
    );
    expect(quizCreationMemberText('500', fallback: fallback), fallback);
    expect(quizCreationMemberText(null, fallback: fallback), fallback);
    expect(quizCreationMemberText('   ', fallback: fallback), fallback);
    // An Arabic sentence keeps its words; the raw tail is cut.
    expect(
      quizCreationMemberText(
        'تعذر قراءة الملف: Exception: bad zip https://example.com',
        fallback: fallback,
      ),
      'تعذر قراءة الملف',
    );
    // A Latin file name inside an Arabic sentence is the maker's own.
    expect(
      quizCreationMemberText('بيتم رفع «lecture-1.pdf» دلوقتي',
          fallback: fallback),
      'بيتم رفع «lecture-1.pdf» دلوقتي',
    );
    // Bidi overrides and control codes are stripped, words kept.
    expect(
      quizCreationMemberText('خطأ\u202Eمخفي\u0007 في الرفع',
          fallback: fallback),
      'خطأمخفي في الرفع',
    );
    // Bounded, surrogate-safe.
    final long = quizCreationMemberText('س${'😀' * 900}', fallback: fallback);
    expect(long.runes.length, 600);
    expect(long.endsWith('…'), isTrue);
  });

  test('label text: one clean line, Latin kept, no spoofing chars', () {
    expect(quizCreationLabelText('Biology\n101'), 'Biology 101');
    expect(quizCreationLabelText('ملف\u202Efdp.exe'), 'ملفfdp.exe');
    expect(quizCreationLabelText('  فصل   النور  '), 'فصل النور');
    expect(quizCreationLabelText('\u202E\n'), isEmpty);
    final capped = quizCreationLabelText('😀' * 50, maxRunes: 10);
    expect(capped.runes.length, 10);
    expect(capped.endsWith('…'), isTrue);
  });

  testWidgets('chooser shows Arabic fallback, hides a raw English note',
      (tester) async {
    _tall(tester);
    await tester.pumpWidget(_chooser(
      error: 'HandshakeException: CERTIFICATE_VERIFY_FAILED',
      note: 'job 42 queued at https://worker.example',
      classroomName: 'فصل\nالنور\u202E',
    ));
    await tester.pump();
    expect(find.text('حصلت مشكلة وإحنا بنجهّز الاختبار.'), findsOneWidget);
    expect(find.textContaining('Handshake'), findsNothing);
    expect(find.textContaining('worker.example'), findsNothing);
    expect(find.textContaining('فصل النور'), findsOneWidget);
  });

  testWidgets('a stale discard cannot label or block a different draft',
      (tester) async {
    _tall(tester);
    final firstDiscard = Completer<void>();
    var discards = 0;
    Widget screen(String title, Future<void> Function() onDiscard) => _chooser(
          restorableTitle: title,
          onRestoreDraft: () {},
          onDiscardDraft: onDiscard,
        );
    await tester.pumpWidget(screen('مسودة قديمة', () {
      discards++;
      return firstDiscard.future;
    }));
    await tester.pump();
    await tester.tap(find.text('ابدأ من جديد'));
    await tester.pump();
    expect(find.text('بيتمسح...'), findsOneWidget);
    // The spinner is not on restore: restore is closed, not working.
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // A different draft is offered while the old delete still runs.
    await tester.pumpWidget(screen('مسودة جديدة', () async => discards++));
    await tester.pump();
    expect(find.text('بيتمسح...'), findsNothing);
    await tester.tap(find.text('ابدأ من جديد'));
    await tester.pump();
    expect(discards, 2);

    // The old delete now fails: its failure is not the new card's.
    firstDiscard.completeError(StateError('gone'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('ما عرفناش نمسح'), findsNothing);
  });

  testWidgets(
      'draft warning shows even with no continue door; '
      'discard-only card does not ask to continue', (tester) async {
    _tall(tester);
    await tester.pumpWidget(_chooser(
      hasDraft: true,
      restorableTitle: 'مسودة',
      onDiscardDraft: () async {},
    ));
    await tester.pump();
    expect(find.text('عندك مسودة شغالة'), findsOneWidget);
    expect(find.text('كمّل المسودة'), findsNothing);
    expect(find.textContaining('هتتمسح من الجهاز'), findsOneWidget);
    expect(find.textContaining('تكمّل من مكان ما وقفت؟'), findsNothing);
  });

  testWidgets('extracting copy names restore only when it is offered',
      (tester) async {
    _tall(tester);
    await tester.pumpWidget(_chooser(
      extracting: true,
      restorableTitle: 'مسودة',
      onRestoreDraft: () {},
    ));
    await tester.pump();
    expect(find.textContaining('تستعيد المحفوظة'), findsOneWidget);
  });

  testWidgets(
      'AI result arriving under a covering route is held, '
      'then handed back when the page is current again', (tester) async {
    _tall(tester);
    final generator = _FakeGenerator();
    final draft = CreatorAiDraft();
    addTearDown(draft.dispose);
    String? landed;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => Column(children: [
        Text(landed ?? 'لسه'),
        ElevatedButton(
          onPressed: () async {
            final result =
                await Navigator.of(context).push<QuizAiGenerationResult>(
              MaterialPageRoute(
                builder: (_) => QuizTopicGenerationScreen(
                  generator: generator,
                  draft: draft,
                ),
              ),
            );
            landed = result?.sourceLabel;
          },
          child: const Text('افتح'),
        ),
      ]),
    )));
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'أساسيات الكيمياء');
    await tester.tap(find.text('توليد الاختبار الآن'));
    await tester.pump();

    // A dialog/route covers the page before the questions arrive.
    final navigator =
        tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.push(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('غطا')),
    )));
    await tester.pumpAndSettle();
    generator.complete();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('غطا'), findsOneWidget);
    expect(landed, isNull);

    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('غطا'), findsNothing);
    expect(landed, 'الموضوع');
  });

  testWidgets('swapping the AI source drops the previous held result',
      (tester) async {
    _tall(tester);
    final generator = _FakeGenerator();
    final draft = CreatorAiDraft();
    draft.pastedText.text =
        'نص تعليمي طويل كفاية عشان تتولد منه أسئلة كتير هنا';
    addTearDown(draft.dispose);
    final source = ValueNotifier<int>(0);
    addTearDown(source.dispose);
    String? landed;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => Column(children: [
        Text(landed ?? 'لسه'),
        ElevatedButton(
          onPressed: () async {
            final result =
                await Navigator.of(context).push<QuizAiGenerationResult>(
              MaterialPageRoute(
                builder: (_) => ValueListenableBuilder<int>(
                  valueListenable: source,
                  builder: (_, which, __) => which == 0
                      ? QuizTopicGenerationScreen(
                          generator: generator, draft: draft)
                      : QuizTextGenerationScreen(
                          generator: generator, draft: draft),
                ),
              ),
            );
            landed = result?.sourceLabel;
          },
          child: const Text('افتح'),
        ),
      ]),
    )));
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'أساسيات الكيمياء');
    await tester.tap(find.text('توليد الاختبار الآن'));
    await tester.pump();
    final navigator =
        tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.push(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('غطا')),
    )));
    await tester.pumpAndSettle();
    generator.complete();
    await tester.pump(const Duration(milliseconds: 300));

    // The page behind the cover becomes the pasted-text source.
    source.value = 1;
    await tester.pump();
    navigator.pop();
    await tester.pumpAndSettle();
    // Still on the (new) source page: the topic result did not land.
    expect(landed, isNull);
    expect(find.text('توليد الأسئلة من النص'), findsOneWidget);

    await tester.tap(find.text('توليد الأسئلة من النص'));
    await tester.pump();
    generator.complete();
    await tester.pumpAndSettle();
    expect(landed, 'النص الملصق');
  });

  testWidgets('manual back return fires once per fumble, then again',
      (tester) async {
    _tall(tester);
    var backs = 0;
    await tester.pumpWidget(_app(QuizManualCreatorScreen(
      onBackToChooser: () => backs++,
      child: const Text('يدوي'),
    )));
    await tester.pump();
    final navigator =
        tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.maybePop());
    unawaited(navigator.maybePop());
    await tester.pump();
    expect(backs, 1);
    await tester.pump(const Duration(milliseconds: 500));
    unawaited(navigator.maybePop());
    await tester.pump();
    expect(backs, 2);
  });
}
