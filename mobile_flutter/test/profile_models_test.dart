import 'package:flutter_test/flutter_test.dart';

import 'package:quizspace_mobile/models/profile_models.dart';

void main() {
  test('computes accuracy from valid completion rows only', () {
    final profile = ProfileModel.fromMaps(
      id: 'user-1',
      user: const {'name': 'Tester', 'is_premium': true, 'xp': 120},
      quizzes: const [
        {'id': 'quiz-1', 'title': 'Biology'},
      ],
      completions: const [
        {'score': 8, 'total_questions': 10},
        {'score': 4, 'total_questions': 5},
        {'score': 0, 'total_questions': 0},
      ],
    );

    expect(profile.quizzesTaken, 3);
    expect(profile.accuracy, 80);
    expect(profile.createdQuizzes, hasLength(1));
    expect(profile.isPremium, isTrue);
  });

  test('does not invent a score or quiz when rows are absent', () {
    final profile = ProfileModel.fromMaps(
      id: 'user-2',
      user: const {},
      quizzes: const [],
      completions: const [],
    );

    expect(profile.name, isEmpty);
    expect(profile.accuracy, 0);
    expect(profile.quizzesTaken, 0);
    expect(profile.createdQuizzes, isEmpty);
  });

  test('maps unique taker rows from the existing RPC contract', () {
    final taker = TakerModel.fromMap(const {
      'taker_name': 'Student',
      'best_score': 9,
      'total_questions': 10,
      'attempts_count': 2,
    });

    expect(taker.name, 'Student');
    expect(taker.score, 9);
    expect(taker.totalQuestions, 10);
    expect(taker.attemptsCount, 2);
  });

  group('cover and frame fail-soft parsing', () {
    ProfileModel parse(Map<String, dynamic> user) => ProfileModel.fromMaps(
          id: 'user-1',
          user: user,
          quizzes: const [],
          completions: const [],
        );

    test('old payload without cover reads as no cover, frame kept', () {
      final profile = parse(const {
        'name': 'يوسف',
        'photo_url': 'https://example.test/p.png',
        'active_frame_id': 'frame_royal_emerald',
      });
      expect(profile.coverUrl, isEmpty);
      expect(profile.activeFrameId, 'frame_royal_emerald');
      expect(profile.photoUrl, 'https://example.test/p.png');
    });

    test('null and non-string cover/frame/photo read as empty, never "null"',
        () {
      final profile = parse(const {
        'photo_url': null,
        'cover_url': null,
        'active_frame_id': null,
      });
      expect(profile.photoUrl, isEmpty);
      expect(profile.coverUrl, isEmpty);
      expect(profile.activeFrameId, isEmpty);

      final weird = parse(const {
        'photo_url': 42,
        'cover_url': true,
        'active_frame_id': ['frame_x'],
      });
      expect(weird.photoUrl, isEmpty);
      expect(weird.coverUrl, isEmpty);
      expect(weird.activeFrameId, isEmpty);
    });

    test('new payload carries cover and frame, trimmed', () {
      final profile = parse(const {
        'cover_url': '  https://example.test/covers/u_1.png  ',
        'active_frame_id': ' frame_ice_dragon ',
      });
      expect(profile.coverUrl, 'https://example.test/covers/u_1.png');
      expect(profile.activeFrameId, 'frame_ice_dragon');
    });

    test('copyWith swaps cover/frame/photo and keeps the rest', () {
      final profile = parse(const {'name': 'يوسف', 'xp': 700});
      final next = profile.copyWith(
        coverUrl: 'https://example.test/c.png',
        activeFrameId: 'frame_wolf_guardian',
      );
      expect(next.coverUrl, 'https://example.test/c.png');
      expect(next.activeFrameId, 'frame_wolf_guardian');
      expect(next.name, 'يوسف');
      expect(next.xp, 700);
      expect(next.copyWith(activeFrameId: '').activeFrameId, isEmpty);
    });
  });

  group('profile image upload slot', () {
    test('parses the signed slot and knows when it is usable', () {
      final upload = ProfileImageUpload.fromMap(ProfileImageKind.cover, const {
        'path': 'covers/u_1.png',
        'signed_url': 'https://example.test/sign',
        'public_url': 'https://example.test/public/covers/u_1.png',
        'bucket': 'avatars',
        'max_bytes': 6291456,
      });
      expect(upload.kind, ProfileImageKind.cover);
      expect(upload.path, 'covers/u_1.png');
      expect(upload.maxBytes, 6291456);
      expect(upload.isUsable, isTrue);
    });

    test('a slot missing its URLs is not usable', () {
      final upload =
          ProfileImageUpload.fromMap(ProfileImageKind.avatar, const {});
      expect(upload.isUsable, isFalse);
      expect(upload.signedUrl, isEmpty);
    });
  });
}
