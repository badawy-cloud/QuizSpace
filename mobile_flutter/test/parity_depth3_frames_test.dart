// Parity Depth-3A captures: Cosmo depth (toolbar, file/chart card,
// conversations, memory, quiz studio), mock exam setup/running/result,
// knowledge duel lobby/waiting/active/result, creator voice tab, and
// analytics depth + teacher view — phone width, light and dark. Review
// artifacts written to ../../shots/phase3/parity-depth3a/ (outside the
// repo), not goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/analytics_screen.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/screens/knowledge_duel_screen.dart';
import 'package:quizspace_mobile/screens/mock_exam_screen.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/ai_depth_widgets.dart';
import 'package:quizspace_mobile/widgets/cosmo_depth_widgets.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity-depth3a';

class _FakeGenerator extends QuizAiGenerator {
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
          title: 'اختبار', description: '', questions: []);

  @override
  Future<GeneratedQuizResult> generateFromPastedText({
    required String text,
    required int count,
    Set<String> types = const {'mcq', 'tf', 'essay'},
    void Function(int done, int total)? onProgress,
  }) async =>
      const GeneratedQuizResult(
          title: 'اختبار', description: '', questions: []);
}

Widget _cosmoChat() => CosmoView(
      messages: const [
        CosmoMessage(
            fromUser: true, text: 'اعمل لي ملف بدرجات الفصل ورسم بياني'),
        CosmoMessage(
          fromUser: false,
          text: 'تمام، جهزت لك الملف والرسم. تقدر تنزّله أو تنسخ محتواه.',
          file: CosmoFileAction(
            format: 'csv',
            title: 'درجات الفصل',
            content: 'الطالب,الدرجة\nأحمد,80\nسارة,92\nمحمود,67',
            chart: CosmoChartSpec(
              kind: 'bar',
              labels: ['أحمد', 'سارة', 'محمود'],
              series: [
                (name: 'الدرجات', values: [80, 92, 67]),
              ],
              unit: '%',
            ),
          ),
        ),
      ],
      sending: false,
      inputController: TextEditingController(),
      onSend: () async {},
      onConversations: () {},
      onNewChat: () {},
      onMemory: () {},
      onQuizStudio: () {},
      onReadAloud: (_, __) {},
    );

Widget _conversations() => CosmoConversationsView(
      loading: false,
      searching: false,
      error: null,
      active: [
        CosmoConversation(
            id: 'conv-1',
            title: 'شرح فسيولوجي الهضم في المجترات',
            updatedAt: DateTime.now()),
        CosmoConversation(
            id: 'conv-2',
            title: 'أسئلة تشريح الجهاز العظمي',
            updatedAt: DateTime.now().subtract(const Duration(days: 1))),
      ],
      archived: const [
        CosmoConversation(id: 'conv-3', title: 'محادثة من الترم اللي فات'),
      ],
      hits: null,
      currentId: 'conv-1',
      searchController: TextEditingController(),
      onSearch: (_) {},
      onNew: () {},
      onOpen: (_) {},
      onOpenHit: (_) {},
      onRename: (_) {},
      onToggleArchive: (_) {},
      onDelete: (_) {},
      onRetry: () {},
    );

Widget _memory() => CosmoMemoryView(
      loading: false,
      saving: false,
      error: null,
      settings: const CosmoMemorySettings(
          enabled: true, autoCaptureEnabled: true, retentionDays: 90),
      items: const [
        CosmoMemoryItem(
            id: 'm1',
            category: 'goal',
            content: 'بيذاكر لامتحان الفسيولوجي النهائي'),
        CosmoMemoryItem(
            id: 'm2',
            category: 'preference',
            content: 'بيفضل الشرح بالأمثلة العملية'),
      ],
      onChanged: (_) {},
      onDeleteItem: (_) {},
      onRetry: () {},
    );

Widget _studioOpener() => Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          onPressed: () => showCosmoQuizStudio(
            context,
            request: const CosmoQuizAction(
              topic: 'فسيولوجي الجهاز الهضمي',
              amount: 20,
              difficulty: 'صعب',
              mode: 'generate',
            ),
          ),
          child: const Text('افتح الاستوديو'),
        ),
      ),
    );

const _mockQuestions = [
  MockExamQuestion(
    key: 'q1',
    quizTitle: 'تشريح الجهاز الهضمي',
    text: 'أي عضو يفرز العصارة الصفراوية في المجترات؟',
    options: ['الكبد', 'الطحال', 'الكلى', 'القلب'],
  ),
  MockExamQuestion(
    key: 'q2',
    quizTitle: 'تشريح الجهاز الهضمي',
    text: 'الكرش هو أكبر حجرات المعدة في الأبقار.',
    options: ['صح', 'خطأ'],
  ),
  MockExamQuestion(
    key: 'q3',
    quizTitle: 'فسيولوجي الهضم',
    text: 'أين يبدأ هضم النشا في الكلب؟',
    options: ['الفم', 'المعدة', 'الأمعاء الدقيقة', 'القولون'],
  ),
];

Widget _mock(MockExamPhase phase) => MockExamView(
      loading: false,
      error: null,
      subjects: const [
        MockExamSubject(subject: 'تشريح', quizCount: 4, questionCount: 42),
        MockExamSubject(subject: 'فسيولوجي', quizCount: 3, questionCount: 30),
        MockExamSubject(subject: '__none__', quizCount: 2, questionCount: 9),
      ],
      allCount: 81,
      subject: '__all__',
      count: 10,
      minutes: 10,
      available: 81,
      effectiveCount: 10,
      phase: phase,
      questions: _mockQuestions,
      answers: const {0: 0, 1: 0},
      index: 0,
      secondsLeft: 540,
      starting: false,
      scoring: false,
      result: phase == MockExamPhase.result
          ? const MockExamResult(
              total: 3,
              correct: 2,
              wrong: 0,
              unanswered: 1,
              percent: 67,
              review: [
                MockExamReviewItem(
                    correct: true,
                    pickedIndex: 0,
                    correctIndex: 0,
                    explanation:
                        'الكبد يفرز العصارة الصفراوية وتخزن في المرارة'),
                MockExamReviewItem(
                    correct: true,
                    pickedIndex: 0,
                    correctIndex: 0,
                    explanation: ''),
                MockExamReviewItem(
                    correct: false,
                    pickedIndex: -1,
                    correctIndex: 2,
                    explanation: 'هضم النشا في الكلب يبدأ في الأمعاء الدقيقة'),
              ],
            )
          : null,
      runError: null,
      onRetryLoad: () {},
      onPickSubject: (_) {},
      onPickCount: (_) {},
      onMinutesChanged: (_) {},
      onStart: () {},
      onAnswer: (_, __) {},
      onGoTo: (_) {},
      onFinish: () {},
      onReset: () {},
    );

Widget _duel(DuelState? state) => KnowledgeDuelView(
      state: state,
      codeController: TextEditingController(),
      busy: false,
      answering: false,
      error: null,
      onCreate: () {},
      onJoin: () {},
      onAnswer: (_) {},
      onLeave: () {},
    );

Widget _creatorVoice() => SingleChildScrollView(
      child: CreatorAiPanel(
        generator: _FakeGenerator(),
        onGenerated: (_, __) {},
      ),
    );

Widget _analytics() => AnalyticsView(
      profile: ProfileModel(
        id: 'me',
        name: 'يوسف بدوي',
        customId: 'youssef',
        bio: '',
        location: '',
        photoUrl: '',
        onboarded: true,
        isPremium: false,
        isFounder: false,
        xp: 2400,
        createdQuizzes: const [],
        completions: [
          CompletionModel(
              score: 8, totalQuestions: 10, createdAt: DateTime(2026, 12, 10)),
          CompletionModel(
              score: 6, totalQuestions: 10, createdAt: DateTime(2026, 12, 8)),
          CompletionModel(
              score: 9, totalQuestions: 10, createdAt: DateTime(2026, 12, 5)),
        ],
      ),
      loading: false,
      failed: false,
      onRetry: () {},
      depth: const AnalyticsDepth(
        categories: [
          AnalyticsCategory(
              category: 'تشريح', attempts: 5, accuracy: 82, questions: 50),
          AnalyticsCategory(
              category: 'فسيولوجي', attempts: 3, accuracy: 64, questions: 30),
          AnalyticsCategory(
              category: 'عام', attempts: 2, accuracy: 90, questions: 20),
        ],
        attempts: [
          AnalyticsAttempt(
            quizId: 'q1',
            quizTitle: 'تشريح الجهاز الهضمي',
            category: 'تشريح',
            score: 8,
            totalQuestions: 10,
            percent: 80,
          ),
          AnalyticsAttempt(
            quizId: 'q2',
            quizTitle: 'فسيولوجي الهضم في المجترات',
            category: 'فسيولوجي',
            score: 6,
            totalQuestions: 10,
            percent: 60,
          ),
        ],
      ),
      teacherQuizzes: const [
        TeacherQuiz(
          id: 'q1',
          title: 'امتحان الفسيولوجي الشهري',
          category: 'فسيولوجي',
          classroomId: 'c1',
          totalPlays: 24,
        ),
        TeacherQuiz(
          id: 'q2',
          title: 'مراجعة التشريح العامة',
          category: 'تشريح',
          classroomId: null,
          totalPlays: 40,
        ),
      ],
      teacherQuizId: 'q1',
      teacherProgress: const TeacherQuizProgress(
        quizId: 'q1',
        quizTitle: 'امتحان الفسيولوجي الشهري',
        inClassroom: true,
        completedCount: 2,
        attemptsCount: 3,
        averagePercent: 78,
        students: [
          TeacherStudentProgress(
            studentId: 's1',
            studentName: 'أحمد سامي',
            completed: true,
            attemptsCount: 2,
            score: 17,
            totalQuestions: 20,
            percent: 85,
          ),
          TeacherStudentProgress(
            studentId: 's2',
            studentName: 'سارة محمد',
            completed: true,
            attemptsCount: 1,
            score: 14,
            totalQuestions: 20,
            percent: 70,
          ),
          TeacherStudentProgress(
            studentId: 's3',
            studentName: 'محمود علي',
            completed: false,
            attemptsCount: 0,
          ),
        ],
      ),
      onOpenTeacherQuiz: (_) {},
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
  Future<void> Function(WidgetTester tester)? interact,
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
  if (interact != null) {
    await interact(tester);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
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
    testWidgets('cosmo chat depth $label 390', (tester) async {
      await _render(tester, _cosmoChat(), 'cosmo-chat-$label-390.png',
          theme: theme);
    });
    testWidgets('cosmo conversations $label 390', (tester) async {
      await _render(
          tester, _conversations(), 'cosmo-conversations-$label-390.png',
          theme: theme);
    });
    testWidgets('cosmo memory $label 390', (tester) async {
      await _render(tester, _memory(), 'cosmo-memory-$label-390.png',
          theme: theme);
    });
    testWidgets('cosmo quiz studio $label 390', (tester) async {
      await _render(tester, _studioOpener(), 'cosmo-studio-$label-390.png',
          theme: theme, interact: (tester) async {
        await tester.tap(find.text('افتح الاستوديو'));
      });
    });
    testWidgets('mock setup $label 390', (tester) async {
      await _render(
          tester, _mock(MockExamPhase.setup), 'mock-setup-$label-390.png',
          theme: theme);
    });
    testWidgets('mock running $label 390', (tester) async {
      await _render(
          tester, _mock(MockExamPhase.running), 'mock-running-$label-390.png',
          theme: theme);
    });
    testWidgets('mock result $label 390', (tester) async {
      await _render(
          tester, _mock(MockExamPhase.result), 'mock-result-$label-390.png',
          theme: theme);
    });
    testWidgets('duel lobby $label 390', (tester) async {
      await _render(tester, _duel(null), 'duel-lobby-$label-390.png',
          theme: theme);
    });
    testWidgets('duel waiting $label 390', (tester) async {
      await _render(
          tester,
          _duel(const DuelState(
            duelId: 'd1',
            status: 'waiting',
            questionCount: 5,
            answeredCount: 0,
            inviteCode: 'ABCD2345',
          )),
          'duel-waiting-$label-390.png',
          theme: theme);
    });
    testWidgets('duel active $label 390', (tester) async {
      await _render(
          tester,
          _duel(const DuelState(
            duelId: 'd1',
            status: 'active',
            questionCount: 5,
            answeredCount: 1,
            opponentJoined: true,
            round: DuelRound(
              sequence: 2,
              promptAr: 'ما ناتج ٧ × ٨؟',
              options: ['54', '56', '64', '48'],
            ),
          )),
          'duel-active-$label-390.png',
          theme: theme);
    });
    testWidgets('duel result $label 390', (tester) async {
      await _render(
          tester,
          _duel(const DuelState(
            duelId: 'd1',
            status: 'completed',
            questionCount: 5,
            answeredCount: 5,
            opponentJoined: true,
            opponentFinished: true,
            myScore: 4,
            opponentScore: 2,
            outcome: 'win',
          )),
          'duel-result-$label-390.png',
          theme: theme);
    });
    testWidgets('creator voice $label 390', (tester) async {
      await _render(tester, _creatorVoice(), 'creator-voice-$label-390.png',
          theme: theme, interact: (tester) async {
        await tester.tap(find.text('من الصوت'));
      });
    });
    testWidgets('analytics depth $label 390', (tester) async {
      await _render(tester, _analytics(), 'analytics-depth-$label-390.png',
          theme: theme, scroll: true);
    });
    testWidgets('analytics teacher $label 390', (tester) async {
      await _render(tester, _analytics(), 'analytics-teacher-$label-390.png',
          theme: theme, interact: (tester) async {
        await tester.scrollUntilVisible(find.text('تقدم طلابك'), 300,
            scrollable: find.byType(Scrollable).first);
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
      });
    });
  }
}
