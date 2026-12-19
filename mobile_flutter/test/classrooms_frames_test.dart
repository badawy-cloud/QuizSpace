// Classrooms core captures: the list, the workspace overview,
// discussion (sealed bodies opened on the device), announcements,
// members and settings at phone width,
// light and dark. Review artifacts written to
// ../../shots/phase3/parity-classrooms/ (outside the repo), not
// committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/models/classroom_models.dart';
import 'package:quizspace_mobile/screens/classroom_workspace_screen.dart';
import 'package:quizspace_mobile/screens/classrooms_screen.dart';
import 'package:quizspace_mobile/services/classroom_crypto.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity-classrooms';

const _mine = ClassroomSummary(
  id: 'class-bio',
  name: 'أحياء تانية ثانوي',
  code: 'BIO234',
  createdBy: 'me',
  creatorName: 'يوسف',
  myRole: 'creator',
  memberCount: 31,
);

const _joined = ClassroomSummary(
  id: 'class-phys',
  name: 'فيزياء — مراجعة ليلة الامتحان',
  code: 'PHY789',
  createdBy: 'teacher-2',
  creatorName: 'أستاذة سارة',
  myRole: 'student',
  memberCount: 128,
);

class _Stub extends QuizSpaceRepository {
  _Stub() : super(supabaseUrl: 'https://example.invalid', supabaseAnonKey: 'x');

  @override
  Future<List<ClassroomSummary>> loadClassrooms() async =>
      const [_mine, _joined];

  @override
  Future<ClassroomWorkspace> loadClassroomWorkspace(String classId) async =>
      ClassroomWorkspace(
        classroom: _mine,
        members: [
          const ClassroomMember(
            studentId: 'me',
            name: 'يوسف',
            role: 'creator',
            isMe: true,
          ),
          ClassroomMember(
            studentId: 's1',
            name: 'عمر خالد',
            role: 'co-moderator',
            lastActive: DateTime.now().subtract(const Duration(minutes: 2)),
            completedQuizzes: 14,
            avgScore: 92,
          ),
          ClassroomMember(
            studentId: 's2',
            name: 'ليلى حسن',
            role: 'student',
            lastActive: DateTime.now().subtract(const Duration(minutes: 18)),
            completedQuizzes: 9,
            avgScore: 84,
          ),
          ClassroomMember(
            studentId: 's3',
            name: 'كريم سامي',
            role: 'student',
            lastActive: DateTime.now().subtract(const Duration(hours: 5)),
            completedQuizzes: 3,
            avgScore: 67,
          ),
        ],
        announcements: [
          ClassroomAnnouncement(
            id: 'a1',
            content:
                'امتحان الفصل التالت يوم الخميس الجاي، راجعوا دروس الخلية والوراثة كويس.',
            priority: 'urgent',
            postedByName: 'يوسف',
            postedAt: DateTime(2026, 12, 13),
            reactions: const {'👍': 12, '❤️': 4, '💡': 2},
          ),
          ClassroomAnnouncement(
            id: 'a2',
            content: 'هنبدأ وحدة الوراثة من الحصة الجاية، حضروا الكتاب.',
            priority: 'general',
            postedByName: 'يوسف',
            postedAt: DateTime(2026, 12, 11),
            reactions: const {'👍': 6, '❤️': 1, '💡': 0},
          ),
        ],
        quizCount: 5,
        assignmentCount: 2,
        fileCount: 3,
        lessonCount: 1,
      );

  @override
  Future<ClassroomMessagePage> loadClassroomMessages(String classId,
      {String? before, int limit = 60}) async {
    ClassroomMessage message(
            String id, String sender, String name, String text, bool mine) =>
        ClassroomMessage(
          id: id,
          senderId: sender,
          senderName: name,
          encryptedText: encryptClassroomMessage(text, classId),
          createdAt: DateTime(2026, 12, 13, 10),
          isMine: mine,
        );
    return ClassroomMessagePage(
      hasMore: false,
      messages: [
        message('m1', 's2', 'ليلى حسن',
            'يا جماعة، حد فاهم الفرق بين الانقسام الميتوزي والميوزي؟', false),
        message('m2', 'me', 'يوسف',
            'هنشرحه بالتفصيل في حصة بكرة، وحضرت لكم اختبار قصير عليه.', true),
        message('m3', 'me', 'يوسف',
            '[QUIZ_EMBED:quiz-bio-1:اختبار الانقسام الخلوي]', true),
        message('m4', 's1', 'عمر خالد', 'تمام، هحل الاختبار دلوقتي.', false),
      ],
    );
  }

  @override
  Future<void> touchClassroomPresence(String classId) async {}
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
      home: screen,
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await _shoot(tester, name);
  // Dispose timers (discussion polling) before the test ends.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    testWidgets('classrooms list $label', (tester) async {
      await _render(
        tester,
        Scaffold(body: SafeArea(child: ClassroomsScreen(repository: _Stub()))),
        'classrooms-list-$label.png',
        theme: theme,
      );
    });

    for (final (tab, name) in [
      (ClassroomTab.overview, 'overview'),
      (ClassroomTab.discussion, 'discussion'),
      (ClassroomTab.announcements, 'announcements'),
      (ClassroomTab.members, 'members'),
      (ClassroomTab.settings, 'settings'),
    ]) {
      testWidgets('workspace $name $label', (tester) async {
        await _render(
          tester,
          ClassroomWorkspaceScreen(
            repository: _Stub(),
            classroom: _mine,
            initialTab: tab,
          ),
          'workspace-$name-$label.png',
          theme: theme,
        );
      });
    }
  }
}
