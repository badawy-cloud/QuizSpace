// Parity Pack 4 captures: community feed, empty feed, DM inbox and a
// conversation at phone width, light and dark. Review artifacts written
// to ../../shots/phase3/parity-community/ (outside the repo), not
// committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/community_models.dart';
import 'package:quizspace_mobile/screens/community_screen.dart';
import 'package:quizspace_mobile/screens/messages_screen.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity-community';
final _now = DateTime(2026, 12, 13, 21, 30);

CommunityPost _post({
  required String id,
  required String author,
  required String text,
  bool mine = false,
  bool canEdit = false,
  Map<String, int> reactions = const {},
  String? myReaction,
  int minutesAgo = 12,
}) =>
    CommunityPost(
      id: id,
      text: text,
      authorId: mine ? 'me' : 'user-$id',
      authorName: author,
      authorBadgeTier: mine ? 'none' : 'premium',
      reactions: reactions,
      myReaction: myReaction,
      isMine: mine,
      canEdit: canEdit,
      canDelete: canEdit,
      createdAt: _now.subtract(Duration(minutes: minutesAgo)),
    );

Widget _feed({bool empty = false}) => CommunityView(
      posts: empty
          ? const []
          : [
              _post(
                id: 'cp-1',
                author: 'سارة محمود',
                text:
                    'مين جرّب يذاكر التشريح بالخرائط الذهنية؟ فرقت معايا جدًا قبل امتحان الأسبوع اللي فات، وبقيت أراجع أسرع بكتير.',
                reactions: const {'like': 12, 'love': 4, 'fire': 7},
                myReaction: 'fire',
              ),
              _post(
                id: 'cp-2',
                author: 'يوسف بدوي',
                text:
                    'لسه ناشر اختبار جديد عن الفسيولوجي، جربوه وقولولي رأيكم.',
                mine: true,
                canEdit: true,
                reactions: const {'like': 3},
                minutesAgo: 1,
              ),
              _post(
                id: 'cp-3',
                author: 'أحمد علي',
                text: 'حد عنده ملخص محاضرة البيوكيمياء الأخيرة؟',
                reactions: const {'like': 1, 'wow': 2},
                minutesAgo: 95,
              ),
            ],
      loading: false,
      failed: false,
      loadingMore: false,
      hasMore: !empty,
      isAdmin: false,
      blocksAvailable: true,
      ownName: 'يوسف بدوي',
      ownPhotoUrl: '',
      ownFrameId: '',
      now: _now,
      onRefresh: () async {},
      onLoadMore: () {},
      onCreate: (_) async => true,
      onReact: (_, __) {},
      onEdit: (_, __) async => true,
      onDelete: (_) {},
      onReport: (_) {},
      onBlock: (_) {},
      onOpenAuthor: (_) {},
      onOpenInsights: (_) {},
      onOpenMessages: () {},
    );

Widget _inbox() => MessagesView(
      threads: [
        DmThread(
          contact: const SocialMember(
              uid: 'user-2', name: 'سارة محمود', customId: 'sara'),
          lastText: 'تمام، هبعت لك ملخص المحاضرة دلوقتي',
          lastAt: _now.subtract(const Duration(minutes: 5)),
          unreadCount: 3,
        ),
        DmThread(
          contact: const SocialMember(
              uid: 'user-3', name: 'أحمد علي', customId: 'ahmed'),
          lastText: 'شكرًا يا أحمد، وصلني الملف',
          lastAt: _now.subtract(const Duration(hours: 2)),
          lastIsMine: true,
        ),
        DmThread(
          contact: const SocialMember(uid: 'user-4', name: 'منى خالد'),
          lastText: 'بالتوفيق في الامتحان بكرة',
          lastAt: _now.subtract(const Duration(days: 1)),
          unreadCount: 1,
        ),
      ],
      loading: false,
      failed: false,
      blocksAvailable: true,
      now: _now,
      onRefresh: () async {},
      onOpenThread: (_) {},
      onOpenBlocked: () {},
    );

Widget _conversation() => ConversationView(
      contact: const SocialMember(
          uid: 'user-2', name: 'سارة محمود', customId: 'sara'),
      messages: [
        DmMessage(
          id: 'msg-1',
          senderId: 'user-2',
          receiverId: 'me',
          text: 'أهلًا يوسف، خلصت ملخص التشريح؟',
          isRead: true,
          createdAt: _now.subtract(const Duration(minutes: 24)),
        ),
        DmMessage(
          id: 'msg-2',
          senderId: 'me',
          receiverId: 'user-2',
          text: 'أيوه، خلصته من شوية. هبعته لك دلوقتي على طول.',
          isMine: true,
          isRead: true,
          createdAt: _now.subtract(const Duration(minutes: 22)),
        ),
        DmMessage(
          id: 'msg-3',
          senderId: 'user-2',
          receiverId: 'me',
          text: 'ممتاز، شكرًا جدًا. بالتوفيق في امتحان بكرة',
          isRead: true,
          createdAt: _now.subtract(const Duration(minutes: 20)),
        ),
        DmMessage(
          id: 'msg-4',
          senderId: 'me',
          receiverId: 'user-2',
          text: 'العفو، ولو احتجت أي حاجة في الفسيولوجي قوليلي',
          isMine: true,
          isRead: false,
          createdAt: _now.subtract(const Duration(minutes: 18)),
        ),
      ],
      loading: false,
      errorMessage: null,
      loadingOlder: false,
      hasOlder: false,
      now: _now,
      onRetry: () async {},
      onLoadOlder: () {},
      onSend: (_) async => true,
      onRetryMessage: (_) {},
      onDeleteMessage: (_) {},
      onReportMessage: (_) {},
      onHeaderActions: () {},
    );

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
  final icons =
      '${Platform.environment['HOME']}/workspace/quiz-space-work/tools/'
      'flutter-3.35.3/bin/cache/artifacts/material_fonts/'
      'MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(
          Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $_outDir/$name');
  });
}

Future<void> _render(
  WidgetTester tester,
  Widget screen,
  String name, {
  required ThemeData theme,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: Scaffold(body: SafeArea(child: screen)),
    ),
  ));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await _shoot(tester, name);
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    testWidgets('community $label 390', (tester) async {
      await _render(tester, _feed(), 'community-$label-390.png', theme: theme);
    });
    testWidgets('community empty $label 390', (tester) async {
      await _render(
          tester, _feed(empty: true), 'community-empty-$label-390.png',
          theme: theme);
    });
    testWidgets('messages inbox $label 390', (tester) async {
      await _render(tester, _inbox(), 'messages-$label-390.png', theme: theme);
    });
    testWidgets('conversation $label 390', (tester) async {
      await _render(tester, _conversation(), 'conversation-$label-390.png',
          theme: theme);
    });
  }
}
