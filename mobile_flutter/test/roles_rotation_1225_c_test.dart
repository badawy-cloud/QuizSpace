// Roles/permissions rotation (12:25 audit, slice C): profile parsing
// fails closed, native permission dialogs serialize across types, and
// the admin quiz editor never silently drops or re-keys a question.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/admin_quiz_editor_screen.dart';
import 'package:quizspace_mobile/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProfileModel _profile(Map<String, dynamic> user) => ProfileModel.fromMaps(
      id: 'u1',
      user: user,
      quizzes: const [],
      completions: const [],
    );

void main() {
  group('profile role/plan parsing fails closed', () {
    test('stringified or numeric privilege flags never promote', () {
      final profile = _profile({
        'is_admin': 'true',
        'is_premium': 1,
        'is_founder': 'yes',
        'role': 'super_admin',
        'plan': 'diamond',
      });
      expect(profile.isAdmin, isFalse);
      expect(profile.isPremium, isFalse);
      expect(profile.isFounder, isFalse);
    });

    test('exact boolean true still grants', () {
      final profile = _profile(
          {'is_admin': true, 'is_premium': true, 'is_founder': true});
      expect(profile.isAdmin, isTrue);
      expect(profile.isPremium, isTrue);
      expect(profile.isFounder, isTrue);
    });

    test('an expired membership does not lift the premium gate', () {
      expect(
        _profile({
          'is_premium': true,
          'premium_expires_at': '2020-01-01T00:00:00Z',
        }).isPremium,
        isFalse,
      );
      expect(
        _profile({
          'is_premium': true,
          'membership_expires_at': '2999-01-01T00:00:00Z',
        }).isPremium,
        isTrue,
      );
      // Present but unreadable expiry fails closed too.
      expect(
        _profile({'is_premium': true, 'premium_until': 'soon'}).isPremium,
        isFalse,
      );
    });

    test('suspension encodings restrict, including the string "1"', () {
      for (final value in [true, 1, 2, 'true', ' TRUE ', '1', 'yes']) {
        expect(_profile({'is_suspended': value}).isSuspended, isTrue,
            reason: '$value');
      }
      for (final value in [false, 0, 'false', '0', null]) {
        expect(_profile({'is_suspended': value}).isSuspended, isFalse,
            reason: '$value');
      }
    });

    test('non-finite and negative stats read as zero, never throw', () {
      final profile = _profile({'xp': 'NaN'});
      expect(profile.xp, 0);
      expect(_profile({'xp': double.infinity}).xp, 0);
      expect(_profile({'xp': -50}).xp, 0);
      expect(_profile({'xp': '120.0'}).xp, 120);

      final quiz = QuizModel.fromMap({
        'id': 'q1',
        'title': 't',
        'avg_rating': 'Infinity',
        'total_plays': -3,
        'question_count': double.nan,
        'time_limit': '-5',
        'tags': ['science', null, {'x': 1}, '  ', 7],
      });
      expect(quiz.averageRating, 0);
      expect(quiz.totalPlays, 0);
      expect(quiz.questionsCount, 0);
      expect(quiz.timeLimit, 0);
      expect(quiz.tags, ['science']);
    });

    test('rating clamps to the 0-5 scale and ids stay scalar', () {
      final quiz = QuizModel.fromMap(
          {'id': 42, 'title': {'nested': true}, 'avg_rating': 999});
      expect(quiz.id, '42');
      expect(quiz.title, 'اختبار بدون اسم');
      expect(quiz.averageRating, 5);

      final leader = LeaderboardUser.fromMap(
          {'user_id': 'u9', 'xp': 'NaN', 'accuracy': 250});
      expect(leader.xp, 0);
      expect(leader.accuracy, 100);
    });
  });

  group('native permission dialogs serialize', () {
    const channel = MethodChannel('io.quizspace.mobile/permissions');
    final started = <String>[];
    final gates = <String, Completer<bool>>{};
    Object? requestError;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      started.clear();
      gates.clear();
      requestError = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'request') {
          final permission =
              (call.arguments as Map)['permission'] as String;
          started.add(permission);
          if (requestError != null) throw requestError!;
          final gate = gates[permission];
          if (gate != null) return gate.future;
          return true;
        }
        return false;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('a different permission queues behind the open dialog', () async {
      gates['camera'] = Completer<bool>();
      final service = AppPermissionsService();
      final camera = service.requestCamera();
      final photos = service.requestPhotos();
      await Future<void>.delayed(Duration.zero);
      // Only the camera dialog is up; photos has not reached Android.
      expect(started, ['camera']);
      gates['camera']!.complete(true);
      expect(await camera, isTrue);
      expect(await photos, isTrue);
      expect(started, ['camera', 'photos']);
    });

    test('the notification prompt queues too and records itself after',
        () async {
      gates['camera'] = Completer<bool>();
      final service = AppPermissionsService();
      final camera = service.requestCamera();
      final notifications = service.requestNotificationsOnce();
      await Future<void>.delayed(Duration.zero);
      expect(started, ['camera']);
      gates['camera']!.complete(false);
      expect(await camera, isFalse);
      expect(await notifications, isTrue);
      expect(started, ['camera', 'notifications']);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.get('notification_permission_prompted_v1'), isTrue);
    });

    test('a failed request releases the queue for the next door', () async {
      requestError = PlatformException(code: 'no_activity');
      final service = AppPermissionsService();
      expect(await service.requestCamera(), isFalse);
      requestError = null;
      expect(await service.requestPhotos(), isTrue);
      expect(started, ['camera', 'photos']);
    });
  });

  group('admin quiz editor question safety', () {
    testWidgets('an unreadable question entry blocks the save',
        (tester) async {
      final repository = _StubRepository(questions: [
        _mcq(),
        'not-a-question',
        null,
      ]);
      await _openEditor(tester, repository);
      expect(find.textContaining('ما اتقرتش'), findsOneWidget);
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(repository.savedPatches, isEmpty);
    });

    testWidgets('a stringified correct_index is a real key and survives',
        (tester) async {
      final repository = _StubRepository(questions: [
        {..._mcq(), 'correct_index': '1'},
      ]);
      await _openEditor(tester, repository);
      expect(find.text('المفتاح محفوظ على السيرفر'), findsOneWidget);
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      final question =
          (repository.savedPatches.single['questions'] as List).single as Map;
      expect(question['correctIndex'], 1);
      expect(question['correctAnswer'], 'الإسكندرية');
    });

    testWidgets('a fractional correct_index opens as keyless, not rounded',
        (tester) async {
      final repository = _StubRepository(questions: [
        {..._mcq(), 'correct_index': 1.6},
      ]);
      await _openEditor(tester, repository);
      expect(find.textContaining('مفيش مفتاح'), findsOneWidget);
    });

    // The editor normalises by type (deliberate, covered by
    // admin_quiz_editor_save_test): tf is exactly two options and an
    // essay carries none, whatever corrupt extras were stored.
    testWidgets('stored tf/essay options normalise by type',
        (tester) async {
      final repository = _StubRepository(questions: [
        {
          'question_id': 'q1',
          'type': 'tf',
          'text': 'سؤال صح وخطأ؟',
          'options': ['صح', 'خطأ', 'مش متأكد'],
          'correct_index': 0,
          'has_key': true,
        },
        {
          'question_id': 'q2',
          'type': 'essay',
          'text': 'اشرح.',
          'options': ['اختيار محفوظ'],
          'correctAnswer': 'إجابة نموذجية',
        },
      ]);
      await _openEditor(tester, repository);
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      final questions =
          repository.savedPatches.single['questions'] as List;
      expect((questions[0] as Map)['options'], ['صح', 'خطأ']);
      expect((questions[1] as Map)['options'], isEmpty);
      expect((questions[1] as Map)['correctAnswer'], 'إجابة نموذجية');
    });

    testWidgets('a slow first open cannot overwrite a newer open',
        (tester) async {
      final repository = _StubRepository(questions: [_mcq()]);
      repository.auditGate = Completer<void>();
      await _openEditor(tester, repository, settle: false);
      // Search and open quiz-2 while quiz-1 is still loading.
      await tester.enterText(
          find.widgetWithText(TextField, 'ابحث باسم الاختبار'), 'تاني');
      await tester.tap(find.bySemanticsLabel('ابحث'));
      // Bounded pumps, not pumpAndSettle: the opening spinner animates
      // for as long as quiz-1 is gated, so settling never happens.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('اختبار تاني'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('عنوان تاني'), findsOneWidget);
      // The stale quiz-1 answer lands now and must be dropped.
      repository.auditGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('عنوان تاني'), findsOneWidget);
      expect(find.text('عنوان أول'), findsNothing);
    });
  });
}

Map<String, dynamic> _mcq() => {
      'question_id': 'q1',
      'type': 'mcq',
      'text': 'إيه عاصمة مصر؟',
      'options': ['القاهرة', 'الإسكندرية'],
      'correct_index': 0,
      'has_key': true,
    };

class _StubRepository extends QuizSpaceRepository {
  _StubRepository({required this.questions})
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'x');

  final List<dynamic> questions;
  final List<Map<String, dynamic>> savedPatches = [];
  Completer<void>? auditGate;

  @override
  Future<Map<String, dynamic>> loadAdminQuizAudit(String quizId) async {
    if (quizId == 'quiz-1' && auditGate != null) {
      await auditGate!.future;
    }
    return {
      'id': quizId,
      'title': quizId == 'quiz-1' ? 'عنوان أول' : 'عنوان تاني',
      'description': '',
      'category': 'عام',
      'time_limit': 0,
      'questions': questions,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> loadAdminQuizKeyProblems(
          {int limit = 50}) async =>
      const [];

  @override
  Future<List<QuizModel>> loadPublicQuizzes(
          {String search = '',
          String category = '',
          String tag = '',
          int limit = 20,
          int offset = 0}) async =>
      const [QuizModel(id: 'quiz-2', title: 'اختبار تاني', questionsCount: 1)];

  @override
  Future<Map<String, dynamic>> adminUpdateQuiz(
      String quizId, Map<String, dynamic> patch) async {
    savedPatches.add(patch);
    return {'id': quizId};
  }
}

Future<void> _openEditor(
  WidgetTester tester,
  QuizSpaceRepository repository, {
  bool settle = true,
}) async {
  // The access guard fails closed until a confirmed admin answer
  // lands; note one the way bootstrap would.
  repository.noteAdminAccess('', true);
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: QsTheme.light(),
      home:
          AdminQuizEditorScreen(repository: repository, initialQuizId: 'quiz-1'),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}
