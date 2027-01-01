// «مذاكرتي» screen: today's plan renders from the member's data, a
// tick persists per-uid, «ملفاتي» groups own/saved/results/errors with
// the honest temporary-files note, and the Cosmo button falls back
// honestly when the reply is not a valid reorder.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/parity_depth3_models.dart';
import 'package:quizspace_mobile/models/parity_depth_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/study_subjects_models.dart';
import 'package:quizspace_mobile/screens/study_hub_screen.dart';
import 'package:quizspace_mobile/services/cosmo_attachments.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/services/study_plan_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  @override
  Future<({StudyHubData data, Map<String, dynamic> payload})> loadStudyHub({
    String? month,
  }) async {
    final payload = <String, dynamic>{
      'month': month ?? '2027-01',
      'limits': {'tier': 'free', 'subjects_per_month': 3},
      'usage': {'subjects': 0, 'materials': 0, 'explanations': 0},
      'subjects': [],
      'materials': [],
      'explanations': [],
    };
    return (data: StudyHubData.fromPayload(payload), payload: payload);
  }

  @override
  Future<ProfileModel> loadOwnProfile() async => const ProfileModel(
        id: 'uid-1',
        name: 'طالب',
        customId: 'student',
        bio: '',
        location: '',
        photoUrl: '',
        isPremium: false,
        isFounder: false,
        xp: 100,
        createdQuizzes: [
          QuizModel(
            id: 'bio-1',
            title: 'اختبار الأحياء',
            category: 'أحياء',
            questionsCount: 10,
          ),
        ],
        completions: [CompletionModel(score: 8, totalQuestions: 10)],
      );

  @override
  Future<BookmarksResult> loadBookmarks() async => const BookmarksResult(
        quizIds: ['chem-1'],
        items: [
          BookmarkedQuiz(
            quizId: 'chem-1',
            quiz: QuizModel(
              id: 'chem-1',
              title: 'اختبار الكيمياء',
              category: 'كيمياء',
              questionsCount: 12,
            ),
          ),
        ],
      );

  @override
  Future<List<ErrorBankItem>> loadErrorBank({
    bool includeResolved = false,
  }) async =>
      const [
        ErrorBankItem(
          id: 'e1',
          quizId: 'bio-1',
          quizTitle: 'اختبار الأحياء',
          questionId: 'q1',
          questionText: 'سؤال',
          options: ['أ', 'ب'],
          userAnswer: 'أ',
          correctAnswer: 'ب',
          mistakeCount: 2,
        ),
      ];

  @override
  Future<AnalyticsDepth> loadAnalyticsDepth({int limit = 100}) async =>
      const AnalyticsDepth(
        categories: [
          AnalyticsCategory(
            category: 'كيمياء',
            attempts: 3,
            accuracy: 40,
            questions: 30,
          ),
        ],
        attempts: [
          AnalyticsAttempt(
            quizId: 'chem-1',
            quizTitle: 'اختبار الكيمياء',
            category: 'كيمياء',
            score: 4,
            totalQuestions: 10,
            percent: 40,
          ),
        ],
      );
}

class _FakeCosmo extends CosmoAnswerer {
  _FakeCosmo(this.reply);
  final String reply;
  String? lastPrompt;

  @override
  Future<String> ask(
    String prompt, {
    List<Map<String, String>> history = const [],
    List<CosmoAttachment> attachments = const [],
    CosmoCancellation? cancellation,
    CosmoChatOptions options = const CosmoChatOptions(),
  }) async {
    lastPrompt = prompt;
    return reply;
  }
}

Finder _verticalScrollable() => find.byWidgetPredicate((widget) =>
    widget is Scrollable && widget.axisDirection == AxisDirection.down);

Widget _host(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: child),
      ),
    );

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('plan tab shows today, ticks persist, files tab groups', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      _host(
        StudyHubScreen(
          repository: _Stub(),
          uidOverride: 'uid-1',
          todayKeyOverride: '2027-01-01',
          onOpenQuiz: opened.add,
          onNavigateTab: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('مذاكرتي'), findsWidgets);
    // Subjects shelf sits above the timetable.
    expect(find.text('هتذاكر إيه الشهر ده؟'), findsOneWidget);
    expect(find.textContaining('مواد الشهر 0/3'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('النهاردة هتذاكر:'), 200,
        scrollable: _verticalScrollable());
    expect(find.text('النهاردة هتذاكر:'), findsOneWidget);
    expect(find.textContaining('راجع بنك الأخطاء'), findsWidgets);
    // Weakest subject (كيمياء 40%) leads today's quizzes.
    expect(find.textContaining('اختبار الكيمياء'), findsWidgets);
    expect(find.text('خلي كوزمو يظبط الجدول'), findsOneWidget);
    expect(find.textContaining('طلب كوزمو عادي'), findsOneWidget);

    // Tick today's first item and confirm it landed in the store.
    final checkbox = find.byType(Checkbox).first;
    await tester.scrollUntilVisible(checkbox, 200,
        scrollable: _verticalScrollable());
    await tester.ensureVisible(checkbox);
    await tester.pumpAndSettle();
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    final saved = await StudyPlanStore().load('uid-1');
    expect(saved.plan, isNotNull);
    expect(saved.doneItemIds, hasLength(1));
    expect(saved.snapshotQuizzes, hasLength(2));

    // ملفاتي: own, saved, results, error bank, temporary-files note.
    await tester.scrollUntilVisible(find.text('ملفاتي'), -200,
        scrollable: _verticalScrollable());
    await tester.tap(find.text('ملفاتي'));
    await tester.pumpAndSettle();
    expect(find.text('اختباراتي'), findsOneWidget);
    expect(find.text('المحفوظة'), findsOneWidget);
    expect(find.text('آخر نتائجك'), findsOneWidget);
    expect(find.text('بنك الأخطاء'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('الملفات المرفوعة مؤقتة'), 200,
        scrollable: _verticalScrollable());
    expect(find.text('الملفات المرفوعة مؤقتة'), findsOneWidget);
    expect(find.textContaining('3 ساعات'), findsOneWidget);
    expect(find.textContaining('3 أيام'), findsOneWidget);
  });

  testWidgets('cosmo reorder applies; garbage reply falls back honestly', (
    tester,
  ) async {
    // First build a plan through the screen so ids are real.
    final garbage = _FakeCosmo('تمام، ظبطتهولك!');
    await tester.pumpWidget(
      _host(
        StudyHubScreen(
          repository: _Stub(),
          uidOverride: 'uid-1',
          todayKeyOverride: '2027-01-01',
          cosmoAnswerer: garbage,
          onOpenQuiz: (_) {},
          onNavigateTab: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final before = (await StudyPlanStore().load('uid-1')).plan!;
    final idsBefore = before.allItems.map((i) => i.id).toList();

    await tester.scrollUntilVisible(find.text('خلي كوزمو يظبط الجدول'), 200,
        scrollable: _verticalScrollable());
    await tester.ensureVisible(find.text('خلي كوزمو يظبط الجدول'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('خلي كوزمو يظبط الجدول'));
    await tester.pumpAndSettle();

    // The prompt carried subjects/counts, not quiz titles.
    expect(garbage.lastPrompt, contains('كيمياء'));
    expect(garbage.lastPrompt, isNot(contains('اختبار الكيمياء')));
    await tester.scrollUntilVisible(
        find.textContaining('سبنا جدولك زي ما هو'), 200,
        scrollable: _verticalScrollable());
    expect(find.textContaining('سبنا جدولك زي ما هو'), findsOneWidget);
    final after = (await StudyPlanStore().load('uid-1')).plan!;
    expect(after.allItems.map((i) => i.id).toList(), idsBefore);
  });

  testWidgets('valid cosmo permutation is applied and saved', (tester) async {
    _tall(tester);
    // Seed a saved plan first, then answer with its ids reversed
    // within day one only (same budget by construction).
    await tester.pumpWidget(
      _host(
        StudyHubScreen(
          repository: _Stub(),
          uidOverride: 'uid-1',
          todayKeyOverride: '2027-01-01',
          onOpenQuiz: (_) {},
          onNavigateTab: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final plan = (await StudyPlanStore().load('uid-1')).plan!;
    final ids = plan.allItems.map((i) => i.id).toList();
    final order = [...ids];
    final dayOneCount = plan.days.first.items.length;
    final dayOne = order.sublist(0, dayOneCount).reversed.toList();
    order.replaceRange(0, dayOneCount, dayOne);

    await tester.pumpWidget(
      _host(
        StudyHubScreen(
          repository: _Stub(),
          uidOverride: 'uid-1',
          todayKeyOverride: '2027-01-01',
          cosmoAnswerer: _FakeCosmo(
            jsonEncode({
              'order': order,
              'rationale': 'الأخف الأول عشان تدخل في الجو.',
            }),
          ),
          onOpenQuiz: (_) {},
          onNavigateTab: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('خلي كوزمو يظبط الجدول'), 200,
        scrollable: _verticalScrollable());
    await tester.ensureVisible(find.text('خلي كوزمو يظبط الجدول'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('خلي كوزمو يظبط الجدول'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.textContaining('كوزمو قال'), 200,
        scrollable: _verticalScrollable());
    expect(find.textContaining('كوزمو قال'), findsOneWidget);
    final saved = (await StudyPlanStore().load('uid-1')).plan!;
    expect(saved.days.first.items.first.id, dayOne.first);
    expect(saved.cosmoRationale, contains('الأخف'));
  });
}
