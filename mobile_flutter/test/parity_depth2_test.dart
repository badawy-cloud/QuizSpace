// Parity Depth-2: essay creator shape, draft recovery, customization
// fields, question rating, error bank retry, share/print builders.
import 'package:flutter/material.dart';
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
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      locale: const Locale('ar'),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(body: SafeArea(child: child)),
    );

ProfileModel _profile() => const ProfileModel(
      id: 'me',
      name: 'يوسف بدوي',
      customId: 'youssef',
      bio: 'طالب طب بيطري',
      location: 'كفر الشيخ||social:hidden',
      photoUrl: '',
      isPremium: true,
      isFounder: false,
      xp: 1200,
      createdQuizzes: [],
      completions: [],
    );

void main() {
  group('essay creator shape', () {
    test('essay draft publishes in the web shape with its model answer', () {
      final draft = QuizQuestionDraft(type: 'essay');
      draft.question.text = 'اشرح دور الكبد في هضم الدهون';
      draft.modelAnswer.text = 'يفرز العصارة الصفراوية التي تستحلب الدهون';
      final map = draft.toMap();
      expect(map['type'], 'essay');
      expect(map['text'], 'اشرح دور الكبد في هضم الدهون');
      expect(map['options'], isEmpty);
      expect(map['correctIndex'], 0);
      expect(map['correctAnswer'], 'يفرز العصارة الصفراوية التي تستحلب الدهون');
      expect(draft.isComplete, isTrue);
      draft.dispose();
    });

    test('essay without a model answer is still publishable', () {
      final draft = QuizQuestionDraft(type: 'essay');
      draft.question.text = 'ناقش أهمية التطعيم';
      expect(draft.isComplete, isTrue);
      expect(draft.toMap()['correctAnswer'], '');
      draft.dispose();
    });

    test('fromMap round-trips essay, tf and mcq keys', () {
      final essay = QuizQuestionDraft.fromMap({
        'id': 'q1',
        'type': 'essay',
        'text': 'سؤال مقالي',
        'options': <String>[],
        'correctAnswer': 'الإجابة النموذجية',
      });
      expect(essay.isEssay, isTrue);
      expect(essay.modelAnswer.text, 'الإجابة النموذجية');
      expect(essay.questionId, 'q1');

      final tf = QuizQuestionDraft.fromMap({
        'type': 'tf',
        'text': 'الأرض كروية',
        'options': ['صح', 'خطأ'],
        'correctIndex': 0,
      });
      expect(tf.type, 'tf');
      expect(tf.correctIndex, 0);
      expect(tf.toMap()['correctAnswer'], 'صح');

      final mcq = QuizQuestionDraft.fromMap({
        'type': 'mcq',
        'question': 'أكبر كوكب؟',
        'options': ['الأرض', 'المشتري'],
        'correctAnswer': 'المشتري',
      });
      expect(mcq.correctIndex, 1);
      essay.dispose();
      tf.dispose();
      mcq.dispose();
    });
  });

  group('creator draft recovery', () {
    test('draft json round-trips and empty drafts do not offer', () {
      final draft = CreatorDraft(
        title: 'تشريح',
        description: '',
        category: 'طب بيطري',
        timeLimit: 30,
        essayGradingMode: 'ai',
        coverUrl: '',
        questions: [
          {
            'type': 'essay',
            'text': 'اشرح',
            'options': <String>[],
            'correctAnswer': 'نموذجية',
          }
        ],
        savedAt: DateTime(2026, 12, 13),
      );
      final back = CreatorDraft.fromJson(draft.toJson());
      expect(back?.title, 'تشريح');
      expect(back?.timeLimit, 30);
      expect(back?.essayGradingMode, 'ai');
      expect(back?.hasContent, isTrue);
      final empty = CreatorDraft(
        title: '',
        description: '',
        category: 'عام',
        timeLimit: 0,
        essayGradingMode: 'manual',
        coverUrl: '',
        questions: const [],
        savedAt: DateTime(2026, 12, 13),
      );
      expect(empty.hasContent, isFalse);
    });

    test('store saves, loads and clears through shared preferences',
        () async {
      SharedPreferences.setMockInitialValues({});
      const store = CreatorDraftStore();
      await store.save(CreatorDraft(
        title: 'فسيولوجي',
        description: '',
        category: 'عام',
        timeLimit: 0,
        essayGradingMode: 'manual',
        coverUrl: '',
        questions: const [],
        savedAt: DateTime(2026, 12, 13),
      ), memberId: 'member-a');
      expect((await store.load(memberId: 'member-a'))?.title, 'فسيولوجي');
      // No member, no slot: a null-uid session neither writes nor
      // reads a shared draft.
      expect(await store.load(), isNull);
      await store.clear(memberId: 'member-a');
      expect(await store.load(memberId: 'member-a'), isNull);
    });
  });

  group('profile customization parsing', () {
    test('social visibility and display location read the web markers', () {
      final profile = _profile();
      expect(profile.socialVisible, isFalse);
      expect(profile.displayLocation, 'كفر الشيخ');
      final visible = profile.copyWith(location: 'القاهرة');
      expect(visible.socialVisible, isTrue);
      expect(visible.displayLocation, 'القاهرة');
    });

    test('gender, birthdate, onboarded and badge parse from the user row',
        () {
      final profile = ProfileModel.fromMaps(
        id: 'me',
        user: {
          'name': 'يوسف',
          'gender': 'male',
          'birthdate': '2004-05-01',
          'onboarded': true,
          'active_verification_badge_id': 'badge-1',
        },
        quizzes: const [],
        completions: const [],
      );
      expect(profile.gender, 'male');
      expect(profile.birthdate, '2004-05-01');
      expect(profile.onboarded, isTrue);
      expect(profile.activeVerificationBadgeId, 'badge-1');
    });
  });

  group('solve depth parsing and builders', () {
    test('error bank, smart review and badges parse defensively', () {
      final item = ErrorBankItem.fromMap({
        'id': 'e1',
        'quiz_id': 'quiz-1',
        'quiz_title': 'تشريح',
        'question_id': 'q1',
        'question': {
          'text': 'أكبر عظمة؟',
          'options': ['الفخذ', 'العضد'],
        },
        'user_answer': 'العضد',
        'correct_answer': 'الفخذ',
        'mistake_count': 2,
      });
      expect(item.questionText, 'أكبر عظمة؟');
      expect(item.options, ['الفخذ', 'العضد']);
      expect(item.mistakeCount, 2);

      final smart = SmartReviewData.fromPayload({
        'smart_review': {
          'window_days': 60,
          'cards': [
            {
              'topic': 'تشريح',
              'attempts': 4,
              'accuracy': 45.0,
              'quiz_ids': ['quiz-1'],
            }
          ],
        },
        'improvement': {
          'current_period': {'completed': 6, 'accuracy': 70.0},
          'previous_period': {'completed': 5, 'accuracy': 60.0},
          'accuracy_change': 10.0,
          'completion_change': 1,
        },
      });
      expect(smart.cards.single.topic, 'تشريح');
      expect(smart.accuracyChange, 10.0);
      expect(smart.hasData, isTrue);

      final badges = VerificationBadgesResult.fromPayload({
        'eligible': true,
        'active_badge_id': 'b1',
        'badges': [
          {'id': 'b1', 'name': 'Gold', 'name_ar': 'الذهبي', 'image_url': '/x.png'}
        ],
      });
      expect(badges.badges.single.label, 'الذهبي');
    });

    test('share text and printable html say the honest thing', () {
      final text = resultShareText(
          quizTitle: 'تشريح', score: 8, total: 10, pendingEssay: false);
      expect(text, contains('8 من 10'));
      expect(text, contains('80%'));
      final pending = resultShareText(
          quizTitle: 'تشريح', score: 3, total: 5, pendingEssay: true);
      expect(pending, contains('بانتظار التصحيح'));

      const quiz = QuizDetailModel(
        id: 'quiz-1',
        title: 'تشريح <script>',
        description: '',
        questions: [
          QuizQuestionModel(
            id: 'q1',
            text: 'أكبر عظمة؟',
            options: ['الفخذ', 'العضد'],
            correctAnswer: '',
          ),
        ],
        category: 'عام',
        timeLimit: 0,
        creatorName: '',
        totalPlays: 0,
        averageRating: 0,
      );
      final html = printableResultHtml(
        quiz: quiz,
        answers: const ['العضد'],
        verdicts: const {0: false},
        correctAnswers: const {0: 'الفخذ'},
        essayQuestions: const {},
        score: 0,
        total: 1,
      );
      expect(html, contains('dir="rtl"'));
      expect(html, contains('&lt;script&gt;'));
      expect(html, contains('الإجابة الصحيحة: الفخذ'));
      expect(html, isNot(contains('PDF')));
    });

    test('quiz title request body caps summaries like the web client', () {
      final body = quizTitleRequestBody(
        title: '  عنوان  ',
        summaries: List.generate(30, (index) => 'سؤال $index ${'ط' * 300}'),
      );
      expect(body['title'], 'عنوان');
      final summaries = body['summaries']! as List;
      expect(summaries.length, 20);
      expect((summaries.first as String).length, 200);
    });
  });

  testWidgets('creator form offers the saved draft and restores on tap',
      (tester) async {
    var restored = false;
    final question = QuizQuestionDraft();
    await tester.pumpWidget(_app(QuizCreatorForm(
      formKey: GlobalKey<FormState>(),
      titleController: TextEditingController(),
      descriptionController: TextEditingController(),
      categoryController: TextEditingController(text: 'عام'),
      timeLimitController: TextEditingController(text: '0'),
      onEssayGradingModeChanged: (_) {},
      onPickCover: () async {},
      onToggleAiTitle: () {},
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
      onRestoreDraft: () => restored = true,
      onDiscardDraft: () async {},
      questions: [question],
      saving: false,
      error: null,
      onAddQuestion: () {},
      onAddEssayQuestion: () {},
      onRemoveQuestion: (_) {},
      onSave: () async {},
    )));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('فيه مسودة محفوظة على الجهاز'), findsOneWidget);
    await tester.tap(find.text('استعدها'));
    expect(restored, isTrue);
    // Time limit and essay grading live on the settings step now:
    // name the quiz, complete the question, walk the wizard there.
    await tester.enterText(find.byType(TextFormField).first, 'مسودة التشريح');
    await tester.pumpAndSettle();
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    question.question.text = 'أكبر عظمة؟';
    question.options[0].text = 'الفخذ';
    question.options[1].text = 'الساق';
    await tester.pumpAndSettle();
    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    expect(find.text('الحد الزمني بالدقائق (0 يعني مفتوح)'), findsOneWidget);
    expect(find.text('تصحيح الأسئلة المقالية'), findsOneWidget);
    question.dispose();
  });

  testWidgets('customization view saves fields and picks badge and frame',
      (tester) async {
    CustomizationFields? saved;
    String? badge;
    String? frame;
    await tester.pumpWidget(_app(ProfileCustomizationView(
      profile: _profile(),
      badges: const VerificationBadgesResult(
        eligible: true,
        activeBadgeId: '',
        badges: [
          VerificationBadgeOption(
            id: 'b1',
            name: 'Gold',
            nameAr: 'التوثيق الذهبي',
            imageUrl: '',
            descriptionAr: '',
          ),
        ],
      ),
      frames: const [
        StoreItem(
          id: 'frame_free_1',
          type: 'frame',
          name: 'Free',
          nameAr: 'إطار مجاني',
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
      ],
      onPickAvatar: () {},
      onPickCover: () {},
      onSaveFields: (fields) async => saved = fields,
      onEquipFrame: (frameId) async => frame = frameId,
      onPickBadge: (badgeId) async => badge = badgeId,
    )));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('تخصيص الملف'), findsNothing);
    expect(find.text('إطار الصورة'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('التوثيق الذهبي'), 300,
        scrollable: find
            .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable))
            .first);
    await tester.tap(find.text('التوثيق الذهبي'));
    await tester.pump();
    expect(badge, 'b1');
    await tester.scrollUntilVisible(find.byType(Switch), 300,
        scrollable: find
            .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable))
            .first);
    await tester.ensureVisible(find.byType(Switch));
    await tester.pump(const Duration(milliseconds: 300));
    // Social toggle starts hidden for this profile; flip it on.
    await tester.tap(find.byType(Switch));
    await tester.scrollUntilVisible(find.text('احفظ بياناتي'), 300,
        scrollable: find
            .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable))
            .first);
    await tester.ensureVisible(find.text('احفظ بياناتي'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('احفظ بياناتي'));
    await tester.pump();
    expect(saved?.name, 'يوسف بدوي');
    expect(saved?.location, 'كفر الشيخ');
    expect(saved?.socialVisible, isTrue);
    expect(frame, isNull);
  });

  testWidgets('error bank retry resolves on a correct pick', (tester) async {
    var resolved = false;
    const item = ErrorBankItem(
      id: 'e1',
      quizId: 'quiz-1',
      quizTitle: 'تشريح',
      questionId: 'q1',
      questionText: 'أكبر عظمة في الجسم؟',
      options: ['الفخذ', 'العضد'],
      userAnswer: 'العضد',
      correctAnswer: 'الفخذ',
      mistakeCount: 2,
    );
    await tester.pumpWidget(_app(ErrorBankView(
      items: const [item],
      smart: null,
      smartFailed: true,
      onRefresh: () async {},
      onRetry: (_) {},
      onResolve: (_) {},
      onClearResolved: () {},
      onOpenQuiz: (_) {},
    )));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('أكبر عظمة في الجسم؟'), findsOneWidget);
    expect(find.text('غلطت فيه 2 مرات'), findsOneWidget);

    await tester.pumpWidget(_app(ErrorRetrySheet(
      item: item,
      onResolved: () => resolved = true,
    )));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('الفخذ'));
    await tester.pump();
    expect(resolved, isTrue);
    expect(find.textContaining('خرج من بنك أخطائك'), findsOneWidget);
  });

  testWidgets('result review rates a question and offers share and print',
      (tester) async {
    String? ratedId;
    String? ratedValue;
    const quiz = QuizDetailModel(
      id: 'quiz-1',
      title: 'تشريح',
      description: '',
      questions: [
        QuizQuestionModel(
          id: 'q1',
          text: 'أكبر عظمة؟',
          options: ['الفخذ', 'العضد'],
          correctAnswer: '',
        ),
      ],
      category: 'عام',
      timeLimit: 0,
      creatorName: '',
      totalPlays: 0,
      averageRating: 0,
    );
    await tester.pumpWidget(_app(QuizResultView(
      quiz: quiz,
      answers: const ['الفخذ'],
      verdicts: const {0: true},
      result: const {'score': 1, 'total_questions': 1},
      correctAnswers: const {0: 'الفخذ'},
      ratings: const {},
      onRateQuestion: (questionId, rating) async {
        ratedId = questionId;
        ratedValue = rating;
      },
      onOpenErrorBank: () {},
      onExit: () {},
    )));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('شارك نتيجتك'), findsOneWidget);
    expect(find.text('نسخة للطباعة'), findsOneWidget);
    expect(find.text('بنك الأخطاء والمراجعة الذكية'), findsOneWidget);
    await tester.ensureVisible(find.text('مراجعة الإجابات'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('مراجعة الإجابات'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.scrollUntilVisible(find.text('عجبني'), 300);
    await tester.ensureVisible(find.text('عجبني'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('عجبني'));
    await tester.pump();
    expect(ratedId, 'q1');
    expect(ratedValue, 'like');
  });
}
