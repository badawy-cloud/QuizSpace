// Phase 3, Slice E: the admin panel on the paper sheet.
//
// What is pinned here: the time field says minutes and validates its
// range, delete goes through a confirm sheet before it touches the
// server (and a refusal keeps the quiz open), the key-problems worklist
// pages past eight and groups by quiz, the clean state is stamped, and
// unsaved edits cannot be walked away from silently.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/admin_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/admin_quiz_editor_screen.dart';

class _StubRepository extends QuizSpaceRepository {
  _StubRepository()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  List<Map<String, dynamic>> problems = const [];
  bool deleteResult = true;
  bool deleteThrows = false;
  final List<String> deletedIds = <String>[];
  final List<Map<String, dynamic>> savedPatches = <Map<String, dynamic>>[];

  @override
  Future<AdminOverview> loadAdminOverview() async =>
      const AdminOverview(users: 1234, quizzes: 87, completions: 5432);

  @override
  Future<AdminQueueCounts> loadAdminQueues() async => const AdminQueueCounts(
      essayPending: 2,
      paymentsPending: 1,
      storeOrdersPending: 3,
      reportsOpen: 0);

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
          {int limit = 50}) async =>
      problems;

  @override
  Future<Map<String, dynamic>> loadAdminQuizAudit(String quizId) async => {
        'id': quizId,
        'title': 'اختبار العواصم',
        'description': 'عواصم العالم',
        'category': 'جغرافيا',
        'time_limit': 10,
        'questions': [
          {
            'question_id': 'q1',
            'type': 'mcq',
            'text': 'إيه عاصمة مصر؟',
            'options': ['القاهرة', 'الإسكندرية', 'أسوان', 'بورسعيد'],
            'correct_index': 0,
            'has_key': true,
          },
          {
            'question_id': 'q2',
            'type': 'mcq',
            'text': 'إيه عاصمة فرنسا؟',
            'options': ['لندن', 'باريس', 'روما', 'برلين'],
            'correct_index': -1,
            'has_key': false,
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> adminUpdateQuiz(
      String quizId, Map<String, dynamic> patch) async {
    savedPatches.add(patch);
    return {'id': quizId, 'title': patch['title']};
  }

  @override
  Future<bool> adminDeleteQuiz(String quizId) async {
    if (deleteThrows) {
      throw const MobileSessionException('الصلاحية الإدارية مطلوبة.');
    }
    deletedIds.add(quizId);
    return deleteResult;
  }

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '', String category = '', String tag = '', int limit = 20, int offset = 0}) async =>
      const [
        QuizModel(id: 'quiz-1', title: 'اختبار العواصم', questionsCount: 2),
      ];
}

List<Map<String, dynamic>> _problems(int count) => [
      for (var i = 0; i < count; i++)
        {
          'quiz_id': 'quiz-${i ~/ 4}',
          'quiz_title': 'اختبار رقم ${i ~/ 4}',
          'text': 'سؤال ناقص مفتاح رقم $i',
        },
    ];

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: QsTheme.light(),
    home: Directionality(textDirection: TextDirection.rtl, child: home),
  ));
  await tester.pumpAndSettle();
}

Future<void> _openEditor(WidgetTester tester, _StubRepository repository) =>
    _pump(tester,
        AdminQuizEditorScreen(repository: repository, initialQuizId: 'quiz-1'));

void main() {
  group('overview', () {
    testWidgets('clean worklist is stamped «كل المفاتيح سليمة»',
        (tester) async {
      final repository = _StubRepository();
      await _pump(tester, AdminOverviewScreen(repository: repository));

      expect(find.text('كل المفاتيح سليمة'), findsOneWidget);
      expect(find.text('المستخدمون'), findsOneWidget);
      // The web-only card names exactly what stays on the website.
      for (final area in [
        'إدارة المستخدمين والحظر',
        'خطط الاشتراك والكوبونات والعروض',
        'مراقبة الفصول الدراسية',
        'مراقبة الذكاء الاصطناعي',
        'كتالوج المكافآت والإطارات',
        'شارات التحقق',
        'بوابة تسجيل الأعضاء',
        'إصدارات التطبيق',
      ]) {
        await tester.scrollUntilVisible(find.text(area), 120,
            scrollable: find.byType(Scrollable).first);
        expect(find.text(area), findsOneWidget, reason: area);
      }
      await tester.scrollUntilVisible(find.text('افتح على الموقع'), 120,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('افتح على الموقع'), findsOneWidget);
    });

    testWidgets('worklist pages past eight, grouped by quiz', (tester) async {
      final repository = _StubRepository()..problems = _problems(12);
      await _pump(tester, AdminOverviewScreen(repository: repository));

      expect(find.text('12 سؤال من غير مفتاح إجابة'), findsOneWidget);
      // First page: eight problems under two quiz headings.
      expect(find.text('اختبار رقم 0'), findsOneWidget);
      expect(find.text('اختبار رقم 1'), findsOneWidget);
      expect(find.text('سؤال ناقص مفتاح رقم 7'), findsOneWidget);
      expect(find.text('سؤال ناقص مفتاح رقم 8'), findsNothing);

      await tester.scrollUntilVisible(
          find.text('عرض المزيد — باقي 4 سؤال'), 120,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('عرض المزيد — باقي 4 سؤال'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('عرض المزيد — باقي 4 سؤال'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('سؤال ناقص مفتاح رقم 11'), 120,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('سؤال ناقص مفتاح رقم 11'), findsOneWidget);
      expect(find.text('اختبار رقم 2'), findsOneWidget);
      expect(find.textContaining('عرض المزيد'), findsNothing);
    });
  });

  group('editor time field', () {
    testWidgets('label says minutes, helper explains zero', (tester) async {
      await _openEditor(tester, _StubRepository());

      expect(find.text('الوقت (دقيقة)'), findsOneWidget);
      expect(find.text('الوقت (ث)'), findsNothing);
      expect(find.text('0 = بدون وقت'), findsOneWidget);
      // The audit value (10) is shown as-is: minutes, not seconds.
      expect(
          tester
              .widget<TextField>(
                  find.widgetWithText(TextField, 'الوقت (دقيقة)'))
              .controller!
              .text,
          '10');
    });

    testWidgets('out-of-range minutes block the save with a reason',
        (tester) async {
      final repository = _StubRepository();
      await _openEditor(tester, repository);

      await tester.enterText(
          find.widgetWithText(TextField, 'الوقت (دقيقة)'), '601');
      await tester.pumpAndSettle();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();

      expect(repository.savedPatches, isEmpty);
      expect(
          find.textContaining('الوقت بالدقائق من 0 لحد 600'), findsOneWidget);

      // A sane value saves, as minutes.
      await tester.enterText(
          find.widgetWithText(TextField, 'الوقت (دقيقة)'), '15');
      await tester.pumpAndSettle();
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(repository.savedPatches.single['time_limit'], 15);
      expect(find.text('اتحفظ'), findsOneWidget);
    });
  });

  group('editor delete', () {
    testWidgets('confirm sheet first; cancel never touches the server',
        (tester) async {
      final repository = _StubRepository();
      await _openEditor(tester, repository);

      await tester.tap(find.text('حذف الاختبار'));
      await tester.pumpAndSettle();
      expect(find.text('تحذف الاختبار نهائيًا؟'), findsOneWidget);
      expect(find.textContaining('مش هينفع نرجّعه'), findsOneWidget);
      expect(repository.deletedIds, isEmpty);

      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(repository.deletedIds, isEmpty);
      expect(find.text('اختبار العواصم'), findsOneWidget);
    });

    testWidgets('confirmed delete removes the quiz from the editor',
        (tester) async {
      final repository = _StubRepository();
      await _openEditor(tester, repository);

      await tester.tap(find.text('حذف الاختبار'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('احذف نهائيًا'));
      await tester.pumpAndSettle();

      expect(repository.deletedIds, ['quiz-1']);
      expect(find.text('اتحذف الاختبار نهائيًا.'), findsOneWidget);
      expect(find.text('حذف الاختبار'), findsNothing);
      expect(find.text('حفظ'), findsNothing);
    });

    testWidgets('a server refusal keeps the quiz open and says why',
        (tester) async {
      final repository = _StubRepository()..deleteResult = false;
      await _openEditor(tester, repository);

      await tester.tap(find.text('حذف الاختبار'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('احذف نهائيًا'));
      await tester.pumpAndSettle();

      expect(find.textContaining('الخادم ما حذفش الاختبار'), findsOneWidget);
      expect(find.text('حفظ'), findsOneWidget);
      expect(find.text('اختبار العواصم'), findsOneWidget);
    });

    testWidgets('a thrown refusal shows the server message', (tester) async {
      final repository = _StubRepository()..deleteThrows = true;
      await _openEditor(tester, repository);

      await tester.tap(find.text('حذف الاختبار'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('احذف نهائيًا'));
      await tester.pumpAndSettle();

      expect(find.text('الصلاحية الإدارية مطلوبة.'), findsOneWidget);
      expect(find.text('حفظ'), findsOneWidget);
    });
  });

  group('editor guards', () {
    testWidgets('needs-fix counter shows the goal gradient', (tester) async {
      await _openEditor(tester, _StubRepository());
      expect(find.text('1 سؤال لسه محتاج إجابة صح'), findsWidgets);
      expect(find.text('باقي 1 محتاج مفتاح'), findsOneWidget);
      expect(find.text('1 من 2'), findsOneWidget);
    });

    testWidgets('unsaved edits ask before leaving; keeping them stays',
        (tester) async {
      final repository = _StubRepository();
      await _pump(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => AdminQuizEditorScreen(
                      repository: repository, initialQuizId: 'quiz-1'),
                )),
                child: const Text('ادخل المحرر'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ادخل المحرر'));
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'اسم الاختبار'), 'عنوان جديد');
      await tester.pumpAndSettle();
      expect(find.text('في تعديلات لسه ما اتحفظتش'), findsOneWidget);

      await tester.tap(find.byTooltip('رجوع'));
      await tester.pumpAndSettle();
      expect(find.text('في تعديلات لسه ما اتحفظتش'), findsWidgets);
      expect(find.text('ارمِ التعديلات'), findsOneWidget);

      await tester.tap(find.text('كمّل تحرير'));
      await tester.pumpAndSettle();
      expect(find.text('عنوان جديد'), findsOneWidget);

      await tester.tap(find.byTooltip('رجوع'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ارمِ التعديلات'));
      await tester.pumpAndSettle();
      expect(find.text('ادخل المحرر'), findsOneWidget);
    });
  });
}
