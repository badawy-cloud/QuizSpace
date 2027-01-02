// Account-rotation 15:55 slice C — messages / notifications /
// profile customization, second account/security pass: a direct
// account switch must not show or mutate the previous account's
// inbox, conversation or profile form; raw English server codes
// must not reach the member; a pending bubble is not deletable; a
// blank-id send stays failed; blank-id notification rows drop;
// malformed birthdates/frames/badges cannot crash or unequip.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/community_models.dart';
import 'package:quizspace_mobile/models/inbox_models.dart';
import 'package:quizspace_mobile/models/parity_depth_models.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/models/reward_models.dart';
import 'package:quizspace_mobile/screens/messages_screen.dart';
import 'package:quizspace_mobile/screens/notifications_screen.dart';
import 'package:quizspace_mobile/screens/profile_customization_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUser implements firebase.User {
  _FakeUser(this.uid, this.email);

  @override
  final String uid;

  @override
  final String? email;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DmThread _thread(String uid, String name, int unread) => DmThread(
      contact: SocialMember(uid: uid, name: name),
      lastText: 'آخر رسالة',
      unreadCount: unread,
    );

ProfileModel _profile(String id, String name) => ProfileModel(
      id: id,
      name: name,
      customId: '',
      bio: '',
      location: '',
      photoUrl: '',
      isPremium: false,
      isFounder: false,
      xp: 0,
      createdQuizzes: const [],
      completions: const [],
    );

StoreItem _frame(String id, String nameAr) => StoreItem(
      id: id,
      type: 'frame',
      name: id,
      nameAr: nameAr,
      description: '',
      descriptionAr: '',
      pricePoints: 0,
      priceCoins: 0,
      priceEgp: 0,
      minPlan: '',
      featured: false,
      imageUrl: null,
      owned: true,
    );

class _Stub extends QuizSpaceRepository {
  _Stub()
      : super(
            supabaseUrl: 'https://offline.invalid', supabaseAnonKey: 'offline');

  _FakeUser? user;
  Object? dmMessagesError;
  bool blankSentId = false;
  int updateProfileCalls = 0;
  int equipFrameCalls = 0;
  Completer<void>? equipGate;

  @override
  firebase.User? get currentUser => user;

  @override
  Future<DmThreadsResult> loadDmThreads() async {
    if (user?.uid == 'uid-b') {
      return DmThreadsResult(
          threads: [_thread('c-b', 'صديق الحساب التاني', 2)],
          unreadTotal: 2,
          blocksAvailable: true);
    }
    return DmThreadsResult(
        threads: [_thread('c-a', 'صديق الحساب الأول', 5)],
        unreadTotal: 5,
        blocksAvailable: true);
  }

  @override
  Future<DmConversationPage> loadDmMessages(String contactId,
      {String? cursorCreatedAt, String? cursorId, int limit = 50}) async {
    final error = dmMessagesError;
    if (error != null) throw error;
    return DmConversationPage(
      contact: SocialMember(uid: contactId, name: 'صديق الحساب الأول'),
      messages: const [],
    );
  }

  @override
  Future<DmMessage> sendDm(String receiverId, String text,
      {required String clientRequestId}) async {
    return DmMessage(
      id: blankSentId ? '' : 'm-1',
      senderId: 'me',
      receiverId: receiverId,
      text: text,
      isMine: true,
    );
  }

  @override
  Future<void> markDmRead(String contactId) async {}

  @override
  Future<ProfileModel> loadOwnProfile() async => user?.uid == 'uid-b'
      ? _profile('uid-b', 'اسم الحساب التاني')
      : _profile('uid-a', 'اسم الحساب الأول');

  @override
  Future<VerificationBadgesResult> loadVerificationBadges() async =>
      const VerificationBadgesResult(
          eligible: false, activeBadgeId: '', badges: []);

  @override
  Future<List<StoreItem>> loadStoreItems() async =>
      [_frame('frame-1', 'إطار ذهبي')];

  @override
  Future<String> equipFrame(String frameId) async {
    equipFrameCalls++;
    await equipGate?.future;
    return frameId;
  }

  @override
  Future<Map<String, dynamic>> updateOwnProfile({
    String? name,
    String? customId,
    String? bio,
    String? location,
    String? photoUrl,
    String? coverUrl,
    String? activeFrameId,
    String? activeQuizFrameId,
    String? gender,
    String? birthdate,
    bool? onboarded,
    bool? socialVisible,
  }) async {
    updateProfileCalls++;
    return const {};
  }
}

Widget _app(Widget home) => MaterialApp(
      theme: QsTheme.light(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: home),
      ),
    );


/// The preset galleries fetch their art over HTTP; in tests every
/// request 400s and the SVG parser throws. Serve a valid tiny SVG /
/// PNG instead so the screen under test is what fails, not the art.
class _FakeHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void forEach(void Function(String name, List<String> values) f) {}
  @override
  String? value(String name) => null;
  @override
  List<String>? operator [](String name) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(this._bytes);
  final List<int> _bytes;
  @override
  int get statusCode => 200;
  @override
  int get contentLength => _bytes.length;
  @override
  HttpHeaders get headers => _FakeHeaders();
  @override
  bool get isRedirect => false;
  @override
  bool get persistentConnection => false;
  @override
  String get reasonPhrase => 'OK';
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  List<Cookie> get cookies => const [];
  @override
  X509Certificate? get certificate => null;
  @override
  HttpConnectionInfo? get connectionInfo => null;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream.value(_bytes).listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  _FakeRequest(this._uri);
  final Uri _uri;
  @override
  HttpHeaders get headers => _FakeHeaders();
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  int contentLength = -1;
  @override
  bool persistentConnection = true;
  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}
  @override
  Future<HttpClientResponse> close() async {
    if (_uri.path.endsWith('.svg')) {
      return _FakeResponse(utf8.encode(
          '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">'
          '<rect width="10" height="10" fill="#888"/></svg>'));
    }
    return _FakeResponse(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII='));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClient implements HttpClient {
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeRequest(url);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeRequest(url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = _FakeHttpOverrides();
  });
  tearDown(() => HttpOverrides.global = null);

  group('pure guards', () {
    test('pending bubble cannot delete, failed and delivered can', () {
      DmMessage msg({bool pending = false, bool failed = false}) => DmMessage(
          id: 'm',
          senderId: 'me',
          receiverId: 'c',
          text: 'سلام',
          isMine: true,
          pending: pending,
          failed: failed);
      expect(dmCanDeleteMessage(msg(pending: true)), isFalse);
      expect(dmCanDeleteMessage(msg(failed: true)), isTrue);
      expect(dmCanDeleteMessage(msg()), isTrue);
    });

    test('blank-id notification rows drop, duplicates collapse', () {
      final rows = dedupeNotificationsById(const [
        AppNotification(id: '', title: 'بلا معرف'),
        AppNotification(id: 'n1', title: 'أول'),
        AppNotification(id: '', title: 'بلا معرف تاني'),
        AppNotification(id: 'n1', title: 'مكرر'),
        AppNotification(id: 'n2', title: 'تاني'),
      ]);
      expect(rows.map((row) => row.id), ['n1', 'n2']);
    });

    test('birthdate: malformed, future and pre-1900 are unset', () {
      final now = DateTime(2027, 1, 2);
      expect(profileBirthdateOrNull('2004-05-01', now: now),
          DateTime(2004, 5, 1));
      expect(profileBirthdateOrNull('2999-01-01', now: now), isNull);
      expect(profileBirthdateOrNull('1899-12-31', now: now), isNull);
      expect(profileBirthdateOrNull('مش تاريخ', now: now), isNull);
      expect(profileBirthdateOrNull('', now: now), isNull);
    });

    test('frames/badges: blank ids drop, duplicates collapse', () {
      expect(
          dedupeProfileFrames(
                  [_frame('', 'بلا معرف'), _frame('f1', 'أ'), _frame('f1', 'ب')])
              .map((frame) => frame.id),
          ['f1']);
      VerificationBadgeOption badge(String id) => VerificationBadgeOption(
          id: id, name: id, nameAr: id, imageUrl: '', descriptionAr: '');
      expect(
          dedupeVerificationBadges([badge(''), badge('b1'), badge('b1')])
              .map((row) => row.id),
          ['b1']);
    });
  });

  testWidgets('inbox resets to the new account on a direct switch',
      (tester) async {
    _tall(tester);
    final stub = _Stub()..user = _FakeUser('uid-a', 'a@example.com');
    final unread = <int>[];
    Widget screen() => _app(MessagesScreen(
        repository: stub, onUnreadChanged: unread.add));
    await tester.pumpWidget(screen());
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('صديق الحساب الأول'), findsOneWidget);
    expect(unread.last, 5);

    stub.user = _FakeUser('uid-b', 'b@example.com');
    await tester.pumpWidget(screen());
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('صديق الحساب الأول'), findsNothing);
    expect(find.text('صديق الحساب التاني'), findsOneWidget);
    expect(unread.last, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('conversation leaves on switch instead of merging polls',
      (tester) async {
    _tall(tester);
    final stub = _Stub()..user = _FakeUser('uid-a', 'a@example.com');
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ConversationScreen(
            repository: stub,
            contact: const SocialMember(uid: 'c-a', name: 'صديق الحساب الأول'),
          ),
        )),
        child: const Text('افتح'),
      ),
    )));
    await tester.tap(find.text('افتح'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('صديق الحساب الأول'), findsWidgets);

    stub.user = _FakeUser('uid-b', 'b@example.com');
    // The 4s poll is the first thing that notices on a pushed route.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('صديق الحساب الأول'), findsNothing);
    expect(find.text('افتح'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('raw English server code never reaches the member',
      (tester) async {
    _tall(tester);
    final stub = _Stub()
      ..user = _FakeUser('uid-a', 'a@example.com')
      ..dmMessagesError = const MobileSessionException('dm_load_failed');
    await tester.pumpWidget(_app(ConversationScreen(
      repository: stub,
      contact: const SocialMember(uid: 'c-a', name: 'صديق'),
    )));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('dm_load_failed'), findsNothing);
    expect(find.text('تعذر تحميل المحادثة دلوقتي. جرّب تاني.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a send answered with no id stays a failed bubble',
      (tester) async {
    _tall(tester);
    final stub = _Stub()
      ..user = _FakeUser('uid-a', 'a@example.com')
      ..blankSentId = true;
    await tester.pumpWidget(_app(ConversationScreen(
      repository: stub,
      contact: const SocialMember(uid: 'c-a', name: 'صديق'),
    )));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'سلام يا صديق');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('ما اتبعتتش'), findsOneWidget);
    expect(find.text('حاول تاني'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('profile save after a switch writes nothing, reloads new',
      (tester) async {
    _tall(tester);
    final stub = _Stub()..user = _FakeUser('uid-a', 'a@example.com');
    await tester.pumpWidget(_app(ProfileCustomizationScreen(repository: stub)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('اسم الحساب الأول'), findsWidgets);

    stub.user = _FakeUser('uid-b', 'b@example.com');
    final save = find.text('احفظ بياناتي');
    await tester.scrollUntilVisible(save, 400,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(save);
    await tester.pump(const Duration(milliseconds: 300));
    expect(stub.updateProfileCalls, 0);
    expect(find.text('اسم الحساب الأول'), findsNothing);
    expect(find.text('اسم الحساب التاني'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('double tap on a frame equips once', (tester) async {
    _tall(tester);
    final stub = _Stub()
      ..user = _FakeUser('uid-a', 'a@example.com')
      ..equipGate = Completer<void>();
    await tester.pumpWidget(_app(ProfileCustomizationScreen(repository: stub)));
    await tester.pump(const Duration(milliseconds: 200));
    final frame = find.text('إطار ذهبي');
    await tester.scrollUntilVisible(frame, 400,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(frame);
    await tester.tap(frame);
    await tester.pump(const Duration(milliseconds: 100));
    expect(stub.equipFrameCalls, 1);
    stub.equipGate!.complete();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('future birthdate opens the picker instead of crashing',
      (tester) async {
    _tall(tester);
    await tester.pumpWidget(_app(ProfileCustomizationView(
      profile: _profile('uid-a', 'يوسف').copyWith(birthdate: '2999-01-01'),
      badges: null,
      frames: const [],
      onPickAvatar: () {},
      onPickCover: () {},
      onSaveFields: (_) async {},
      onEquipFrame: (_) async {},
      onPickBadge: (_) async {},
    )));
    await tester.pump(const Duration(milliseconds: 200));
    final button = find.textContaining('اختر تاريخ ميلادك');
    await tester.ensureVisible(button);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(button);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(const SizedBox());
  });
}
