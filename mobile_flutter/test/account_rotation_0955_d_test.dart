// Rotation 0955 slice D: messages list/conversation robustness,
// profile-cache account scoping, permission request de-duplication.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/community_models.dart';
import 'package:quizspace_mobile/screens/messages_screen.dart';
import 'package:quizspace_mobile/services/permissions_service.dart';
import 'package:quizspace_mobile/services/profile_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

DmThread _thread(String uid, {int unread = 0, String name = 'عضو'}) => DmThread(
      contact: SocialMember(uid: uid, name: name),
      lastText: 'أهلًا',
      unreadCount: unread,
    );

DmMessage _message(String id) => DmMessage(
      id: id,
      senderId: 'them',
      receiverId: 'me',
      text: 'رسالة $id',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('dm thread/message dedupe and unread totals', () {
    test('duplicate contact rows keep the first and drop id-less rows', () {
      final threads = dedupeDmThreads([
        _thread('a', unread: 3, name: 'الأول'),
        _thread('a', unread: 3, name: 'المكرر'),
        _thread('', unread: 9),
        _thread('b', unread: 1),
      ]);
      expect(threads.map((t) => t.contact.uid), ['a', 'b']);
      expect(threads.first.contact.name, 'الأول');
    });

    test('a negative unread count is not a credit against other threads', () {
      expect(
        dmUnreadTotal([_thread('a', unread: -5), _thread('b', unread: 2)]),
        2,
      );
      expect(dmUnreadTotal(const []), 0);
    });

    test('duplicate message ids keep one bubble, id-less rows drop', () {
      final messages = dedupeDmMessages(
          [_message('1'), _message('1'), _message(''), _message('2')]);
      expect(messages.map((m) => m.id), ['1', '2']);
    });

    test('failed-delete restore re-inserts only the deleted message', () {
      // While the delete was in flight a new message (3) landed and
      // another (1) was deleted for good; restoring the old list would
      // erase 3 and resurrect 1.
      final restored = restoreDeletedDmMessage(
        [_message('3')],
        _message('2'),
        1,
      );
      expect(restored.map((m) => m.id), ['3', '2']);
      // Already back (poll re-delivered it): no twin.
      final again = restoreDeletedDmMessage(restored, _message('2'), 0);
      expect(again.map((m) => m.id), ['3', '2']);
      // Out-of-range index clamps instead of throwing.
      expect(
        restoreDeletedDmMessage(const [], _message('9'), 40).map((m) => m.id),
        ['9'],
      );
    });
  });

  group('profile store merge identity', () {
    Map<String, dynamic> envelope() => {
          'app_user_uid': 'app-a',
          'owner_uid': 'uid-a',
          'profile': {
            'user': {'uid': 'app-a', 'name': 'A', 'plan': 'free'},
            'quizzes': <dynamic>[],
            'completions': <dynamic>[],
          },
        };

    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('a user row naming another account does not fold into the cache',
        () async {
      const store = ProfileStore();
      await store.save(envelope());
      await store.mergeUser(
        {'uid': 'app-b', 'name': 'B', 'plan': 'diamond', 'role': 'admin'},
        ownerUid: 'uid-a',
      );
      final loaded = await store.load(ownerUid: 'uid-a');
      final user = (loaded!['profile'] as Map)['user'] as Map;
      expect(user['name'], 'A');
      expect(user['plan'], 'free');
      expect(user.containsKey('role'), isFalse);
    });

    test('the same account row still merges, and an id-less row merges',
        () async {
      const store = ProfileStore();
      await store.save(envelope());
      await store.mergeUser({'id': 'app-a', 'name': 'A2'}, ownerUid: 'uid-a');
      await store
          .mergeUser({'photo_url': 'https://x/y.png'}, ownerUid: 'uid-a');
      final loaded = await store.load(ownerUid: 'uid-a');
      final user = (loaded!['profile'] as Map)['user'] as Map;
      expect(user['name'], 'A2');
      expect(user['photo_url'], 'https://x/y.png');
      expect(user['plan'], 'free');
    });

    test('wrong-typed stored values read as no cache, not a crash', () async {
      SharedPreferences.setMockInitialValues({
        'profile_envelope_v2_owner': 42,
        'profile_envelope_v2_uid-a': 7,
      });
      const store = ProfileStore();
      expect(await store.load(), isNull);
      expect(await store.load(ownerUid: 'uid-a'), isNull);
    });

    test('corrupt JSON in the slot reads as no cache', () async {
      SharedPreferences.setMockInitialValues({
        'profile_envelope_v2_uid-a': '{not json',
      });
      const store = ProfileStore();
      expect(await store.load(ownerUid: 'uid-a'), isNull);
      // And a fresh save overwrites the corrupt copy.
      await store.save(envelope());
      expect(await store.load(ownerUid: 'uid-a'), isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('profile_envelope_v2_uid-a')!),
          isA<Map>());
    });
  });

  group('permission request de-duplication', () {
    const channel = MethodChannel('io.quizspace.mobile/permissions');
    var requests = 0;
    var settingsOpens = 0;
    Completer<bool>? requestGate;
    Completer<void>? settingsGate;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      requests = 0;
      settingsOpens = 0;
      requestGate = null;
      settingsGate = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'request':
            requests += 1;
            if (requestGate != null) return requestGate!.future;
            return true;
          case 'isGranted':
            return false;
          case 'openAppSettings':
            settingsOpens += 1;
            if (settingsGate != null) await settingsGate!.future;
            return null;
          default:
            return null;
        }
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('concurrent camera requests share one native dialog', () async {
      requestGate = Completer<bool>();
      final first = AppPermissionsService().requestCamera();
      final second = AppPermissionsService().requestCamera();
      await Future<void>.delayed(Duration.zero);
      expect(requests, 1);
      requestGate!.complete(true);
      expect(await first, isTrue);
      expect(await second, isTrue);
      // After it settles, a fresh request may ask again.
      requestGate = null;
      expect(await AppPermissionsService().requestCamera(), isTrue);
      expect(requests, 2);
    });

    test('different permissions do not block each other', () async {
      requestGate = Completer<bool>();
      final camera = AppPermissionsService().requestCamera();
      final photos = AppPermissionsService().requestPhotos();
      await Future<void>.delayed(Duration.zero);
      expect(requests, 2);
      requestGate!.complete(false);
      expect(await camera, isFalse);
      expect(await photos, isFalse);
    });

    test('double settings tap launches settings once', () async {
      settingsGate = Completer<void>();
      final first = AppPermissionsService().openAppSettings();
      final second = AppPermissionsService().openAppSettings();
      await Future<void>.delayed(Duration.zero);
      expect(settingsOpens, 1);
      settingsGate!.complete();
      await Future.wait([first, second]);
    });

    test('already-prompted member is answered from grant state, no dialog',
        () async {
      SharedPreferences.setMockInitialValues(
          {'notification_permission_prompted_v1': true});
      expect(await AppPermissionsService().requestNotificationsOnce(), isFalse);
      expect(requests, 0);
    });
  });
}
