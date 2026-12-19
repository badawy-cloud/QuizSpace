// Parity Depth-2 captures: creator with essay + fields + draft banner,
// customization, error bank + smart review, result review with rating —
// phone width, light and dark. Review artifacts written to
// ../../shots/phase3/parity-depth2/ (outside the repo), not goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_depth_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/error_bank_screen.dart';
import 'package:quizspace_mobile/screens/profile_customization_screen.dart';
import 'package:quizspace_mobile/screens/quiz_creator_screen.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:quizspace_mobile/services/creator_draft_store.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity-depth2';

Widget _creator() {
  final essay = QuizQuestionDraft(type: 'essay');
  essay.question.text = 'اشرح دور الكبد في هضم الدهون وامتصاص الفيتامينات';
  essay.modelAnswer.text =
      'يفرز الكبد العصارة الصفراوية التي تستحلب الدهون وتسهل عمل الليباز، ويخزن الفيتامينات الذائبة في الدهون.';
  final mcq = QuizQuestionDraft();
  mcq.question.text = 'أي عضو يفرز الإنسولين؟';
  mcq.options[0].text = 'الكبد';
  mcq.options[1].text = 'البنكرياس';
  mcq.options[2].text = 'الطحال';
  mcq.options[3].text = 'الكلى';
  mcq.correctIndex = 1;
  return QuizCreatorForm(
    formKey: GlobalKey<FormState>(),
    titleController: TextEditingController(text: 'الجهاز الهضمي في الحيوان'),
    descriptionController:
        TextEditingController(text: 'مراجعة سريعة قبل امتحان الفسيولوجي'),
    categoryController: TextEditingController(text: 'فسيولوجي'),
    timeLimitController: TextEditingController(text: '30'),
    essayGradingMode: 'manual',
    onEssayGradingModeChanged: (_) {},
    coverUrl: '',
    coverNote: null,
    onPickCover: () async {},
    onSuggestTitle: () async {},
    restorableDraft: CreatorDraft(
      title: 'مسودة التشريح',
      description: '',
      category: 'عام',
      timeLimit: 0,
      essayGradingMode: 'manual',
      coverUrl: '',
      questions: const [
        {'type': 'mcq', 'text': 'سؤال', 'options': ['أ', 'ب']}
      ],
      savedAt: DateTime(2026, 12, 13),
    ),
    onRestoreDraft: () {},
    onDiscardDraft: () async {},
    questions: [mcq, essay],
    saving: false,
    error: null,
    onAddQuestion: () {},
    onAddEssayQuestion: () {},
    onRemoveQuestion: (_) {},
    onSave: () async {},
  );
}

Widget _customization() => ProfileCustomizationView(
      profile: const ProfileModel(
        id: 'me',
        name: 'يوسف بدوي',
        customId: 'youssef',
        bio: 'طالب طب بيطري، بحب التشريح والفسيولوجي',
        location: 'كفر الشيخ||social:visible',
        photoUrl: '',
        gender: 'male',
        birthdate: '2004-05-01',
        onboarded: true,
        isPremium: true,
        isFounder: false,
        xp: 2400,
        createdQuizzes: [],
        completions: [],
      ),
      badges: const VerificationBadgesResult(
        eligible: true,
        activeBadgeId: 'b2',
        badges: [
          VerificationBadgeOption(
              id: 'b1',
              name: 'Blue',
              nameAr: 'التوثيق الأزرق',
              imageUrl: '',
              descriptionAr: ''),
          VerificationBadgeOption(
              id: 'b2',
              name: 'Gold',
              nameAr: 'التوثيق الذهبي',
              imageUrl: '',
              descriptionAr: ''),
        ],
      ),
      frames: const [
        StoreItem(
          id: 'frame_free_1',
          type: 'frame',
          name: 'Free',
          nameAr: 'إطار النحاس',
          description: '',
          descriptionAr: '',
          pricePoints: 0,
          priceCoins: 0,
          priceEgp: 0,
          minPlan: '',
          featured: false,
          imageUrl: null,
          owned: true,
        ),
        StoreItem(
          id: 'frame_paid_1',
          type: 'frame',
          name: 'Royal',
          nameAr: 'الإطار الملكي',
          description: '',
          descriptionAr: '',
          pricePoints: 500,
          priceCoins: 0,
          priceEgp: 0,
          minPlan: '',
          featured: false,
          imageUrl: null,
          owned: false,
        ),
      ],
      onPickAvatar: () {},
      onPickCover: () {},
      onSaveFields: (_) async {},
      onEquipFrame: (_) async {},
      onPickBadge: (_) async {},
      onOpenStore: () {},
    );

Widget _errorBank() => ErrorBankView(
      items: const [
        ErrorBankItem(
          id: 'e1',
          quizId: 'quiz-1',
          quizTitle: 'تشريح الجهاز العظمي',
          questionId: 'q1',
          questionText: 'أكبر عظمة في جسم الحصان هي؟',
          options: ['الفخذ', 'العضد', 'الكتف'],
          userAnswer: 'العضد',
          correctAnswer: 'الفخذ',
          mistakeCount: 2,
        ),
        ErrorBankItem(
          id: 'e2',
          quizId: 'quiz-2',
          quizTitle: 'فسيولوجي الهضم',
          questionId: 'q7',
          questionText: 'أين يبدأ هضم النشا في الكلب؟',
          options: ['الفم', 'المعدة', 'الأمعاء الدقيقة'],
          userAnswer: 'المعدة',
          correctAnswer: 'الأمعاء الدقيقة',
          mistakeCount: 1,
        ),
      ],
      smart: const SmartReviewData(
        cards: [
          SmartReviewCard(
            topic: 'تشريح',
            attempts: 6,
            accuracy: 45,
            quizIds: ['quiz-1'],
          ),
          SmartReviewCard(
            topic: 'فسيولوجي',
            attempts: 4,
            accuracy: 58,
            quizIds: ['quiz-2'],
          ),
        ],
        windowDays: 60,
        currentCompleted: 9,
        currentAccuracy: 72,
        previousCompleted: 7,
        previousAccuracy: 61,
        accuracyChange: 11,
        completionChange: 2,
      ),
      smartFailed: false,
      onRefresh: () async {},
      onRetry: (_) {},
      onResolve: (_) {},
      onClearResolved: () {},
      onOpenQuiz: (_) {},
    );

Widget _result() => QuizResultView(
      quiz: const QuizDetailModel(
        id: 'quiz-1',
        title: 'تشريح الجهاز العظمي',
        description: '',
        questions: [
          QuizQuestionModel(
            id: 'q1',
            text: 'أكبر عظمة في جسم الحصان هي؟',
            options: ['الفخذ', 'العضد'],
            correctAnswer: '',
          ),
          QuizQuestionModel(
            id: 'q2',
            type: 'essay',
            text: 'اشرح وظيفة الغضروف المفصلي',
            options: [],
            correctAnswer: '',
          ),
        ],
        category: 'تشريح',
        timeLimit: 0,
        creatorName: '',
        totalPlays: 0,
        averageRating: 0,
      ),
      answers: const ['الفخذ', 'يقلل الاحتكاك ويمتص الصدمات'],
      verdicts: const {0: true},
      result: const {'score': 1, 'total_questions': 2},
      essayQuestions: const {1},
      correctAnswers: const {0: 'الفخذ'},
      ratings: const {'q1': 'like'},
      onRateQuestion: (_, __) async {},
      onOpenErrorBank: () {},
      onExit: () {},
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
  final icons =
      '${Platform.environment['HOME']}/workspace/quiz-space-work/tools/'
      'flutter-3.35.3/bin/cache/artifacts/material_fonts/'
      'MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(
          Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $_outDir/$name');
  });
}

Future<void> _render(
  WidgetTester tester,
  Widget screen,
  String name, {
  required ThemeData theme,
  bool scroll = false,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: screen)),
    ),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  if (scroll) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -1500));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }
  await _shoot(tester, name);
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    testWidgets('creator depth $label 390', (tester) async {
      await _render(tester, _creator(), 'creator-$label-390.png',
          theme: theme);
    });
    testWidgets('creator essay $label 390', (tester) async {
      await _render(tester, _creator(), 'creator-essay-$label-390.png',
          theme: theme, scroll: true);
    });
    testWidgets('customization $label 390', (tester) async {
      await _render(tester, _customization(), 'customization-$label-390.png',
          theme: theme);
    });
    testWidgets('customization fields $label 390', (tester) async {
      await _render(
          tester, _customization(), 'customization-fields-$label-390.png',
          theme: theme, scroll: true);
    });
    testWidgets('error bank $label 390', (tester) async {
      await _render(tester, _errorBank(), 'error-bank-$label-390.png',
          theme: theme);
    });
    testWidgets('result depth $label 390', (tester) async {
      await _render(tester, _result(), 'result-$label-390.png', theme: theme);
    });
  }
}
