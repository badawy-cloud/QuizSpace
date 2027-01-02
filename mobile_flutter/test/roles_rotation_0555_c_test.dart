// Roles rotation 05:55, area C (repository role logic): a demotion
// refusal is recognised from the server's error code (not the Arabic
// message), role answers fail closed after sign-out / account switch
// once auth is ready, an empty-stamped read cache never answers, a
// profile row naming another account lends it no flags, and profile
// privilege flags grant only on exact boolean true while the
// suspension restriction also honours its truthy encodings.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/models/profile_models.dart';

ProfileModel _profile(Map<String, dynamic> user) => ProfileModel.fromMaps(
      id: 'me',
      user: user,
      quizzes: const [],
      completions: const [],
    );

void main() {
  group('admin refusal recognition', () {
    test('reads the code, not the Arabic message', () {
      // The shape _invokeMobileSessionOnce actually throws for a
      // server refusal: Arabic message, stable code beside it.
      const error = MobileSessionException(
        'تعذر تحميل حسابك الآن. تحقق من الإنترنت وحاول مرة أخرى.',
        code: 'admin_required',
      );
      expect(adminErrorCode(error), 'admin_required');
      expect(isAdminRefusalCode(adminErrorCode(error)), isTrue);
    });

    test('forbidden counts, other codes do not', () {
      expect(isAdminRefusalCode('forbidden'), isTrue);
      expect(isAdminRefusalCode('not_available'), isFalse);
      expect(isAdminRefusalCode('rate_limited'), isFalse);
      expect(isAdminRefusalCode(''), isFalse);
    });

    test('falls back to the message when no code was sent', () {
      const error = MobileSessionException('admin_required');
      expect(adminErrorCode(error), 'admin_required');
      expect(isAdminRefusalCode(adminErrorCode(error)), isTrue);
    });
  });

  group('roleAnswerApplies', () {
    test('the signed-in account\'s own answer applies', () {
      expect(
        roleAnswerApplies(answerUid: 'a', currentUid: 'a', authReady: true),
        isTrue,
      );
    });

    test('a late answer after sign-out is dropped', () {
      expect(
        roleAnswerApplies(answerUid: 'a', currentUid: null, authReady: true),
        isFalse,
      );
      expect(
        roleAnswerApplies(answerUid: 'a', currentUid: '', authReady: true),
        isFalse,
      );
    });

    test('another account\'s answer is dropped after a switch', () {
      expect(
        roleAnswerApplies(answerUid: 'a', currentUid: 'b', authReady: true),
        isFalse,
      );
    });

    test('an unstamped answer never grants', () {
      expect(
        roleAnswerApplies(answerUid: '', currentUid: 'b', authReady: true),
        isFalse,
      );
      expect(
        roleAnswerApplies(answerUid: '', currentUid: null, authReady: true),
        isFalse,
      );
    });

    test('before auth is ready there is no session to compare', () {
      expect(
        roleAnswerApplies(answerUid: '', currentUid: null, authReady: false),
        isTrue,
      );
    });
  });

  group('confirmedAdminFor', () {
    const adminState = (uid: 'a', isAdmin: true, confirmed: true);
    const memberState = (uid: 'a', isAdmin: false, confirmed: true);
    const revokedState = (uid: 'a', isAdmin: false, confirmed: false);

    test('confirmed answers for the signed-in account stand', () {
      expect(
          confirmedAdminFor(
              state: adminState, currentUid: 'a', authReady: true),
          isTrue);
      expect(
          confirmedAdminFor(
              state: memberState, currentUid: 'a', authReady: true),
          isFalse);
    });

    test('signed out reads as unknown, not as the last holder', () {
      expect(
          confirmedAdminFor(
              state: adminState, currentUid: null, authReady: true),
          isNull);
    });

    test('the next account does not inherit the confirmed role', () {
      expect(
          confirmedAdminFor(
              state: adminState, currentUid: 'b', authReady: true),
          isNull);
    });

    test('unconfirmed revocations and no state read as unknown', () {
      expect(
          confirmedAdminFor(
              state: revokedState, currentUid: 'a', authReady: true),
          isNull);
      expect(confirmedAdminFor(state: null, currentUid: 'a', authReady: true),
          isNull);
    });
  });

  group('readCacheApplies', () {
    final at = DateTime(2027, 1, 2, 5, 55);
    const ttl = Duration(minutes: 5);

    bool applies(String owner, String? current, DateTime now) =>
        readCacheApplies(
            ownerUid: owner, currentUid: current, at: at, now: now, ttl: ttl);

    test('fresh copy for the signed-in account answers', () {
      expect(applies('a', 'a', at.add(const Duration(minutes: 1))), isTrue);
    });

    test('empty stamp never matches, not even signed out', () {
      expect(applies('', null, at), isFalse);
      expect(applies('', '', at), isFalse);
      expect(applies('', 'a', at), isFalse);
    });

    test('previous account\'s copy does not answer for the next', () {
      expect(applies('a', 'b', at), isFalse);
      expect(applies('a', null, at), isFalse);
    });

    test('stale copy does not answer', () {
      expect(applies('a', 'a', at.add(const Duration(minutes: 5))), isFalse);
    });
  });

  group('profileRowMatchesAccount', () {
    test('a row naming this account matches', () {
      expect(profileRowMatchesAccount('me', {'uid': 'me'}), isTrue);
      expect(profileRowMatchesAccount('me', {'id': 'me'}), isTrue);
    });

    test('a row naming another account does not', () {
      expect(profileRowMatchesAccount('me', {'uid': 'other'}), isFalse);
      expect(profileRowMatchesAccount('me', {'id': 'other'}), isFalse);
    });

    test('a row naming nobody is the older shape and stands', () {
      expect(profileRowMatchesAccount('me', const {}), isTrue);
      expect(profileRowMatchesAccount('me', {'uid': ''}), isTrue);
      expect(profileRowMatchesAccount('me', {'uid': null}), isTrue);
    });
  });

  group('profile privilege parsing', () {
    test('exact boolean true grants', () {
      final profile = _profile(const {
        'is_admin': true,
        'is_premium': true,
        'is_founder': true,
      });
      expect(profile.isAdmin, isTrue);
      expect(profile.isPremium, isTrue);
      expect(profile.isFounder, isTrue);
    });

    test('stringified or numeric privilege flags never grant', () {
      for (final value in ['true', 1, '1', 'yes']) {
        final profile = _profile({
          'is_admin': value,
          'is_premium': value,
          'is_founder': value,
        });
        expect(profile.isAdmin, isFalse, reason: '$value');
        expect(profile.isPremium, isFalse, reason: '$value');
        expect(profile.isFounder, isFalse, reason: '$value');
      }
    });

    test('missing privilege flags default to member/free', () {
      final profile = _profile(const {});
      expect(profile.isAdmin, isFalse);
      expect(profile.isPremium, isFalse);
      expect(profile.isFounder, isFalse);
      expect(profile.isSuspended, isFalse);
    });

    test('suspension honours its truthy encodings', () {
      for (final value in [true, 1, 'true', ' TRUE ']) {
        expect(_profile({'is_suspended': value}).isSuspended, isTrue,
            reason: '$value');
      }
      for (final value in [false, 0, 'false', null]) {
        expect(_profile({'is_suspended': value}).isSuspended, isFalse,
            reason: '$value');
      }
    });
  });

  test('repository role state round-trips before auth is ready', () {
    // No Firebase app in this test process: the pre-auth seam keeps
    // the recorded answer readable, as the widget tests rely on.
    final repository = QuizSpaceRepository(
        supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');
    expect(repository.confirmedAdminAccess, isNull);
    repository.noteAdminAccess('', true);
    expect(repository.confirmedAdminAccess, isTrue);
    repository.revokeAdminAccess('');
    expect(repository.confirmedAdminAccess, isNull);
  });
}
