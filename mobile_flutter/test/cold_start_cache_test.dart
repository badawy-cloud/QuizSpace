// A cold start on a slow connection: the device's own copies are drawn while the
// server is still being asked, so a member who pays never sees a Free plan and a
// ladder that was on stage nine does not open at stage one.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/arcade/secret_word_progress.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/home_screen.dart';
import 'package:quizspace_mobile/screens/secret_word_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _diamondEnvelope = {
  'app_user_uid': 'uid-diamond',
  'profile': {
    'user': {
      'name': 'يوسف',
      'custom_id': 'youssef',
      'is_premium': true,
      'plan_name': 'diamond',
      'is_founder': false,
      'xp': 2450,
    },
    'quizzes': [
      {'id': 'q1', 'title': 'اختبار محفوظ', 'category': 'علوم'},
    ],
    'completions': <Map<String, dynamic>>[],
  },
};

class _SlowRepository extends QuizSpaceRepository {
  _SlowRepository()
      : super(supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  final profileAnswer = Completer<ProfileModel>();
  final ladderAnswer = Completer<SecretWordProgress?>();
  int profileReads = 0;
  int ladderReads = 0;

  @override
  Future<ProfileModel?> cachedOwnProfile() async {
    // The real store, reading what the test seeded.
    final stored = await const _ExposedStore().read();
    return stored;
  }

  @override
  Future<ProfileModel> loadOwnProfile() {
    profileReads += 1;
    return profileAnswer.future;
  }

  @override
  Future<SecretWordProgress?> loadSecretWordProgress() {
    ladderReads += 1;
    return ladderAnswer.future;
  }

  @override
  Future<RewardBalance> loadRewardBalance() async =>
      const RewardBalance(stars: 0, coins: 0);
}

/// The repository's own cached read, reachable from a stub without touching the
/// network: it parses the envelope the device holds.
class _ExposedStore {
  const _ExposedStore();

  Future<ProfileModel?> read() async {
    final cached = await QuizSpaceRepository(
      supabaseUrl: 'https://offline.invalid',
      supabaseAnonKey: 'offline',
    ).cachedOwnProfile();
    return cached;
  }
}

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

void main() {
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // What a device that has opened the app before is holding.
    await QuizSpaceRepository(
      supabaseUrl: 'https://offline.invalid',
      supabaseAnonKey: 'offline',
    ).debugSeedProfileCache(_diamondEnvelope);
    // The copy the device wrote on the last real read, under the account's own
    // id, which is the one on disk before Firebase is ready.
    await const SecretWordProgressStore().save(
      'uid-diamond',
      SecretWordProgress(cleared: const {1: 3, 2: 3}, openStage: 3),
    );
  });

  testWidgets('a slow profile read shows the cached Diamond plan, never Free',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _SlowRepository();
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(body: HomeScreen(repository: repository)),
    ));

    // Past the four seconds a cold start used to give up at.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 5));

    expect(find.text('خطة الماسية'), findsOneWidget,
        reason: 'the cached plan is not on screen');
    expect(find.text('الخطة المجانية'), findsNothing,
        reason: 'a paying account was painted as Free');
    expect(find.text('اختبار محفوظ'), findsAtLeastNWidgets(1),
        reason: 'the cached quizzes are not on screen');

    // The fresh answer, when it lands, replaces the copy.
    repository.profileAnswer.complete(ProfileModel.fromMaps(
      id: 'uid-diamond',
      user: const {'name': 'يوسف', 'is_premium': true, 'plan_name': 'diamond'},
      quizzes: const [
        {'id': 'q2', 'title': 'اختبار جديد', 'category': 'علوم'},
      ],
      completions: const [],
    ));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('اختبار جديد'), findsAtLeastNWidgets(1));
  });

  testWidgets('a slow ladder read opens the cached stage, not stage one',
      (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repository = _SlowRepository();
    await tester.pumpWidget(MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(body: SecretWordScreen(repository: repository)),
    ));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 5));

    expect(find.textContaining('المرحلة 3'), findsOneWidget,
        reason: 'the cached ladder was not used: the game opened at stage one');
    expect(find.textContaining('المرحلة 1 /'), findsNothing);
  });
}
