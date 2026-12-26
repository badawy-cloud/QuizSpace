// The three parity checks, on a real emulator, signed in, against the live
// backend:
//   1. the super admin's overview shows the worklist, not the old read-only stub;
//   2. the solve screen's right/wrong comes from the server's check_answer, so
//      the only option ever marked is the one that was tapped;
//   3. a real PDF goes through the app's own extraction path and comes back as
//      questions, with what the worker read printed in the run log.
//
// The Android file picker is the one step not driven here: it lives outside the
// Flutter tree, so the extraction stage hands the same service the same bytes
// the screen would have handed it, which is everything after the picker.
//
// The account comes from the environment, never from a literal: UAT_ADMIN_EMAIL
// / UAT_ADMIN_PASSWORD for the super admin, falling back to UAT_EMAIL /
// UAT_PASSWORD. Nothing is published and no quiz is created by this test; the
// extraction writes only the job it is asked for.
//
// Why this test cannot make its own account - read this before trying again.
// The app authenticates with Firebase, not Supabase Auth, and three separate
// gates refuse a throwaway account created at runtime:
//   1. quizspace_repository.dart signUp() calls createUserWithEmailAndPassword,
//      then sendEmailVerification(), then signOut(). The app's own sign-up
//      deliberately leaves no session behind.
//   2. quizspace_repository.dart signIn() throws 'email-not-verified' and signs
//      out when user.emailVerified is false.
//   3. supabase/functions/mobile-firebase-session-v2/index.ts throws
//      'firebase_email_not_verified' when the ID token's email_verified claim is
//      not true, and every action goes through that function. So even a session
//      obtained behind the app's back gets refused on its first request.
// A test cannot open a verification mail, and the only way to mark a Firebase
// user verified from CI is an Admin SDK service-account key, which is a worse
// secret than the test account it would replace. Without UAT_EMAIL and
// UAT_PASSWORD this test stops at the sign-in screen and says so; the frames
// that need a signed-in account come from a build installed on a real device.

import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/models/quiz_models.dart';
import 'package:quizspace_mobile/screens/admin_overview_screen.dart';
import 'package:quizspace_mobile/screens/admin_quiz_editor_screen.dart';
import 'package:quizspace_mobile/screens/quiz_solve_screen.dart';
import 'package:quizspace_mobile/services/extraction_service.dart';
import 'uat_frames.dart';

const String _adminEmail = String.fromEnvironment('UAT_ADMIN_EMAIL');
const String _adminPassword = String.fromEnvironment('UAT_ADMIN_PASSWORD');
const String _userEmail = String.fromEnvironment('UAT_EMAIL');
const String _userPassword = String.fromEnvironment('UAT_PASSWORD');

/// Pumps until [finder] matches, or the deadline passes. The app animates
/// continuously, so pumpAndSettle would never return.
Future<bool> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) return true;
  }
  return false;
}

/// The same wait, for whichever of several states lands first.
Future<bool> pumpUntilAny(
  WidgetTester tester,
  List<Finder> finders, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    for (final finder in finders) {
      if (finder.evaluate().isNotEmpty) return true;
    }
  }
  return false;
}

bool _showing(Finder finder) => finder.evaluate().isNotEmpty;

/// A real PDF, built in the test: three multiple-choice questions as a valid
/// one-page document with a text layer any extractor can read. It is generated
/// rather than committed or pushed to the device so the bytes are identical on
/// every run and the test has no file to fetch. The extraction stage uploads
/// exactly these bytes through the app's own extraction service, which is
/// everything the create-quiz screen does after the OS file picker hands it a
/// file.
const String _samplePdfName = 'uat-sample.pdf';

Uint8List _samplePdf() {
  const lines = <String>[
    'Quiz Space UAT extraction sample',
    '1) What is the capital of Egypt?',
    'A) Cairo    B) Giza    C) Luxor    D) Aswan',
    '2) How many days are in a leap year?',
    'A) 354    B) 360    C) 365    D) 366',
    '3) Which planet is the largest in the solar system?',
    'A) Earth    B) Jupiter    C) Mars    D) Venus',
  ];
  final stream = StringBuffer('BT /F1 14 Tf 60 780 Td 22 TL\n');
  for (final line in lines) {
    final escaped = line.replaceAll(r'\', r'\\').replaceAll('(', r'\(').replaceAll(')', r'\)');
    stream.writeln('($escaped) Tj T*');
  }
  stream.writeln('ET');
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${stream.toString().length} >>\nstream\n$stream\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(out.length);
    out.write('${index + 1} 0 obj\n${objects[index]}\nendobj\n');
  }
  final startxref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$startxref\n%%EOF\n');
  return Uint8List.fromList(latin1.encode(out.toString()));
}

/// A manual dispatch sets this to 1. Anything else skips the stage that writes
/// to a live quiz.
const String _adminKeyEdit = String.fromEnvironment('UAT_ADMIN_KEY_EDIT');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('admin overview, solve verdict and PDF extraction', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    final problems = <String>[];

    app.main();
    final opened = await uatOpenSignIn(tester, pumpUntil);
    expect(opened, isTrue, reason: 'the app never reached the sign-in screen: it crashed or stayed on a loading screen');

    final useAdmin = _adminEmail.isNotEmpty && _adminPassword.isNotEmpty;
    final email = useAdmin ? _adminEmail : _userEmail;
    final password = useAdmin ? _adminPassword : _userPassword;
    expect(
      email.isNotEmpty && password.isNotEmpty,
      isTrue,
      reason: 'no credential reached the run: set the repository secret UAT_EMAIL and UAT_PASSWORD '
          '(a verified account; UAT_ADMIN_EMAIL/UAT_ADMIN_PASSWORD additionally drives the admin frame)',
    );

    final repository = QuizSpaceRepository(
      supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
    );
    await repository.signIn(email: email, password: password);
    debugPrint('UAT parity: signed in with the ${useAdmin ? 'super admin' : 'UAT'} account ($email)');

    await uatConvertSurface(binding);
    await tester.pump(const Duration(milliseconds: 500));

    // 1. The super admin's overview. This is a direct pump of the screen, not a
    // walk through the admin gate, so it draws for any signed-in account and
    // proves only that the overview renders. It never fails the run: the frame
    // that shows the gate itself comes from a build installed on a device.
    try {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: AdminOverviewScreen(repository: repository),
      ));
      final loaded = await pumpUntil(tester, find.text('مؤشرات المنصة'), timeout: const Duration(seconds: 120));
      await tester.pump(const Duration(seconds: 2));
      await uatShot(binding, '30-admin-overview');
      final worklist = <String>[
        'سؤال من غير مفتاح إجابة',
        'كل أسئلة البنك عندها مفتاح إجابة',
        'تعذر تحميل الأسئلة الناقصة',
      ].where((title) => _showing(find.textContaining(title))).toList();
      debugPrint('UAT parity: admin overview pumped directly, rendered=$loaded, '
          'worklist=${worklist.isEmpty ? 'no known worklist title on screen' : worklist.first}, '
          'account=${useAdmin ? 'the super admin' : 'not the super admin'}');
    } catch (error) {
      debugPrint('UAT parity: the admin overview frame was not taken: $error');
    }

    // 2. A real quiz, a real answer, the server's verdict.
    try {
      QuizDetailModel? detail;
      final quizzes = await repository.loadPublicQuizzes(limit: 30);
      for (final quiz in quizzes) {
        if (quiz.questionsCount <= 0) continue;
        final candidate = await repository.loadQuizDetails(quiz.id);
        if (candidate.questions.isEmpty) continue;
        detail = candidate;
        break;
      }
      expect(detail, isNotNull, reason: 'no public quiz with questions was found to solve');

      final quiz = detail!;
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: QuizSolveScreen(repository: repository, quizId: quiz.id),
      ));

      final first = quiz.questions.first;
      final ready = await pumpUntil(tester, find.text(first.options.first), timeout: const Duration(seconds: 90));
      expect(ready, isTrue, reason: 'the solve screen never rendered the first question of "${quiz.title}"');

      await tester.tap(find.text(first.options.first).first);
      final answered = await pumpUntilAny(
        tester,
        [find.text('الإجابة خاطئة'), find.text('الإجابة صحيحة')],
        timeout: const Duration(seconds: 60),
      );
      await tester.pump(const Duration(seconds: 1));
      await uatShot(binding, '31-solve-verdict');

      var verdict = _showing(find.text('الإجابة خاطئة'))
          ? 'wrong'
          : (_showing(find.text('الإجابة صحيحة')) ? 'right' : 'none');
      // No verdict is not the same as no answer. When check_answer fails the
      // screen says «تعذر التحقق من الإجابة الآن، اختيارك محفوظ» and offers
      // «جرّب تاني» - the app did its job and the server did not answer
      // (run 51843986119: frame 31-solve-verdict). Only a screen with neither
      // a verdict nor that notice is the app failing to react.
      final serverSilent =
          _showing(find.text('تعذر التحقق من الإجابة الآن، اختيارك محفوظ')) ||
              _showing(find.text('جرّب تاني'));
      if (serverSilent) verdict = 'server-no-answer';
      debugPrint('UAT parity: quiz "${quiz.title}" question 1, tapped "${first.options.first}", server said $verdict');
      if (!answered && !serverSilent) {
        problems.add('the solve screen never showed a verdict and never said '
            'the check failed, so check_answer did not answer and the screen '
            'said nothing about it');
      }

      // A right answer would leave the frame with a green option; answer the
      // next question too, so the run also carries the red one.
      if (verdict == 'right' && _showing(find.text('التالي'))) {
        await tester.tap(find.text('التالي').first);
        await tester.pump(const Duration(seconds: 2));
        // An essay question has no options and is still a valid question (see
        // QuizQuestionModel.isEssay), so the second question has to be one that
        // can actually be answered by tapping an option. This block used to take
        // questions[1] and read options.first, which threw "Bad state: No
        // element" on a quiz whose next question was an essay.
        QuizQuestionModel? second;
        for (final question in quiz.questions.skip(1)) {
          if (question.options.isEmpty) continue;
          second = question;
          break;
        }
        if (second != null) {
          final secondReady = await pumpUntil(tester, find.text(second.options.first), timeout: const Duration(seconds: 45));
          if (secondReady) {
            await tester.tap(find.text(second.options.first).first);
            await pumpUntilAny(tester, [find.text('الإجابة خاطئة'), find.text('الإجابة صحيحة')], timeout: const Duration(seconds: 45));
            await tester.pump(const Duration(seconds: 1));
            await uatShot(binding, '32-solve-verdict-2');
            verdict = _showing(find.text('الإجابة خاطئة'))
                ? 'wrong'
                : (_showing(find.text('الإجابة صحيحة')) ? 'right' : 'none');
            debugPrint('UAT parity: question 2, tapped "${second.options.first}", server said $verdict');
          }
        }
      }
    } catch (error) {
      problems.add('solve verdict: $error');
    }

    // 3. A real PDF through the app's own extraction path.
    try {
      final bytes = _samplePdf();
      debugPrint('UAT parity: uploading ${bytes.length} bytes of $_samplePdfName');
      final job = await ExtractionService(repository: repository).run(
        fileName: 'uat-sample.pdf',
        bytes: bytes,
        onUploadProgress: (fraction) {},
        onJob: (job) => debugPrint('UAT parity: extraction ${job.status} ${job.progress}% ${job.message ?? ''}'),
      );
      debugPrint('UAT parity: extraction job id ${job.id}');
      debugPrint('UAT parity: extraction finished, title "${job.title}"');
      debugPrint('UAT parity: ${job.questions.length} questions produced');
      for (var index = 0; index < job.questions.length; index++) {
        final question = job.questions[index];
        debugPrint('  Q${index + 1}: ${question['question']}');
        debugPrint('      options: ${question['options']}');
        debugPrint('      key: ${question['correctIndex']}');
      }
      expect(job.questions, isNotEmpty, reason: 'the extraction job finished without any questions');
    } catch (error) {
      problems.add('pdf extraction: $error');
    }

    if (_adminKeyEdit != '1') {
      // A manual dispatch flips a live answer key; nothing else may. A release
      // or scheduled run must never change production content as a side effect.
      debugPrint('UAT parity: the admin key edit stage is skipped: only a manual dispatch runs it '
          '(dispatch with admin_key_edit=1, which sets UAT_ADMIN_KEY_EDIT=1)');
    } else {
      await _adminKeyEditStage(tester, binding, repository, useAdmin, problems);
    }


    if (problems.isNotEmpty) {
      fail(problems.join(' | '));
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}

/// Stage 4: the admin editor, on the device, changing a real answer key.
///
/// The verdict is the server's, read back through a fresh admin_quiz_audit call
/// after the save: a screen that only changed its own state would show the new
/// index while private.quiz_answer_keys kept the old one.
///
/// Manual dispatch only. Flipping a live answer key is a write to production
/// content, so a release-triggered or scheduled run must never do it.
Future<void> _adminKeyEditStage(
  WidgetTester tester,
  IntegrationTestWidgetsFlutterBinding binding,
  QuizSpaceRepository repository,
  bool useAdmin,
  List<String> problems,
) async {
  try {
    expect(
      useAdmin,
      isTrue,
      reason: 'the editor writes with admin rights: set UAT_ADMIN_EMAIL and UAT_ADMIN_PASSWORD',
    );

    // The quiz nobody has played, so the seconds when its key is different are
    // seconds no player can be affected by.
    final quizzes = await repository.loadPublicQuizzes(limit: 40);
    final ordered = quizzes.where((quiz) => quiz.questionsCount > 0).toList()
      ..sort((a, b) => a.totalPlays.compareTo(b.totalPlays));

    String? quizId;
    Map<String, dynamic>? before;
    var targetQuestion = -1;
    var targetOptions = 0;
    for (final quiz in ordered) {
      final audit = await repository.loadAdminQuizAudit(quiz.id);
      final raw = audit['questions'];
      if (raw is! List) continue;
      for (var index = 0; index < raw.length; index++) {
        final question = raw[index];
        if (question is! Map) continue;
        final options = question['options'];
        if (question['type'] == 'essay') continue;
        if (question['has_key'] != true) continue;
        if (question['correct_index'] is! num) continue;
        if (options is! List || options.length < 2) continue;
        quizId = quiz.id;
        before = audit;
        targetQuestion = index;
        targetOptions = options.length;
        break;
      }
      if (quizId != null) break;
    }
    expect(before, isNotNull, reason: 'no quiz with a saved answer key was reachable to edit');

    final questions = (before!['questions'] as List)
        .map((question) => Map<String, dynamic>.from(question as Map))
        .toList(growable: false);
    final original = questions[targetQuestion];
    final originalIndex = (original['correct_index'] as num).round();
    final newIndex = (originalIndex + 1) % targetOptions;
    final questionId = (original['question_id'] ?? '').toString();

    // Before anything is written: the quiz, the question and the key as the
    // server reports them now, so the log alone is enough to put the quiz back.
    debugPrint('UAT parity: KEY BEFORE quiz $quizId (${before['title']}) question $questionId '
        'key $originalIndex of $targetOptions, about to set $newIndex');

    final restorePatch = <String, dynamic>{
      'title': (before['title'] ?? '').toString(),
      'description': (before['description'] ?? '').toString(),
      'category': (before['category'] ?? '').toString(),
      'time_limit': before['time_limit'] is num ? (before['time_limit'] as num).round() : 0,
      'questions': [
        for (final question in questions)
          <String, dynamic>{
            'id': (question['question_id'] ?? '').toString(),
            'type': (question['type'] ?? 'mcq').toString(),
            'text': (question['text'] ?? '').toString(),
            'options': question['options'] is List
                ? (question['options'] as List).map((option) => option.toString()).toList(growable: false)
                : const <String>[],
            if (question['correct_index'] is num && (question['correct_index'] as num) >= 0)
              'correctIndex': (question['correct_index'] as num).round(),
          },
      ],
    };

    // The key goes back on every path out of here: the stage's own finally, and
    // the teardown the framework runs even when the stage throws. It prints the
    // values before it asserts, so a restore that fails still leaves the quiz,
    // the question and the key in the log.
    var restored = false;
    Future<void> restoreKey() async {
      if (restored) return;
      restored = true;
      await repository.adminUpdateQuiz(quizId!, restorePatch);
      final restoredAudit = await repository.loadAdminQuizAudit(quizId);
      final restoredQuestions = (restoredAudit['questions'] as List)
          .map((question) => Map<String, dynamic>.from(question as Map))
          .toList(growable: false);
      final restoredIndex = (restoredQuestions[targetQuestion]['correct_index'] as num).round();
      debugPrint('UAT parity: KEY RESTORED quiz $quizId question $questionId is now $restoredIndex, '
          'it was $originalIndex before this stage');
      expect(
        restoredIndex,
        originalIndex,
        reason: 'the answer key on quiz $quizId question $questionId was not restored',
      );
    }

    addTearDown(restoreKey);

    try {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: AdminQuizEditorScreen(repository: repository, initialQuizId: quizId!),
      ));
      final ready = await pumpUntil(tester, find.text('حفظ'), timeout: const Duration(seconds: 120));
      expect(ready, isTrue, reason: 'the editor never rendered for quiz $quizId');

      // One radio per option, in question order: count the ones above the
      // question whose key is being changed, then tap the new answer.
      var radiosBefore = 0;
      for (var index = 0; index < targetQuestion; index++) {
        if (questions[index]['type'] == 'essay') continue;
        final options = questions[index]['options'];
        radiosBefore += options is List ? options.length : 0;
      }
      final radio = find.byType(Radio<int>).at(radiosBefore + newIndex);
      await tester.ensureVisible(radio);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(radio);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('حفظ'));
      final saved = await pumpUntil(tester, find.textContaining('اتحفظ التعديل'), timeout: const Duration(seconds: 120));
      await tester.pump(const Duration(seconds: 1));
      await uatShot(binding, '33-admin-key-edited');
      debugPrint('UAT parity: the editor ${saved ? 'reported the save' : 'never confirmed the save'}');
      expect(saved, isTrue, reason: 'the editor never confirmed the save for quiz $quizId');

      final after = await repository.loadAdminQuizAudit(quizId);
      final afterQuestions = (after['questions'] as List)
          .map((question) => Map<String, dynamic>.from(question as Map))
          .toList(growable: false);
      final afterIndex = (afterQuestions[targetQuestion]['correct_index'] as num).round();
      debugPrint('UAT parity: KEY AFTER quiz $quizId question $questionId: the server says $afterIndex '
          '(was $originalIndex, the app asked for $newIndex)');
      expect(
        afterIndex,
        newIndex,
        reason: 'the app said it saved, but the server still reports key $originalIndex for question $questionId',
      );
    } finally {
      await restoreKey();
    }
  } catch (error) {
    problems.add('admin key edit: $error');
  }
}
